// Compile alongside Models.swift, UpcomingAgenda.swift, ReminderPlan.swift and DoseJournal.swift.
import Foundation

@main
struct ScheduleChecks {
    static func checkPrescriptionHistory() throws {
        // A pre-upgrade cache uses Foundation reference dates. A stale read must stay tied
        // to its own fetch time and pet, even when the device clock has moved on.
        let legacy = """
        {"petID":"a","entries":[],"cached":{"pet":{"id":"a","name":"A","slug":"a"},
          "medications":[],"appointments":[],"fetchedAt":10000,
          "doses":[{"id":"sms","medicationID":"9","name":"Amantadine",
                    "givenAt":9000,"loggedAt":9010,"source":"sms"}]}}
        """
        var journal = try JSONDecoder().decode(DoseJournal.self, from: Data(legacy.utf8))
        let history = journal.display!
        precondition(history.recentPrescriptions.map(\.id) == ["sms"])
        let now = history.fetchedAt
        let med = Medication(id: "9", name: "Amantadine", strength: "", presentation: "capsule",
                             perDose: nil, intervalHours: 8, asNeeded: false, lastDose: history.doses[0].givenAt,
                             nextDue: now.addingTimeInterval(600))
        let active = UpcomingSnapshot(pet: history.pet, medications: [med], doses: history.doses,
                                      appointments: [], fetchedAt: now)
        precondition(active.recentPrescriptions.isEmpty)
        var plan = ReminderPlan()
        plan.update(from: active, excluding: [])
        plan.automatic = true
        precondition(plan.schedule(now: now).count == 1)
        plan.update(from: history, excluding: [])
        precondition(plan.entries.isEmpty && plan.schedule(now: now).isEmpty)
        let batch = DoseBatch(snapshot: history, now: now, calendar: .current, pending: [],
                              failed: [], snoozed: [:], stale: false)
        precondition(batch.available.isEmpty && batch.suggested.isEmpty)
        precondition(journal.add(med, at: now, now: now) != nil)

        // A pending medication removed on the server stays visible once for review.
        try journal.reconcile(active)
        precondition(journal.add(med, at: now, now: now) == nil)
        try journal.reconcile(history)
        precondition(journal.failed == ["9"] && journal.display?.medications == [med])
        precondition(journal.display?.recentPrescriptions.isEmpty == true)
        let siblingDose = Dose(id: "other", medicationID: "9", name: "Other", givenAt: now, loggedAt: now)
        let sibling = UpcomingSnapshot(pet: Pet(id: "b", name: "B", slug: "b"), medications: [],
                                       doses: [siblingDose], appointments: [], fetchedAt: now)
        do {
            try journal.reconcile(sibling)
            fatalError("Accepted a sibling's prescription history")
        } catch KareyAPIError.invalidResponse {}
        precondition(journal.cached == history && sibling.recentPrescriptions == [siblingDose])
        print("Passed cached prescription, reminder, batch, pending dose and sibling isolation checks")
    }

    static func main() throws {
        try checkPrescriptionHistory()
        let now = Date(timeIntervalSince1970: 1782230400)
        let pet = Pet(id: "test-only", name: "Example", slug: "test-pet")
        func med(_ id: Int, _ due: Int?, _ last: Int = -7200, prn: Bool = false) -> Medication {
            Medication(id: "\(id)", name: "Example \(id)", strength: "", presentation: "",
                       perDose: 0.5, intervalHours: prn ? nil : 6, asNeeded: prn,
                       lastDose: now.addingTimeInterval(Double(last)),
                       nextDue: due.map { now.addingTimeInterval(Double($0)) })
        }
        let meds = [med(1, -300), med(2, 0), med(3, 1), med(4, 3300), med(5, 7200), med(6, nil), med(7, nil, prn: true)]
        func snapshot(_ list: [Medication], _ rows: [Dose] = []) -> UpcomingSnapshot {
            UpcomingSnapshot(pet: pet, medications: list, doses: rows, appointments: [], fetchedAt: now)
        }
        let fresh = snapshot(meds)
        let agenda = UpcomingAgenda(snapshot: fresh, now: now, calendar: .current, pending: [], failed: [])
        precondition(agenda.groups.map(\.kind) == [.next, .later, .unknown, .asNeeded])
        precondition(agenda.groups[0].medications.map(\.id) == ["1", "2", "3", "4"])
        let six = med(10, 0)
        let eight = Medication(id: "11", name: "Eight", strength: "", presentation: "",
                               perDose: 1, intervalHours: 8, asNeeded: false,
                               lastDose: now.addingTimeInterval(43 * 60 - 8 * 3600),
                               nextDue: now.addingTimeInterval(43 * 60))
        let mixed = snapshot([med(12, 86 * 60), eight, six, med(13, 3600), med(14, 3601), med(15, -7200, -28800)])
        let grouped = UpcomingAgenda(snapshot: mixed, now: now, calendar: .current, pending: [], failed: [])
        precondition(grouped.groups.map(\.kind) == [.overdue, .next, .later])
        precondition(grouped.groups[1].medications == [six, eight, med(13, 3600)])
        precondition(grouped.groups[2].medications.map(\.id) == ["14", "12"])
        let mixedBatch = DoseBatch(snapshot: mixed, now: now, calendar: .current, pending: [],
                                   failed: [], snoozed: [:], stale: false)
        precondition(mixedBatch.suggested == ["10", "11", "13"])
        let past = snapshot([med(20,-5400,-43800), med(21,-6500,-45000), med(22,-7200,-45900),
                             med(23,0), med(24,nil,prn:true), med(25,-6000,-40100)])
        let late = UpcomingAgenda(snapshot: past, now: now, calendar: .current, pending: ["25"], failed: [])
        let round = late.groups.first { $0.kind == .overdue }!
        func lateBatch(_ stale: Bool) -> DoseBatch {
            DoseBatch(snapshot: past, now: now, calendar: .current, pending: ["25"], failed: [],
                      snoozed: ["22": now.addingTimeInterval(600)], stale: stale, reviewing: round)
        }
        precondition(lateBatch(false).suggested == ["20","21"])
        precondition(lateBatch(true).suggested.isEmpty)
        precondition(mixedBatch.caution(eight, at: now) == "43 min earlier than scheduled")
        let after = UpcomingAgenda(snapshot: mixed, now: now.addingTimeInterval(2700),
                                   calendar: .current, pending: [], failed: [])
        precondition(after.groups[1].medications == grouped.groups[1].medications)
        let second = DoseBatch(snapshot: mixed, now: now.addingTimeInterval(2700), calendar: .current,
                               pending: [], failed: [], snoozed: [:], stale: false)
        precondition(second.suggested == mixedBatch.suggested)
        precondition(Set(after.groups.map(\.id)).count == after.groups.count)
        print("Passed 6h / 8h, 43-minute, inclusive hour, no chaining, pending and overdue grouping checks")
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
