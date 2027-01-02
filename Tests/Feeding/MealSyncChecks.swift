import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Match the Records API's server-assigned IDs and full-row replacements in memory.
private actor MealServer: KareyTransport {
    let owner: String
    init(owner: String = "pet") { self.owner = owner }
    private var rows: [String: [String: Any]] = [:]
    private var loseReply = false
    private var wrongPet = false
    private(set) var writes: [String] = []

    func loseNextReply() { loseReply = true }
    func returnWrongPet() { wrongPet = true }
    func editNoteOnline() {
        let id = rows.first { $0.value["type"] as? String == "Meal" }!.key
        rows[id]?["notes"] = "From website"
        rows[id]?["vet"] = "Preserve me"
    }

    func send(_ request: URLRequest) async throws -> (Data, Int) {
        precondition(request.value(forHTTPHeaderField: "X-Owner-Token") == owner + ".test")
        precondition(request.url?.host == "kareysharey.com" && request.url?.scheme == "https")
        let path = request.url!.path
        func reply(_ object: [String: Any]) throws -> (Data, Int) {
            (try JSONSerialization.data(withJSONObject: object), 200)
        }
        let method = request.httpMethod!
        if method == "GET" {
            precondition(path == "/api/owner/bootstrap")
            let owner = wrongPet ? "other" : self.owner
            wrongPet = false
            return try reply(["pet": ["id": owner, "slug": owner],
                              "records": Array(rows.values) + [["type": "Exam", "title": "Unrelated"]]])
        }
        let id = method == "POST" ? UUID().uuidString : request.url!.lastPathComponent
        precondition(path == "/api/owner/records" + (method == "POST" ? "" : "/" + id))
        if method != "POST" { precondition(rows[id] != nil) }
        writes.append(method)
        if method == "DELETE" { rows[id] = nil }
        else {
            precondition(method == "POST" || method == "PUT")
            var row = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
            precondition(!(row["title"] as! String).isEmpty && row["date"] != nil)
            if rows[id]?["vet"] != nil { precondition(row["vet"] as? String == "Preserve me") }
            row["id"] = id
            rows[id] = row
        }
        if loseReply { loseReply = false; throw URLError(.networkConnectionLost) }
        return try reply(method == "POST" ? ["id": id] : ["ok": true])
    }
}

@main @MainActor
enum MealSyncChecks {
    static func wait(_ app: DoseReminders, failure: Bool = false) async throws {
        for _ in 0..<500 where app.syncingMeals { try await Task.sleep(nanoseconds: 10_000_000) }
        precondition(!app.syncingMeals && app.mealHistoryError == nil)
        precondition(app.mealsVerified == !failure && (app.mealSyncIssue != nil) == failure)
    }

