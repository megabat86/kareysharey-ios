import Foundation

@main
@MainActor
struct ReminderChecks {
    typealias Center = ReminderNotifications
    static let a = Pet(id: "test-one", name: "Example A", slug: "first")
    static let b = Pet(id: "test-two", name: "Example B", slug: "second")
    static let now = Date().addingTimeInterval(-10)
    static let savedKey = "medication-reminders-v2"
    static let oldKey = "medication-reminders-v1"
    static let unrelated = "other.category"
    // Keep primary/snooze counts independent of the rolling window of dated requests.
    static var requests: Set<String> {
        Set(Center.requests.keys.filter { $0 != unrelated && !$0.contains(".after.") && !$0.contains(".at.") })
    }

    static func identity(_ pet: Pet) -> ReminderPet { ReminderPet(id: pet.id, slug: pet.slug) }
    static func token(_ pet: Pet) -> String { pet.id + ".fixture" }
    static func open(_ pet: Pet, in manager: DoseReminders? = nil) {
        Keychain.set(token(pet), for: "token")
        Keychain.set(pet.slug, for: "slug")
        manager?.select(identity(pet))
    }
    static func snapshot(_ pet: Pet, shift: Double = 0) -> UpcomingSnapshot {
        func med(_ id: String, due: Double) -> Medication {
            Medication(id: id, name: "Example", strength: "", presentation: "", perDose: 1,
                       intervalHours: 6, asNeeded: false, lastDose: nil, nextDue: now.addingTimeInterval(due))
        }
        return UpcomingSnapshot(pet: pet, medications: [med("same", due: -60 + shift), med("next", due: 3600)],
                                doses: [], appointments: [], fetchedAt: now)
    }
    static func saved() throws -> ReminderBook {
        let data = Data(base64Encoded: Keychain.get(savedKey)!)!
        let result = try JSONDecoder().decode(ReminderBook.self, from: data)
        precondition(result.valid(for: result.active!))
        return result
    }
    static func menu(_ count: Int) -> FeedingMenu {
        var result = FeedingMenu(targetKcal: 800, foods: [FeedingFood(name: "Example", amount: 2, unit: "cups", kcal: 800)])
        result.minutes = (1...count).map { $0 * 240 }
        result.enabled = true
        return result
    }

    static func checkCalendar() {
        let calendar = Calendar.current
        let morning = calendar.date(from: DateComponents(year: 2026, month: 1, day: 19, hour: 7))!
        var food = menu(2)
        food.minutes = [480, 23 * 60 + 45]
        var plan = MealPlan(pet: identity(a), menu: food)
        for i in plan.slots.indices { plan.slots[i].startsAt = morning }
        let first = plan.slots[0], last = plan.slots[1]
        let breakfast = first.occurrence(on: morning)!, dinner = last.occurrence(on: morning)!
        let afterMidnight = dinner.addingTimeInterval(45 * 60)
        let nextDay = first.occurrence(on: afterMidnight)!
        var book = ReminderBook()
        book.meals[a.id] = plan
        let after = book.schedule(now: afterMidnight.addingTimeInterval(-60))
        let overnight = after.filter { $0.id == last.datedID(dinner) }
        precondition(overnight.count == 1 && overnight[0].time == .once(afterMidnight))
        precondition(plan.match(overnight[0].id, delivered: afterMidnight)?.due == dinner)
        precondition(plan.match(last.requestID, delivered: dinner)?.due == dinner)

        let entry = MealEntry(scheduled: breakfast, fedAt: morning, grams: nil, kcal: 89, note: "")
        plan.updateCompletions([entry], now: morning)
        book.meals[a.id] = plan
        let early = book.schedule(now: morning)
        precondition(!early.contains { $0.id == first.requestID || $0.id == first.datedID(breakfast) })
        precondition(early.contains { $0.id == first.datedID(nextDay, primary: true) && $0.time == .once(nextDay) })
        precondition(early.contains { $0.id == last.requestID && $0.time == .daily(last.minute) })
        precondition(after.contains { $0.id == first.requestID })
        print("Passed overnight follow-up routing and early meal suppression")
    }

