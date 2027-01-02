import Foundation

/// The schedule is a server fact. Only presentation (order, groups, elapsed time)
/// changes locally. A snooze moves the alert, never the scheduled dose.
struct UpcomingAgenda {
    enum Kind: Hashable {
        case failed, pending, overdue, next, later, inconsistent, unknown, asNeeded, paused
    }

    struct Group: Identifiable {
        var id: String { "\(kind)-\(medications.first?.id ?? "")" }
        let kind: Kind
        let medications: [Medication]
    }

    static let window: TimeInterval = 60 * 60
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
        // Each group ends one hour after its FIRST due time. Avoid rolling
        // 10:00 → 10:43 → 11:26 into a single, ever-widening group.
        var clusters: [[Medication]] = []
        for med in ordered {
            let kind: Kind
            if failed.contains(med.id) {
                kind = .failed
            } else if pending.contains(med.id) {
                kind = .pending
            } else if med.isPaused {
                kind = .paused
            } else if med.asNeeded {
                kind = .asNeeded
            } else if let due = med.nextDue {
                if let logged = last[med.id], logged >= due {
                    kind = .inconsistent
                } else if due < now.addingTimeInterval(-Self.window) {
                    kind = .overdue
                } else {
                    if let first = clusters.last?.first?.nextDue,
                       due.timeIntervalSince(first) <= Self.window {
                        clusters[clusters.count - 1].append(med)
                    } else {
                        clusters.append([med])
                    }
                    continue
                }
            } else {
                kind = .unknown
            }
            buckets[kind, default: []].append(med)
        }
        func sections(_ order: [Kind]) -> [Group] {
            order.compactMap { kind in
                guard let meds = buckets[kind], !meds.isEmpty else { return nil }
                return Group(kind: kind, medications: meds)
            }
        }
        let timed = clusters.enumerated().map { index, meds in
            Group(kind: index == 0 ? .next : .later, medications: meds)
        }
        groups = sections([.failed, .inconsistent, .overdue]) + timed + sections([.pending, .unknown, .asNeeded, .paused])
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
         failed: Set<String>, snoozed: [String: Date], stale: Bool,
         reviewing group: UpcomingAgenda.Group? = nil) {
        self.snapshot = snapshot
        let agenda = UpcomingAgenda(snapshot: snapshot, now: now, calendar: calendar,
                                    pending: pending, failed: failed)
        available = agenda.groups.filter {
            [.overdue, .next, .later, .asNeeded, .paused].contains($0.kind)
        }.flatMap(\.medications)
        // Review only the section the owner tapped. A late section must never
        // silently include the next, unrelated round of medication.
        let next = group?.medications ?? agenda.groups.first { $0.kind == .next }?.medications ?? []
        let eligibleIDs = Set(available.map(\.id))
        let overdue = group?.kind == .overdue
        suggested = Set(next.compactMap { med -> String? in
            guard !stale, eligibleIDs.contains(med.id), !med.isPaused, !med.asNeeded, let due = med.nextDue,
                  overdue ? due <= now : abs(due.timeIntervalSince(now)) <= UpcomingAgenda.window,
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
        if let due = med.nextDue, date < due {
            let minutes = Int(floor(due.timeIntervalSince1970 / 60) - floor(date.timeIntervalSince1970 / 60))
            if minutes > 0 && minutes < 60 { return "\(minutes) min earlier than scheduled" }
            if minutes > 0 { return "Earlier than scheduled" }
        }
        return nil
    }
}

/// Home records exactly the visible round. Keep older missed entries in Upcoming,
/// where their times and amounts can be reviewed separately.
struct HomeMedicationRound: Equatable {
    static let window: TimeInterval = 2 * 60 * 60
    let pet: Pet
    let medications: [Medication]
    let details: [String: DoseDetails]
    let review: [Medication]
    let overdueCount: Int
    private let history: Set<Dose>

    var canLog: Bool { !medications.isEmpty && details.count == medications.count }

    init(snapshot: UpcomingSnapshot, now: Date, pending: Set<String>, failed: Set<String>,
         snoozed: [String: Date], stale: Bool) {
        pet = snapshot.pet
        let agenda = UpcomingAgenda(snapshot: snapshot, now: now, calendar: .current,
                                    pending: pending, failed: failed)
        let scheduled = agenda.groups.filter { [.overdue, .next, .later].contains($0.kind) }
            .flatMap(\.medications).filter { (snoozed[$0.id] ?? .distantPast) <= now }
        let start = now.addingTimeInterval(-Self.window)
        let end = now.addingTimeInterval(Self.window)
        overdueCount = scheduled.filter { ($0.nextDue ?? .distantFuture) < start }.count
        let upcoming = scheduled.filter { ($0.nextDue ?? .distantPast) >= start }
        let inWindow = upcoming.prefix { ($0.nextDue ?? .distantFuture) <= end }

        // A saved dose is distinct from the label strength or a previous administration.
        // Two active prescriptions with the same name need individual review.
        func key(_ med: Medication) -> String { med.name.lowercased().filter { $0.isLetter || $0.isNumber } }
        let names = Dictionary(grouping: snapshot.medications.filter { !$0.isPaused }, by: key)
        let ids = Dictionary(grouping: snapshot.medications, by: \.id)
        var ready: [Medication] = []
        var amounts: [String: DoseDetails] = [:]
        var needsReview: [Medication] = []
        for med in inWindow {
            let last = agenda.mostRecent[med.id] ?? .distantPast
            guard !med.id.isEmpty, ids[med.id]?.count == 1, !key(med).isEmpty, names[key(med)]?.count == 1,
                  med.revision?.isEmpty == false, (med.intervalHours ?? 0) > 0 || med.scheduleSource == "doses",
                  let due = med.nextDue, due.timeIntervalSince(last) > Self.window,
                  now.timeIntervalSince(last) >= 3600, med.hasDefault,
                  let usual = med.usual, usual.valid, usual.amount != nil,
                  !Dose.isInjection(med.presentation), !Dose.isInjection(usual.route)
            else {
                needsReview.append(med)
                continue
            }
            ready.append(med)
            amounts[med.id] = usual
        }
        if inWindow.isEmpty, let next = upcoming.first?.nextDue {
            // Before the window opens, preview the next scheduled group only.
            ready = Array(upcoming.prefix { ($0.nextDue ?? .distantFuture).timeIntervalSince(next) <= UpcomingAgenda.window })
        }
        medications = ready
        details = stale ? [:] : amounts
        review = needsReview
        history = Set(snapshot.doses.filter { amounts[$0.medicationID] != nil })
    }
}