    static func main() async throws {
        let server = MealServer()
        let api = MealRecords(transport: server)
        let pet = ReminderPet(id: "pet", slug: "pet")
        let other = ReminderPet(id: "other", slug: "other")
        Keychain.values = ["token": "pet.test", "slug": pet.slug]
        func launch() -> DoseReminders {
            let app = DoseReminders()
            app.setTestTransport(server)
            return app
        }
        var app = launch()
        var menu = FeedingMenu(simple: .init(grams: 82, kcal: 150))
        let created = await app.saveMeal(menu, pet: pet)
        precondition(created == nil)
        try await wait(app)
        menu.minutes = [420, 960]
        let changed = await app.saveMeal(menu, pet: pet)
        precondition(changed == nil)
        try await wait(app)

        let time = Date(timeIntervalSince1970: 1_700_000_000.123456)
        let meal = MealEntry(scheduled: time, fedAt: time, grams: 41.5, kcal: nil, note: "Partial")
        await server.loseNextReply()
        precondition(app.logMeal(meal, replacing: nil, pet: pet) == nil)
        try await wait(app, failure: true)
        app = launch()
        app.requestMealSync()
        try await wait(app)
        let attempts = await server.writes
        precondition(attempts == ["POST", "PUT", "POST"] && app.mealEntries == [meal])
        print("Passed plan saves and lost meal response without duplicate creation")

        await server.editNoteOnline()
        app.reset()
        app.eraseMeals(for: [pet.id])
        app = launch()
        precondition(app.mealEntries.isEmpty && app.menu == nil)
        app.requestMealSync()
        try await wait(app)
        let web = app.mealEntries[0]
        precondition(web.id == meal.id && web.note == "From website" && app.menu == menu)
        let revised = MealEntry(id: meal.id, scheduled: time, fedAt: time, grams: 50, kcal: 100, note: "Final")
        precondition(app.logMeal(revised, replacing: web, pet: pet) == nil)
        try await wait(app)
        await server.returnWrongPet()
        app.requestMealSync()
        try await wait(app, failure: true)
        precondition(app.mealEntries == [revised] && app.deleteMeal(revised, pet: other) != nil)
        do {
            _ = try await api.read(pet: pet, token: "other.test")
            preconditionFailure("Accepted another pet's token")
        } catch MealRecords.Issue.invalid {}
        precondition(app.deleteMeal(revised, pet: pet) == nil)
        try await wait(app)
        let snapshot = try await api.read(pet: pet, token: "pet.test")
        precondition(snapshot.documents == ["plan": .plan(menu)])
        try await api.write(key: "plan", document: nil, snapshot: snapshot, pet: pet, token: "pet.test")
        app.requestMealSync()
        try await wait(app)
        let writes = await server.writes
        precondition(writes == attempts + ["PUT", "DELETE", "DELETE"])
        precondition(app.mealEntries.isEmpty && app.menu == nil)
        app.eraseMeals(for: [pet.id])
        print("Passed clean-device download, web edits, pet checks and meal and plan deletion")
        try await checkFamily()
        checkQuickFeed()
    }
}

/// Two independent Records stores. Reject use of the active token when uploading a sibling.
private actor FamilyServer: KareyTransport {
    let first = MealServer()
    let second = MealServer(owner: "second")
    var wrongSwitch = false
    private(set) var closed = 0
    func mismatchedSwitch() { wrongSwitch = true }

    func send(_ request: URLRequest) async throws -> (Data, Int) {
        let token = request.value(forHTTPHeaderField: "X-Owner-Token")
        switch request.url!.path {
        case "/api/owner/switch":
            precondition(token == "pet.test")
            let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: String]
            precondition(body == ["slug": "second"])
            let id = wrongSwitch ? "wrong" : "second"
            wrongSwitch = false
            return (try JSONEncoder().encode(SignInReply(token: id + ".test", slug: "second")), 200)
        case "/api/owner/signout":
            precondition(token == "second.test")
            closed += 1
            return (try JSONEncoder().encode(OkReply(ok: true)), 200)
        default:
            if token == "pet.test" { return try await first.send(request) }
            return try await second.send(request)
        }
    }
}

