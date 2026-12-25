import Foundation

struct ReminderNotice: Codable, Equatable {
    let title: String
    let body: String
    let followUp: Bool

    static func dose(pet: Pet, medication: Medication) -> Self {
        let name = pet.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let drug = medication.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = [name, drug].filter { !$0.isEmpty }.joined(separator: " · ")
        // Only a saved usual dose describes the plan. Label strength and past logs don't.
        let body: String
        if medication.hasDefault, let usual = medication.usual, usual.valid, usual.amount != nil {
            body = "Usual dose · " + usual.summary
        } else {
            body = "Tap to review this dose."
        }
        return Self(title: title.isEmpty ? "Dose reminder" : title, body: body, followUp: false)
    }
}

/// One server time per medication. Only a direct user action can move an alert.
/// Request IDs are random and change when the underlying event changes.
struct ReminderPlan: Codable, Equatable {
    struct Entry: Codable, Equatable {
        let due: Date
        let last: Date?
        let snooze: Date?
        let requestID: String
        // Older plans acquire their display text on the next verified schedule refresh.
        var notice: ReminderNotice?

        init(due: Date, last: Date?, snooze: Date? = nil, notice: ReminderNotice? = nil) {
            self.due = due
            self.last = last
            self.snooze = snooze
            self.notice = notice
            requestID = ReminderPlan.prefix + UUID().uuidString
        }

        var fire: Date { snooze ?? due }
    }

    static let prefix = "com.kareysharey.app.nextDose."
    private(set) var petID = ""
    private(set) var slug = ""
    var automatic = false
    private(set) var entries: [String: Entry] = [:]

    var ids: Set<String> { Set(entries.values.map(\.requestID)) }

    func id(for request: String) -> String? {
        entries.first { $0.value.requestID == request }?.key
    }

    func schedule(now: Date) -> [Entry] {
        entries.values.filter { ($0.snooze != nil || automatic) && $0.fire > now }
            .sorted { $0.fire < $1.fire }
    }

    mutating func update(from snapshot: UpcomingSnapshot, excluding: Set<String>) {
        if snapshot.pet.id != petID || snapshot.pet.slug != slug {
            self = ReminderPlan()
            petID = snapshot.pet.id
            slug = snapshot.pet.slug
        }
        var latest: [String: Date] = [:]
        for dose in snapshot.doses {
            latest[dose.medicationID] = max(latest[dose.medicationID] ?? .distantPast, dose.givenAt)
        }
        var updated: [String: Entry] = [:]
        for med in snapshot.medications {
            guard !excluded(med, excluding: excluding), let due = med.nextDue else { continue }
            let last = [med.lastDose, latest[med.id]].compactMap { $0 }.max()
            if let last, last >= due { continue }
            let notice = ReminderNotice.dose(pet: snapshot.pet, medication: med)
            if var old = entries[med.id], old.due == due, old.last == last {
                old.notice = notice
                updated[med.id] = old
            } else {
                updated[med.id] = Entry(due: due, last: last, notice: notice)
            }
        }
        entries = updated
    }

    private func excluded(_ med: Medication, excluding: Set<String>) -> Bool {
        med.isPaused || med.asNeeded || med.id.isEmpty || excluding.contains(med.id)
    }

    mutating func remove(id: String) { entries[id] = nil }

    mutating func disable() {
        automatic = false
        entries = entries.mapValues { Entry(due: $0.due, last: $0.last, notice: $0.notice) }
    }

    func snoozeCandidate(_ id: String, now: Date) -> Entry? {
        guard let old = entries[id], old.due <= now else { return nil }
        return Entry(due: old.due, last: old.last, snooze: now.addingTimeInterval(25 * 60), notice: old.notice)
    }

    mutating func replace(_ id: String, with entry: Entry) {
        entries[id] = entry
    }
}
