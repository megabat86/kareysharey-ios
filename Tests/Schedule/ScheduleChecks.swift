// Compile alongside Models.swift, UpcomingAgenda.swift, ReminderPlan.swift and DoseJournal.swift.
import Foundation

@main
struct ScheduleChecks {
    static func main() throws {
        let now = Date(timeIntervalSince1970: 1782230400)
        let pet = Pet(id: "test-only", name: "Example", slug: "test-pet")
        func med(_ id: Int, _ due: Int?, _ last: Int = -7200, prn: Bool = false) -> Medication {
            Medication(id: "\(id)", name: "Example \(id)", strength: "", presentation: "",
                       perDose: 0.5, intervalHours: prn ? nil : 6, asNeeded: prn,
                       lastDose: now.addingTimeInterval(Double(last)),
                       nextDue: due.map { now.addingTimeInterval(Double($0)) })
        }
        let meds = [med(1, -300), med(2, 0), med(3, 1), med(4, 3600), med(5, 7200), med(6, nil), med(7, nil, prn: true)]
        func snapshot(_ list: [Medication], _ rows: [Dose] = []) -> UpcomingSnapshot {
            UpcomingSnapshot(pet: pet, medications: list, doses: rows, appointments: [], fetchedAt: now)
        }
        let fresh = snapshot(meds)
        let agenda = UpcomingAgenda(snapshot: fresh, now: now, calendar: .current, pending: [], failed: [])
        precondition(agenda.groups.map(\.id) == [.overdue, .next, .later, .unknown, .asNeeded])
        precondition(agenda.groups[1].medications.map(\.id) == ["2", "3"])
        precondition(agenda.groups.flatMap(\.medications).count == 7)
        let batch = DoseBatch(snapshot: fresh, now: now, calendar: .current, pending: [],
                              failed: [], snoozed: [:], stale: false)
        precondition(batch.suggested == ["1", "2", "3", "4"])
        var ids = batch.suggested
        ids.remove("2")
        ids.insert("5")
        let picked = batch.available.filter { ids.contains($0.id) }
        precondition(picked.map(\.id) == ["1", "3", "4", "5"])
        precondition(batch.available.map(\.id).contains("7") && !batch.available.map(\.id).contains("6"))
        precondition(batch.caution(meds[4], at: now) != nil)
        let limited = DoseBatch(snapshot: fresh, now: now, calendar: .current, pending: ["1"],
                                failed: ["2"], snoozed: ["3": now.addingTimeInterval(60)], stale: false)
        precondition(limited.suggested == ["4"] && limited.available.count == 4)
        precondition(DoseBatch(snapshot: fresh, now: now, calendar: .current, pending: [],
                               failed: [], snoozed: [:], stale: true).suggested.isEmpty)
        var group = DoseJournal(petID: pet.id, cached: fresh)
        precondition(group.addGroup([], at: now, now: now) != nil)
        precondition(group.addGroup([meds[0], meds[0]], at: now, now: now) != nil)
        precondition(group.entries.isEmpty)
        precondition(group.addGroup(picked, at: now, now: now) == nil)
        precondition(Set(group.entries.map(\.id)).count == 4 && group.pending["2"] == nil)
        precondition(group.entries.allSatisfy { $0.givenAt == now })
        precondition(group.addGroup([meds[1], meds[3]], at: now, now: now) != nil)
        precondition(group.entries.count == 4 && group.pending["2"] == nil)
        precondition(!batch.changes(in: fresh, selected: ids, pending: ["2"]))
        precondition(batch.changes(in: fresh, selected: ids, pending: ["3"]))
        precondition(batch.changes(in: snapshot(Array(meds.dropFirst())), selected: ids, pending: []))
        let sms = Dose(id: "sms", medicationID: "3", name: "Example 3", givenAt: now.addingTimeInterval(-15), loggedAt: now)
        precondition(batch.changes(in: snapshot(meds, [sms]), selected: ids, pending: []))
        try group.reconcile(snapshot(meds, [sms]))
        precondition(group.failed == ["3"] && group.entries.count == 4)
        print("Passed selection, extras, time, offline group, atomic rollback and SMS conflict checks")
        var plan = ReminderPlan()
        plan.update(from: fresh, excluding: [])
        plan.automatic = true
        precondition(plan.schedule(now: now).count == 3)
        let later = plan.snoozeCandidate("1", now: now)!
        precondition(later.fire == now.addingTimeInterval(1500))
        plan.replace("1", with: later)
        plan.update(from: fresh, excluding: ["4"])
        precondition(plan.schedule(now: now).count == 3 && plan.entries["1"]?.due == meds[0].nextDue)
        precondition(plan.snoozeCandidate("7", now: now) == nil)
        var journal = DoseJournal(petID: pet.id, cached: fresh)
        precondition(journal.add(meds[0], at: now.addingTimeInterval(1), now: now) != nil)
        precondition(journal.add(meds[0], at: now, now: now) == nil)
        precondition(journal.add(meds[0], at: now, now: now) != nil)
        precondition(journal.add(meds[1], at: now, now: now) == nil)
        let encoded = try JSONEncoder().encode(journal)
        var restored = try JSONDecoder().decode(DoseJournal.self, from: encoded)
        try restored.reconcile(fresh)
        precondition(restored.entries.map(\.id) == journal.entries.map(\.id) && restored.failed.isEmpty)
        let other = UpcomingSnapshot(pet: Pet(id: "another", name: "Other", slug: "other"),
                                     medications: [], doses: [], appointments: [], fetchedAt: now)
        do {
            try restored.reconcile(other)
            fatalError("Wrong pet accepted")
        } catch KareyAPIError.invalidResponse {}
        precondition(restored.cached == fresh)
        let posted = Dose(id: "example", medicationID: "1", name: "Example 1", givenAt: now, loggedAt: now)
        var changed = meds
        changed[0] = med(1, 21600, 0)
        changed[1] = med(2, 21000, -600)
        try restored.reconcile(snapshot(changed, [posted]))
        precondition(restored.pending.count == 1 && restored.failed == ["2"])
        precondition(restored.add(changed[0], at: now, now: now) != nil)
        try restored.reconcile(snapshot([changed[0]], [posted]))
        precondition(restored.display?.medications.count == 2 && restored.failed == ["2"])
        print("Passed seven-medication agenda, reminders, offline replay, wrong pet, duplicate, changed and removed medication checks")
    }
}
