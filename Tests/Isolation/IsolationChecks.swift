import Foundation

@main
@MainActor
struct IsolationChecks {
    static var scheduled: Set<String> { Set(ReminderNotifications.requests.keys) }
    static let alerts = DoseReminders.shared
    static let details = DoseDetails(amount: 1, unit: "unit", route: nil)

    static func snoozeBoth(_ pet: String) async {
        for med in KareyAPI.meds {
            let success = await alerts.snooze(med.id, petID: pet)
            precondition(success)
        }
    }

    static func main() async throws {
        let session = Session()
        session.adopt(token: "one.start", slug: API.first.slug, petName: API.first.name)
        await session.refreshPets()
        precondition(session.homeMembers.map(\.id) == ["one", "two"] && session.otherPet == API.second)
        API.wrongSwitch = true
        let sibling = DoseStore()
        await sibling.startSibling(API.second, in: session)
        precondition(sibling.snapshot == nil && sibling.homeToken == nil)
        API.wrongSwitch = false
        await sibling.startSibling(API.second, in: session)
        precondition(sibling.snapshot?.pet.id == "two" && session.token == "one.start")
        let first = DoseStore()
        await first.start(session)
        precondition(first.snapshot?.pet.id == "one" && !first.stale)
        await alerts.setEnabled(true, pet: session.reminderPet!)
        await snoozeBoth("one")
        let amounts = ["shared": details, "other": details]
        precondition(first.recordGroup(KareyAPI.meds, at: Date(), details: amounts) == nil)
        precondition(sibling.recordGroup(KareyAPI.meds, at: Date(), details: amounts) == nil)
        precondition(first.pending.count == 2 && sibling.pending.count == 2)
        precondition(first.receipt!.entries.isDisjoint(with: sibling.receipt!.entries))
        precondition(sibling.undo(sibling.receipt!) == nil && first.pending.count == 2)
        precondition(first.undo(first.receipt!) == nil && sibling.pending.isEmpty)
        await first.refresh()
        await sibling.refresh()
        print("Passed independent family dose stores, overlapping IDs, separate journals and Undo")
        let red = scheduled
        let redTimes = alerts.snoozed
        precondition(red.count == 2 && alerts.enabled)

        API.wrongSwitch = true
        do {
            try await session.switchTo(API.second)
            fatalError("Accepted a switch to an unexpected owner token")
        } catch is CancellationError {}
        precondition(session.token == "one.start" && scheduled == red)
        API.wrongSwitch = false
        try await session.switchTo(API.second, opening: .records)
        precondition(session.destination == .records && session.otherPet == API.first)
        precondition(sibling.homeToken == nil)
        sibling.closeSibling()
        JournalFile.saved.removeValue(forKey: "two")
        precondition(JournalFile.ended == ["one.start"] && scheduled == red)
        precondition(!alerts.enabled && alerts.snoozed.isEmpty)

        // Reject both another ID and the correct ID with a different slug, before writing.
        let second = DoseStore()
        for wrong in [API.first, PetRef(name: "Twin", slug: "red", petID: "two")] {
            KareyAPI.replyAs = wrong
            await second.start(session)
            precondition(second.stale && second.snapshot == nil && JournalFile.saved["two"] == nil)
            precondition(scheduled == red)
        }
        KareyAPI.replyAs = nil
        await second.refresh()
        precondition(second.snapshot?.pet.id == "two" && !second.stale)
        await snoozeBoth("two")
        let blue = scheduled.subtracting(red)
        let blueTimes = alerts.snoozed
        precondition(blue.count == 2 && scheduled.count == 4)
        await session.renew(token: "two.renewal", slug: API.second.slug)
        precondition(alerts.snoozed == blueTimes && scheduled == red.union(blue))

        // Force the pet change inside the edit request, without clocks or sleeps.
        // Neither a late success nor an old credential's 401 may affect the new pet.
        for target in [API.first, API.second] {
            let old = DoseStore()
            await old.start(session)
            KareyAPI.duringEdit = {
                try await session.switchTo(target)
                if target == API.second { throw KareyAPIError.unauthorized }
            }
            _ = await old.edit(KareyAPI.meds[0], hours: 6, usual: details)
            precondition(session.reminderPet?.id == target.petID)
            precondition(alerts.snoozed == (target == API.first ? redTimes : blueTimes))
            precondition(scheduled == red.union(blue))
            precondition(old.record(KareyAPI.meds[0], at: Date(), details: details) != nil)
        }
        KareyAPI.duringEdit = nil

        let store = DoseStore()
        await store.start(session)
        func logBoth() -> String? {
            store.recordGroup(KareyAPI.meds, at: Date(), details: ["shared": details, "other": details])
        }
        JournalFile.failWrite = true
        precondition(logBoth() != nil && store.pending.isEmpty && scheduled == red.union(blue))
        JournalFile.failWrite = false
        precondition(logBoth() == nil && scheduled == red && store.pending.count == 2)
        precondition(store.undo(store.receipt!) == nil && alerts.snoozed == blueTimes)
        await store.refresh()
        precondition(store.pending.isEmpty && scheduled == red.union(blue))

        // Leave during Undo. A stale receipt must neither restore alerts nor touch the sibling.
        precondition(logBoth() == nil && scheduled == red)
        let saved = store.receipt!
        try await session.switchTo(API.first)
        precondition(store.undo(saved) != nil && alerts.snoozed == redTimes && scheduled == red)
        precondition(JournalFile.saved["one"]?.entries.isEmpty == true)
        precondition(JournalFile.saved["two"]?.entries.count == 2)

        // A fresh login, even with the same pet ID, cannot inherit the old account's plans.
        session.adopt(token: "one.fresh", slug: API.first.slug, petName: API.first.name)
        precondition(scheduled.isEmpty && !alerts.enabled && alerts.snoozed.isEmpty)
        await DoseStore().start(session)
        await snoozeBoth("one")
        API.expired = true
        await session.refreshPets()
        precondition(!session.signedIn && scheduled.isEmpty && Keychain.values.isEmpty)

        // A pet deletion returns a new session for a survivor. Prune immediately,
        // without relying on a second family request to cancel the deleted pet.
        API.expired = false
        JournalFile.saved.removeAll()
        session.adopt(token: "one.restart", slug: API.first.slug, petName: API.first.name)
        await session.refreshPets()
        await DoseStore().start(session)
        await snoozeBoth("one")
        let survivors = scheduled
        try await session.switchTo(API.second)
        await DoseStore().start(session)
        await snoozeBoth("two")
        precondition(scheduled.count == 4)
        API.members = [API.first]
        session.afterDeletion(token: "one.return", slug: API.first.slug, petName: API.first.name)
        precondition(scheduled == survivors && session.pets == [API.first])
        await session.signOut()
        precondition(!session.signedIn && scheduled.isEmpty && Keychain.values.isEmpty)
        // An expired session must not be mistaken for a deleted account.
        let sample = FeedingMenu(simple: .init(grams: nil, kcal: 100))
        session.adopt(token: "one.plan", slug: API.first.slug, petName: API.first.name)
        let owner = session.reminderPet!
        let entry = MealEntry(scheduled: nil, fedAt: Date(), grams: 15, kcal: nil, note: "")
        let issue = await alerts.saveMeal(sample, pet: owner)
        precondition(issue == nil && alerts.logMeal(entry, replacing: nil, pet: owner) == nil)
        session.forget()
        precondition(alerts.menu == nil && alerts.mealEntries.isEmpty)
        session.adopt(token: "one.again", slug: API.first.slug, petName: API.first.name)
        precondition(alerts.menu == sample && alerts.mealEntries == [entry])
        await session.signOut()
        session.adopt(token: "one.back", slug: API.first.slug, petName: API.first.name)
        precondition(alerts.menu == sample && alerts.mealEntries == [entry])
        API.members = [API.first, API.second]
        await session.refreshPets()
        try await session.switchTo(API.second)
        let other = session.reminderPet!
        let otherIssue = await alerts.saveMeal(sample, pet: other)
        precondition(otherIssue == nil)
        await session.refreshPets()
        // Deleting just one pet can return no replacement session. Keep the sibling.
        session.afterDeletionWithoutSession(wholeAccount: false)
        session.adopt(token: "two.new", slug: API.second.slug, petName: API.second.name)
        precondition(alerts.menu == nil && alerts.mealEntries.isEmpty)
        session.adopt(token: "one.returning", slug: API.first.slug, petName: API.first.name)
        precondition(alerts.menu == sample && alerts.mealEntries == [entry])
        await session.refreshPets()
        session.afterDeletionWithoutSession(wholeAccount: true)
        session.adopt(token: "one.new", slug: API.first.slug, petName: API.first.name)
        precondition(alerts.menu == nil && alerts.mealEntries.isEmpty)
        print("Session, dose journal, meal retention, account deletion, undo and reminder isolation checks passed")
    }
}
