import Foundation

@main
@MainActor
struct ReminderChecks {
    typealias Center = ReminderNotifications
    static let a = Pet(id: "test-one", name: "Example", slug: "first")
    static let b = Pet(id: "test-two", name: "Example", slug: "second")
    static let now = Date().addingTimeInterval(-10)
    static let savedKey = "medication-reminders-v2"
    static let oldKey = "medication-reminders-v1"
    static let unrelated = "other.category"
    static var requests: Set<String> { Set(Center.requests.keys).subtracting([unrelated]) }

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

    static func main() async throws {
        // Simulate an upgrade with one pending dose and one user snooze.
        open(a)
        var plan = ReminderPlan()
        plan.update(from: snapshot(a), excluding: [])
        plan.automatic = true
        let original = plan.snoozeCandidate("same", now: now)!
        plan.replace("same", with: original)
        let legacy = try JSONEncoder().encode(plan).base64EncodedString()
        Keychain.set(legacy, for: oldKey)
        Center.requests[unrelated] = LocalAlert(id: unrelated, time: .daily(30))
        Center.deliveredIDs = [original.requestID, unrelated, MealPlan.prefix + "orphan"]
        let manager = DoseReminders()
        await manager.sync(snapshot(a), token: token(a), excluding: [])
        precondition(manager.enabled && manager.snoozed["same"] == original.fire)
        precondition(Keychain.get(oldKey) == nil && requests == plan.ids)
        precondition(Center.deliveredIDs == [original.requestID, unrelated] && Center.prompts == 0)
        print("Passed v1 upgrade, unchanged request IDs and scoped orphan cleanup")

        open(b, in: manager)
        await manager.sync(snapshot(b), token: token(b), excluding: [])
        precondition(!manager.enabled && manager.snoozed.isEmpty && requests == plan.ids)
        await manager.setEnabled(true, pet: identity(b))
        let didSnooze = await manager.snooze("same", petID: b.id)
        let blue = try saved().doses[b.id]!
        precondition(didSnooze && blue.ids.isDisjoint(with: plan.ids) && requests == plan.ids.union(blue.ids))
        let blueTimes = manager.snoozed
        await manager.handle(requestID: original.requestID, delivered: now, snooze: false)
        precondition(manager.review?.pet == identity(a) && manager.review?.kind == .medication("same"))
        await manager.handle(requestID: original.requestID, delivered: now, snooze: true)
        let red = try saved().doses[a.id]!
        let changed = red.entries["same"]!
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

        Center.beforePermission = { open(b, in: restored) }
        issue = await restored.saveMeal(first, pet: identity(a))
        precondition(issue != nil && restored.menu == nil && requests == red.ids)
        await restored.sync(snapshot(b), token: token(b), excluding: [])
        Center.allowed = false
        await restored.setEnabled(true, pet: identity(b))
        precondition(!restored.enabled)
        Center.allowed = true
        Center.beforeAdd = { restored.reset() }
        let late = await restored.snooze("same", petID: b.id)
        precondition(!late && requests.isEmpty && Keychain.get(savedKey) == nil)
        precondition(Center.requests[unrelated] != nil && Center.deliveredIDs == [unrelated])
        Keychain.set(legacy, for: oldKey)
        let foreign = DoseReminders()
        precondition(!foreign.enabled && !foreign.isCurrent(original.requestID) && Keychain.get(oldKey) == nil)
        Keychain.set("broken", for: savedKey)
        precondition(DoseReminders().menu == nil && Keychain.get(savedKey) == nil)
        print("Passed interrupted permission, denial, reset during add, unrelated alerts and invalid storage")
    }
}
