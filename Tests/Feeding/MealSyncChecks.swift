import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Match the Records API's server-assigned IDs and full-row replacements in memory.
private actor MealServer: KareyTransport {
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
        precondition(request.value(forHTTPHeaderField: "X-Owner-Token") == "pet.test")
        precondition(request.url?.host == "kareysharey.com" && request.url?.scheme == "https")
        let path = request.url!.path
        func reply(_ object: [String: Any]) throws -> (Data, Int) {
            (try JSONSerialization.data(withJSONObject: object), 200)
        }
        let method = request.httpMethod!
        if method == "GET" {
            precondition(path == "/api/owner/bootstrap")
            let owner = wrongPet ? "other" : "pet"
            wrongPet = false
            return try reply(["pet": ["id": owner, "slug": "pet"],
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
    }
}