@MainActor
private func checkFamily() async throws {
    let server = FamilyServer()
    let primary = ReminderPet(id: "pet", slug: "pet")
    let other = ReminderPet(id: "second", slug: "second")
    let family = [PetRef(name: "A", slug: primary.slug, petID: primary.id),
                  PetRef(name: "B", slug: other.slug, petID: other.id)]
    let now = Date().addingTimeInterval(-60)
    let minute = Calendar.current.component(.hour, from: now) * 60 + Calendar.current.component(.minute, from: now)
    func plan(_ grams: Double) -> FeedingMenu {
        var menu = FeedingMenu(simple: .init(grams: grams, kcal: grams * 2))
        menu.minutes = [minute]
        menu.enabled = true
        return menu
    }
    func open(_ pet: ReminderPet) -> DoseReminders {
        Keychain.values = ["token": pet.id + ".test", "slug": pet.slug]
        let app = DoseReminders()
        app.setTestTransport(server)
        return app
    }
    func waitForFamily(_ app: DoseReminders) async throws {
        for _ in 0..<500 where !app.syncingSiblingIDs.isEmpty || app.syncingMeals {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        precondition(app.syncingSiblingIDs.isEmpty && !app.syncingMeals)
        precondition(Keychain.get("token") == "pet.test")
    }
    let setup = open(other)
    let setupIssue = await setup.saveMeal(plan(65), pet: other)
    precondition(setupIssue == nil)
    try await MealSyncChecks.wait(setup)
    setup.reset()

    let app = open(primary)
    let primaryIssue = await app.saveMeal(plan(98), pet: primary)
    precondition(primaryIssue == nil)
    try await MealSyncChecks.wait(app)
    do {
        _ = try app.feedingTime(pet: other, name: "B", now: now)
        preconditionFailure("Unverified sibling")
    } catch MealRecords.Issue.invalid {}
    app.retainFamily(family, token: "pet.test")
    let a = try app.feedingTime(pet: primary, name: "A", now: now)
    var b = try app.feedingTime(pet: other, name: "B", now: now)
    precondition(a.entry?.grams == 98 && b.entry?.grams == 65 && b.entry?.kcal == 130)
    precondition(a.scheduled == b.scheduled && a.scheduled != nil && a.entryID != b.entryID)
    b.amount = "55"
    b.extra = "Topper"
    b.extraGrams = "4"
    b.extraKcal = "10"
    b.fedAt = now.addingTimeInterval(-600)
    precondition(b.entry?.grams == 59 && b.entry?.kcal == 120 && b.entry?.note.contains("Topper") == true)
    b.extraGrams = "-2"
    precondition(b.entry == nil)
    b.extraGrams = "4"
    await server.mismatchedSwitch()
    precondition(app.logFeeding(a) == nil && app.logFeeding(b) == nil)
    precondition(app.logFeeding(a) != nil && app.logFeeding(b) != nil)
    try await waitForFamily(app)
    let secondWrites = await server.second.writes
    precondition(secondWrites == ["POST"] && app.siblingMealIssues["second"] != nil)
    precondition(app.mealEntries == [a.entry!] && app.menu == a.menu)
    let again = try app.feedingTime(pet: other, name: "B", now: now)
    precondition(!again.included && again.entry == nil)
    print("Passed family portions, extras, actual time, per-pet isolation and duplicate prevention")

    // The sibling write goes through but loses its reply. A fresh launch resumes on
    // validated membership and acknowledges the same row without another POST.
    await server.second.loseNextReply()
    app.refreshFeedings()
    try await waitForFamily(app)
    precondition(app.siblingMealIssues["second"] != nil)
    app.reset()
    let retry = open(primary)
    retry.retainFamily(family, token: "pet.test")
    try await waitForFamily(retry)
    precondition(retry.siblingMealIssues.isEmpty && retry.mealEntries == [a.entry!])
    let writes = await server.second.writes
    precondition(writes == ["POST", "POST"])
    let check = try await MealRecords(transport: server).read(pet: other, token: "second.test")
    precondition(check.documents[b.entryID.uuidString] == .meal(b.entry!) && check.documents.count == 2)
    for _ in 0..<100 {
        if await server.closed == 2 { break }
        try await Task.sleep(nanoseconds: 5_000_000)
    }
    let closed = await server.closed
    precondition(closed == 2)
    retry.retainFamily([family[0]], token: "pet.test")
    b.scheduled = nil
    precondition(retry.logFeeding(b) != nil)
    retry.eraseMeals(for: [primary.id, other.id])
    print("Passed wrong sibling session, lost reply, restart, session cleanup and unlinked pet")
}

private func checkQuickFeed() {
    let pet = ReminderPet(id: "a", slug: "a")
    let other = ReminderPet(id: "b", slug: "b")
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "America/Los_Angeles")!
    func clock(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2024, month: 12, day: day, hour: hour, minute: minute))!
    }
    let late = clock(2, 1, 30)
    let night = clock(1, 23)
    func row(_ pet: ReminderPet, _ at: Date, minutes: [Int], history: [MealEntry] = []) -> FeedingTime {
        var menu = FeedingMenu(simple: .init(grams: pet.id == "a" ? 100 : 45, kcal: nil))
        menu.minutes = minutes
        menu.enabled = true
        let plan = MealPlan(pet: pet, menu: menu, now: clock(1, 0))
        return FeedingTime(pet: pet, name: pet.slug, plan: plan, entries: history, now: at, calendar: cal)
    }
    let a = row(pet, late, minutes: [540, 1380])
    let b = row(other, late, minutes: [210, 780])
    let future = row(other, late, minutes: [211, 780])
    precondition(a.due == night && a.scheduled == night && b.due == clock(2, 3, 30))
    precondition(future.due == nil && QuickFeed.due([a, future]) == [a])
    let now = late.addingTimeInterval(90)
    let batch = QuickFeed.checked([a, b], current: [b, a], at: now)!
    precondition(batch[0].entry?.scheduled == night && batch[1].entry?.scheduled == b.scheduled)
    precondition(batch[0].entry?.fedAt == now && batch[1].entry?.fedAt == now)
    precondition(batch[0].entry?.grams == 100 && batch[1].entry?.grams == 45)
    let done = row(pet, now, minutes: [540, 1380], history: [batch[0].entry!])
    precondition(done.due == nil && done.completed[night] == now && QuickFeed.due([done, b]) == [b])
    precondition(QuickFeed.checked([a, b], current: [done, b], at: now) == nil)
    precondition(QuickFeed.checked([b], current: [done, b], at: now)?.first?.entryID == b.entryID)
    precondition(QuickFeed.checked([a, a], current: [a, b], at: now) == nil)
    precondition(QuickFeed.checked([a], current: [b], at: now) == nil)
    var edited = a
    edited.amount = "12"
    precondition(QuickFeed.checked([edited], current: [a], at: now) == nil)
    let previous = MealEntry(scheduled: clock(1, 9), fedAt: clock(1, 9), grams: 80, kcal: nil, note: "")
    let excess = MealEntry(scheduled: clock(1, 13), fedAt: clock(1, 13), grams: 51, kcal: nil, note: "")
    let under = row(pet, late, minutes: [540, 1380], history: [previous])
    let over = row(other, late, minutes: [210, 780], history: [excess])
    precondition(under.catchUpAmount == "120" && over.catchUpAmount == "39")
    let both = QuickFeed.checked([under,over], current: [over,under], at: now)!
    precondition(both.map { $0.entry?.grams } == [100,45])
    let adjusted = QuickFeed.single(over, catchUp: true, current: [under,over], at: now)!
    precondition(adjusted.pet == other && adjusted.entry?.grams == 39 && adjusted.scheduled == over.due)
    precondition(QuickFeed.single(under, catchUp: true, current: [under,over], at: now)?.entry?.grams == 120)
    precondition(QuickFeed.single(under, catchUp: true, current: [a,over], at: now) == nil)
    precondition(QuickFeed.single(over, catchUp: true, current: [under,over,over], at: now) == nil)
    let fed = row(other, now, minutes: [210,780], history: [excess,adjusted.entry!])
    precondition(fed.balance == 0 && fed.nextMeal == clock(2,13) && fed.lastFed == now)
    precondition(QuickFeed.single(over, catchUp: true, current: [under,fed], at: now) == nil)
    precondition(QuickFeed.checked([under], current: [under,fed], at: now)?.first?.entry?.grams == 100)
    let changed = FeedingMenu(simple: .init(grams: 55, kcal: 110))
    var newMenu = FeedingMenu(simple: .init(grams: 62, kcal: 124))
    newMenu.carryPortions(from: changed, at: clock(1, 20), hasMeals: true)
    let first = FeedingTime(pet: other, name: "B", plan: MealPlan(pet: other, menu: newMenu),
                            entries: [excess], now: clock(2, 8), calendar: cal)
    precondition(first.balance == 4 && first.amount == "62" && first.catchUpAmount == "66")
    let catchUp = QuickFeed.single(first, catchUp: true, current: [first], at: clock(2, 8))!
    precondition(catchUp.entry?.grams == 66 && catchUp.entry?.kcal == 132)
    print("Passed shared Fed, individual catch-up, first serving, plan change, stale totals and scoped retry")
    let early = row(pet, clock(1, 22, 30), minutes: [15, 720])
    precondition(early.due == clock(2, 0, 15))
    let overdue = row(pet, clock(2, 16), minutes: [480, 720, 1140])
    precondition(overdue.due == clock(2, 12))
    let later = row(pet, clock(2, 16), minutes: [480, 720, 1140], history: [overdue.entry!])
    precondition(later.due == nil)
    print("Passed home Fed selection, two-hour boundary, both sides of midnight, late slots and scoped retries")
}
