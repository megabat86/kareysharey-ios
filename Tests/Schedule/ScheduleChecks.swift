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
