import Foundation

/// The schedule is a server fact. Only presentation (order, groups, elapsed time)
/// changes locally. A snooze moves the alert, never the scheduled dose.
struct UpcomingAgenda {
    enum Kind: Hashable {
        case failed, pending, overdue, next, later, inconsistent, unknown, asNeeded
    }

    struct Group: Identifiable {
        let id: Kind
        let medications: [Medication]
    }

    let groups: [Group]
    let mostRecent: [String: Date]
    let appointments: [Appointment]

    init(snapshot: UpcomingSnapshot, now: Date, calendar: Calendar,
         pending: Set<String>, failed: Set<String>) {
        var last: [String: Date] = [:]
        for dose in snapshot.doses {
            last[dose.medicationID] = max(last[dose.medicationID] ?? .distantPast, dose.givenAt)
        }
        for med in snapshot.medications {
            if let date = med.lastDose {
                last[med.id] = max(last[med.id] ?? .distantPast, date)
            }
        }
        mostRecent = last
        let ordered = snapshot.medications.sorted { a, b in
            if a.nextDue != b.nextDue {
                return (a.nextDue ?? .distantFuture) < (b.nextDue ?? .distantFuture)
            }
            return a.name == b.name ? a.id < b.id : a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        var buckets: [Kind: [Medication]] = [:]
        let minuteStart = calendar.dateInterval(of: .minute, for: now)?.start ?? now
        var firstUpcoming: Date?
        for med in ordered {
            let kind: Kind
            if failed.contains(med.id) {
                kind = .failed
            } else if pending.contains(med.id) {
                kind = .pending
            } else if med.asNeeded {
                kind = .asNeeded
            } else if let due = med.nextDue {
                if let logged = last[med.id], logged >= due {
                    kind = .inconsistent
                } else if due < minuteStart {
                    kind = .overdue
                } else if let first = firstUpcoming {
                    kind = calendar.isDate(first, equalTo: due, toGranularity: .minute) ? .next : .later
                } else {
                    firstUpcoming = due
                    kind = .next
                }
            } else {
                kind = .unknown
            }
            buckets[kind, default: []].append(med)
        }
        let order: [Kind] = [.failed, .inconsistent, .overdue, .next, .later, .pending, .unknown, .asNeeded]
        groups = order.compactMap { kind in
            guard let meds = buckets[kind], !meds.isEmpty else { return nil }
            return Group(id: kind, medications: meds)
        }
        appointments = snapshot.appointments.filter { $0.date >= minuteStart }.sorted { $0.date < $1.date }
    }
}

/// The window matches Doses. It suggests entries for recordkeeping only.
/// A draft freezes its starting set so an SMS, timer or refresh never checks a new row.
struct DoseBatch: Identifiable {
    let id = UUID()
    let snapshot: UpcomingSnapshot
    let available: [Medication]
    let suggested: Set<String>

    init(snapshot: UpcomingSnapshot, now: Date, calendar: Calendar, pending: Set<String>,
         failed: Set<String>, snoozed: [String: Date], stale: Bool) {
        self.snapshot = snapshot
        let agenda = UpcomingAgenda(snapshot: snapshot, now: now, calendar: calendar,
                                    pending: pending, failed: failed)
        available = agenda.groups.filter {
            [.overdue, .next, .later, .asNeeded].contains($0.id)
        }.flatMap(\.medications)
        suggested = Set(available.compactMap { med -> String? in
            guard !stale, !med.asNeeded, let due = med.nextDue,
                  abs(due.timeIntervalSince(now)) <= 3600,
                  (snoozed[med.id] ?? .distantPast) <= now,
                  now.timeIntervalSince(agenda.mostRecent[med.id] ?? .distantPast) >= 3600
            else { return nil }
            return med.id
        })
    }

    func changes(in current: UpcomingSnapshot?, selected: Set<String>, pending: Set<String>) -> Bool {
        guard let current, current.pet.id == snapshot.pet.id, selected.isDisjoint(with: pending),
              selected.isSubset(of: Set(available.map(\.id))) else { return true }
        for med in available where selected.contains(med.id) {
            guard current.medications.contains(med) else { return true }
            let previous = snapshot.doses.filter { $0.medicationID == med.id }
            let latest = current.doses.filter { $0.medicationID == med.id }
            if Set(previous) != Set(latest) { return true }
        }
        return false
    }

    func caution(_ med: Medication, at date: Date) -> String? {
        let history = snapshot.doses.filter { $0.medicationID == med.id }.map(\.givenAt)
            + [med.lastDose].compactMap { $0 }
        if history.contains(where: { abs($0.timeIntervalSince(date)) < 3600 }) {
            return "Another entry is within an hour. Check for a duplicate."
        }
        if let latest = history.max(), date < latest { return "A newer dose is already on record." }
        if let due = med.nextDue, date < due { return "Earlier than scheduled" }
        return nil
    }
}
