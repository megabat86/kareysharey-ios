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