    static func checkMovedMeals() throws {
        let calendar = Calendar.current
        let now = calendar.date(from: DateComponents(year: 2026, month: 1, day: 19, hour: 9))!
        func at(_ hour: Int, _ minute: Int = 0) -> Date {
            calendar.date(bySettingHour: hour, minute: minute, second: 0, of: now)!
        }
        let pet = identity(a)
        var food = menu(2)
        food.minutes = [480, 1080]
        food.enabled = false
        var plan = MealPlan(pet: pet, menu: food, now: now)
        let fed = MealEntry(scheduled: at(8), fedAt: at(8, 10), grams: 75, kcal: nil, note: "Finished")
        plan.updateCompletions([fed], now: now)
        food.minutes = [600, 1080]
        plan = MealPlan(pet: pet, menu: food, previous: plan, now: now)
        plan.updateCompletions([fed], now: now)
        precondition(plan.slots.isEmpty && plan.originalOccurrence(at(10)) == at(8))
        let data = try JSONEncoder().encode(plan)
        plan = try JSONDecoder().decode(MealPlan.self, from: data)
        food.enabled = true
        food.minutes = [1080, 1425]
        plan = MealPlan(pet: pet, menu: food, previous: plan, now: now)
        plan.updateCompletions([fed], now: now)
        let moved = at(23, 45)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: moved)!
        precondition(plan.originalOccurrence(moved) == fed.scheduled && plan.lastFed == fed.fedAt)
        precondition(plan.originalOccurrence(tomorrow) == tomorrow && plan.originalOccurrence(at(10)) == at(10))
        precondition(plan.completed?.contains(at(10)) == false)
        let slot = plan.slots[1]
        func alerts(_ value: MealPlan, _ date: Date) -> Set<String> {
            Set(ReminderBook(active: pet, meals: [pet.id: value]).schedule(now: date).map(\.id))
        }
        let today = alerts(plan, now)
        precondition(!today.contains(slot.requestID) && !today.contains(slot.datedID(moved)))
        precondition(today.contains(slot.datedID(tomorrow, primary: true)))
        precondition(today.contains(plan.slots[0].requestID))
        let midnight = calendar.startOfDay(for: tomorrow)
        var reopened = MealPlan(pet: pet, menu: food, previous: plan, now: midnight)
        reopened.updateCompletions([fed], now: midnight)
        let nextDay = alerts(reopened, midnight)
        precondition(nextDay.contains(slot.requestID) && !nextDay.contains(slot.datedID(moved)))
        let sibling = MealPlan(pet: identity(b), menu: food, previous: plan, now: now)
        precondition(sibling.originalOccurrence(moved) == moved && sibling.completed == nil)
        plan.updateCompletions([], now: now)
        precondition(plan.originalOccurrence(moved) == moved && plan.completed == nil)
        let afterDelete = alerts(plan, now)
        precondition(afterDelete.contains(slot.requestID) && afterDelete.contains(slot.datedID(moved)))
        print("Passed repeated time changes, alerts off, restart, overnight suppression, pet isolation and deletion")
    }

    static func checkMealLog() async throws {
        let first = Pet(id: "journal-one", name: "Example A", slug: "journal-a")
        let second = Pet(id: "journal-two", name: "Example B", slug: "journal-b")
        let pet = identity(first)
        open(first)
        // Simulate reopening with two established schedules one minute after the meal.
        let calendar = Calendar.current
        let recent = Date().addingTimeInterval(-60)
        let parts = calendar.dateComponents([.hour, .minute], from: recent)
        var food = FeedingMenu(simple: .init(grams: 40, kcal: nil))
        food.minutes = [parts.hour! * 60 + parts.minute!]
        food.enabled = true
        var stored = ReminderBook()
        stored.active = pet
        for item in [first, second] {
            var plan = MealPlan(pet: identity(item), menu: food)
            plan.slots[0].startsAt = recent.addingTimeInterval(-86_400)
            stored.meals[item.id] = plan
        }
        Keychain.set(try JSONEncoder().encode(stored).base64EncodedString(), for: savedKey)
        let manager = DoseReminders()
        await manager.sync(snapshot(first), token: token(first), excluding: [])
        let slot = stored.meals[first.id]!.slots[0]
        let sibling = stored.meals[second.id]!.slots[0]
        let due = slot.occurrence(on: recent)!
        let follow = slot.datedID(due), other = sibling.datedID(due)
        let fire = due.addingTimeInterval(45 * 60)
        precondition(Center.requests[follow]?.time == .once(fire) && Center.requests[other]?.time == .once(fire))
        await manager.handle(requestID: slot.requestID, delivered: recent, snooze: false)
        precondition(manager.review?.pet == pet && manager.reviewMealDate == due && manager.mealEntries.isEmpty)
        manager.consumeReview()
        let entry = MealEntry(scheduled: due, fedAt: recent, grams: 42, kcal: nil, note: "Finished")
        precondition(manager.logMeal(entry, replacing: nil, pet: identity(second)) != nil)
        precondition(manager.logMeal(entry, replacing: nil, pet: pet) == nil)
        await manager.sync(snapshot(first), token: token(first), excluding: [])
        precondition(Center.requests[follow] == nil && Center.requests[other]?.time == .once(fire))
        precondition(manager.mealEntries == [entry] && Center.requests[slot.requestID]?.time == .daily(slot.minute))
        precondition(Center.requests[slot.requestID]?.notice?.body.contains("Last fed") == true)
        precondition(!manager.isCurrent(follow) && manager.isCurrent(other))
        precondition(manager.logMeal(entry, replacing: nil, pet: pet) != nil)
        await manager.handle(requestID: slot.requestID, delivered: recent, snooze: true)
        precondition(manager.mealPlan?.slots[0].later == nil)
        precondition(manager.deleteMeal(entry, pet: pet) == nil)
        await manager.sync(snapshot(first), token: token(first), excluding: [])
        precondition(Center.requests[follow]?.time == .once(fire))
        let yesterday = calendar.date(byAdding: .day, value: -1, to: due)!
        let late = MealEntry(scheduled: yesterday, fedAt: yesterday.addingTimeInterval(7200),
                             grams: nil, kcal: 123, note: "")
        precondition(manager.logMeal(late, replacing: nil, pet: pet) == nil)
        precondition(manager.logMeal(entry, replacing: nil, pet: pet) == nil)
        let error = await manager.saveMeal(food, pet: pet, petName: first.name)
        precondition(error == nil)
        manager.reset()
        Keychain.set(nil, for: "token")
        Keychain.set(nil, for: "slug")
        for _ in 0..<100 where Center.requests.keys.contains(where: LocalAlert.owned) { await Task.yield() }
        precondition(manager.menu == nil && manager.mealEntries.isEmpty)
        precondition(!Center.requests.keys.contains(where: LocalAlert.owned))
        open(second, in: manager)
        precondition(manager.mealEntries.isEmpty)
        await manager.sync(snapshot(second), token: token(second), excluding: [])
        let restoredSlot = manager.mealPlan!.slots[0]
        precondition(Center.requests[restoredSlot.datedID(due)]?.time == .once(fire))
        open(first, in: manager)
        await manager.sync(snapshot(first), token: token(first), excluding: [])
        precondition(manager.menu == food && manager.mealEntries == [entry, late])
        precondition(manager.mealEntries.last?.scheduled == yesterday)
        print("Passed automatic follow-up, log, delete, pet isolation and restoration after sign-out")
    }

    static func main() async throws {
        // Simulate an upgrade with one pending dose and one user snooze.
        open(a)
        var plan = ReminderPlan()
        plan.update(from: snapshot(a), excluding: [])
        plan.automatic = true
        let original = plan.snoozeCandidate("same", now: now)!
        plan.replace("same", with: original)
        // Older installs have pending alerts but no display text in the saved plan.
        for (id, var entry) in plan.entries {
            entry.notice = nil
            plan.replace(id, with: entry)
            Center.requests[entry.requestID] = entry.alert
        }
        let legacy = try JSONEncoder().encode(plan).base64EncodedString()
        Keychain.set(legacy, for: oldKey)
        Center.requests[unrelated] = LocalAlert(id: unrelated, time: .daily(30))
        Center.deliveredIDs = [original.requestID, unrelated, MealPlan.prefix + "orphan"]
        let manager = DoseReminders()
        await manager.sync(snapshot(a), token: token(a), excluding: [])
        precondition(manager.enabled && manager.snoozed["same"] == original.fire)
        precondition(Keychain.get(oldKey) == nil && requests == plan.ids)
        precondition(plan.ids.allSatisfy { Center.requests[$0]?.notice?.title == "Example A · Example" })
        precondition(Center.deliveredIDs == [original.requestID, unrelated] && Center.prompts == 0)
        print("Passed v1 upgrade, unchanged request IDs and scoped orphan cleanup")

        open(b, in: manager)
        await manager.sync(snapshot(b), token: token(b), excluding: [])
        precondition(!manager.enabled && manager.snoozed.isEmpty && requests == plan.ids)
        await manager.setEnabled(true, pet: identity(b))
        let didSnooze = await manager.snooze("same", petID: b.id)
        let blue = try saved().doses[b.id]!
        precondition(didSnooze && blue.ids.isDisjoint(with: plan.ids) && requests == plan.ids.union(blue.ids))
        precondition(blue.ids.allSatisfy { Center.requests[$0]?.notice?.title == "Example B · Example" })
        precondition(plan.ids.allSatisfy { Center.requests[$0]?.notice?.title == "Example A · Example" })
        let blueTimes = manager.snoozed
        await manager.handle(requestID: original.requestID, delivered: now, snooze: false)
        precondition(manager.review?.pet == identity(a) && manager.review?.kind == .medication("same"))
        await manager.handle(requestID: original.requestID, delivered: now, snooze: true)
        let red = try saved().doses[a.id]!
        let changed = red.entries["same"]!
        precondition(Center.requests[changed.requestID]?.notice?.title == "Example A · Example")
        precondition(manager.review == nil && !manager.isCurrent(original.requestID))
        precondition(changed.requestID != original.requestID && abs(changed.fire.timeIntervalSinceNow - 1500) < 5)
        precondition(manager.snoozed == blueTimes && requests == red.ids.union(blue.ids))
        await manager.handle(requestID: original.requestID, delivered: now, snooze: false)
        precondition(manager.review == nil)
        await manager.sync(snapshot(a), token: token(b), excluding: ["same"])
        await manager.sync(snapshot(b, shift: 120), token: b.id + ".old", excluding: ["same"])
        precondition(requests == red.ids.union(blue.ids))
        print("Passed two pets sharing medication IDs, inactive actions and stale requests")

        let restored = DoseReminders()
        precondition(restored.snoozed == blueTimes && restored.isCurrent(changed.requestID))
        let cancelled = restored.cancel(["same"], pet: b)
        let renamed = Pet(id: b.id, name: "New B", slug: b.slug)
        restored.undo(cancelled, snapshot: snapshot(renamed), excluding: [])
        let undone = try saved().doses[b.id]!.entries["same"]!
        precondition(undone.notice?.title == "New B · Example" && undone.snooze == blueTimes["same"])
        await restored.sync(snapshot(b), token: token(b), excluding: ["same"])
        precondition(restored.snoozed.isEmpty && requests == red.ids.union([blue.entries["next"]!.requestID]))
        await restored.setEnabled(false, pet: identity(b))
        precondition(requests == red.ids && !restored.enabled)
        await restored.sync(snapshot(b), token: token(b), excluding: [])
        let oneOff = await restored.snooze("same", petID: b.id)
        precondition(oneOff && requests.count == 3 && !restored.enabled)
        let before = requests
        Keychain.failWrites = true
        let failed = await restored.snooze("same", petID: b.id)
        Keychain.failWrites = false
        precondition(!failed && requests == before)
        Center.failNext = true
        let rolledBack = await restored.snooze("same", petID: b.id)
        precondition(!rolledBack && requests == before)
        await restored.sync(snapshot(b, shift: 120), token: token(b), excluding: [])
        precondition(restored.snoozed.isEmpty && requests == red.ids)
        print("Passed restart, pending exclusion, per-pet disable, one-off, rollback and changed schedule")

        let first = menu(4)
        var second = menu(1)
        second.snoozeMinutes = 17
        var issue = await restored.saveMeal(second, pet: identity(b))
        precondition(issue == nil)
        let bSlot = try saved().meals[b.id]!.slots[0]
        open(a, in: restored)
        issue = await restored.saveMeal(first, pet: identity(a))
        precondition(issue == nil && requests.count == 7 && restored.menu == first)
        let aSlots = try saved().meals[a.id]!.slots
        let meal = aSlots[0].requestID
        precondition(meal != bSlot.requestID && Center.requests[meal]?.time == .daily(240))
        await restored.handle(requestID: meal, delivered: now, snooze: true)
        await restored.handle(requestID: bSlot.requestID, delivered: now, snooze: true)
        let meals = try saved().meals
        let aLater = meals[a.id]!.slots[0].later!
        let bLater = meals[b.id]!.slots[0].later!
        precondition(abs(aLater.fire.timeIntervalSinceNow - 45 * 60) < 5)
        precondition(abs(bLater.fire.timeIntervalSinceNow - 17 * 60) < 5)
        let all = requests
        precondition(all.count == 9 && red.ids.isSubset(of: all))
        await restored.handle(requestID: meal, delivered: now, snooze: true)
        await restored.handle(requestID: bLater.requestID, delivered: now, snooze: true)
        precondition(requests == all)
        await restored.handle(requestID: bLater.requestID, delivered: now, snooze: false)
        precondition(restored.review == ReminderTarget(pet: identity(b), kind: .meal, requestID: bLater.requestID))
        var edited = first
        edited.foods[0].name = "Changed"
        edited.minutes.removeLast()
        issue = await restored.saveMeal(edited, pet: identity(a))
        precondition(issue == nil && requests == all.subtracting([aSlots.last!.requestID]))
        precondition(DoseReminders().menu == edited)
        edited.enabled = false
        issue = await restored.saveMeal(edited, pet: identity(a))
        precondition(issue == nil && requests == red.ids.union([bSlot.requestID, bLater.requestID]))
        precondition(restored.enabled && restored.review?.pet == identity(b))
        restored.retainFamily([PetRef(name: a.name, slug: a.slug, petID: a.id)], token: token(a))
        precondition(restored.review == nil && requests == red.ids)
        print("Passed independent daily meals, same-time slots, custom/default snooze, single use and family pruning")

        // In-app snooze and the notification action share one allowance for today's meal.
        var midnight = menu(1)
        midnight.minutes = [0]
        issue = await restored.saveMeal(midnight, pet: identity(a))
        let slot = restored.mealPlan!.slots[0]
        await restored.snoozeToday(slot, pet: identity(a))
        let once = requests
        precondition(issue == nil && once.count == red.ids.count + 2)
        await restored.handle(requestID: slot.requestID, delivered: Date(), snooze: true)
        precondition(requests == once)
        midnight.enabled = false
        issue = await restored.saveMeal(midnight, pet: identity(a))
        precondition(issue == nil && requests == red.ids)
        // The capacity policy reserves unrelated requests and schedules medications first.
        for i in 1...61 { Center.requests["other-\(i)"] = LocalAlert(id: "other-\(i)", time: .daily(120)) }
        issue = await restored.saveMeal(first, pet: identity(a))
        precondition(issue != nil && Center.requests.count == 64 && red.ids.isSubset(of: requests))
        for i in 1...61 { Center.requests["other-\(i)"] = nil }
        issue = await restored.saveMeal(edited, pet: identity(a))
        precondition(issue == nil && requests == red.ids)
        print("Passed in-app meal snooze and medication priority at capacity")

        // Use a pet without a saved menu so prior local preferences cannot mask a stale save.
        let fresh = Pet(id: "test-fresh", name: "Example", slug: "fresh")
        Center.beforePermission = { open(fresh, in: restored) }
        issue = await restored.saveMeal(first, pet: identity(a))
        precondition(issue != nil && restored.menu == nil && requests == red.ids)
        await restored.sync(snapshot(fresh), token: token(fresh), excluding: [])
        Center.allowed = false
        await restored.setEnabled(true, pet: identity(fresh))
        precondition(!restored.enabled)
        Center.allowed = true
        Center.beforeAdd = { restored.reset() }
        let late = await restored.snooze("same", petID: fresh.id)
        precondition(!late && requests.isEmpty && Keychain.get(savedKey) == nil)
        precondition(Center.requests[unrelated] != nil && Center.deliveredIDs == [unrelated])
        Keychain.set(legacy, for: oldKey)
        let foreign = DoseReminders()
        precondition(!foreign.enabled && !foreign.isCurrent(original.requestID) && Keychain.get(oldKey) == nil)
        Keychain.set("broken", for: savedKey)
        precondition(DoseReminders().menu == nil && Keychain.get(savedKey) == nil)
        print("Passed interrupted permission, denial, reset during add, unrelated alerts and invalid storage")
        checkCalendar()
        try checkMovedMeals()
        try await checkMealLog()
    }
}
