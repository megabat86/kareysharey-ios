import Foundation

/// One saved action keeps one request key through app restarts and retries.
struct DoseJournal: Codable {
    struct Entry: Codable, Identifiable {
        let id: String
        let med: Medication
        let givenAt: Date
        var details: DoseDetails? = nil
        var held = false
        var received = false
    }

    let petID: String
    var cached: UpcomingSnapshot?
    var entries: [Entry] = []

    var pending: [String: Date] {
        entries.reduce(into: [:]) { $0[$1.med.id] = $1.givenAt }
    }

    var failed: Set<String> {
        Set(entries.filter(\.held).map { $0.med.id })
    }

    /// Keep an unresolved entry accessible even if the medicine has been retired online.
    var display: UpcomingSnapshot? {
        guard let cached else { return nil }
        let existing = Set(cached.medications.map(\.id))
        let missing = entries.filter { !existing.contains($0.med.id) }.map(\.med)
        guard !missing.isEmpty else { return cached }
        return UpcomingSnapshot(pet: cached.pet, medications: cached.medications + missing,
                                doses: cached.doses, appointments: cached.appointments, fetchedAt: cached.fetchedAt, units: cached.units)
    }

    mutating func add(_ med: Medication, at time: Date, now: Date, details: DoseDetails? = nil) -> String? {
        guard let cached, cached.pet.id == petID, cached.medications.contains(med) else {
            return "The schedule changed. Check Upcoming and try again."
        }
        guard time <= now, now.timeIntervalSince(time) < 30 * 86400 else {
            return "Choose a time in the past 30 days."
        }
        guard pending[med.id] == nil else { return "Check the saved entry for this medication first." }
        let minute = floor(time.timeIntervalSince1970 / 60)
        func sameMinute(_ date: Date) -> Bool { floor(date.timeIntervalSince1970 / 60) == minute }
        guard med.lastDose.map(sameMinute) != true,
              !cached.doses.contains(where: { $0.medicationID == med.id && sameMinute($0.givenAt) }) else {
            return "A dose is already logged for this minute. Check History."
        }
        guard details?.valid != false else { return "Check the amount, unit and how it was given." }
        if details != nil && med.revision == nil { return "Refresh the medication before saving." }
        entries.append(Entry(id: UUID().uuidString, med: med, givenAt: time, details: details))
        return nil
    }

    /// Stage the whole group in a value copy. A bad row leaves the live journal untouched.
    mutating func addGroup(_ meds: [Medication], at time: Date, now: Date, details: [String: DoseDetails] = [:]) -> String? {
        guard !meds.isEmpty else { return "Select at least one medication." }
        guard details.isEmpty || Set(details.keys) == Set(meds.map(\.id)) else {
            return "Check the details for every selected medication."
        }
        var staged = self
        for med in meds {
            if let issue = staged.add(med, at: time, now: now, details: details[med.id]) {
                return "\(med.name) · \(issue)"
            }
        }
        self = staged
        return nil
    }

    mutating func reconcile(_ fresh: UpcomingSnapshot) throws {
        guard fresh.pet.id == petID else { throw KareyAPIError.invalidResponse }
        cached = fresh
        entries = entries.compactMap { item in
            var entry = item
            let matches = fresh.doses.filter { $0.medicationID == item.med.id }
            if matches.contains(where: { hit in
                abs(hit.givenAt.timeIntervalSince(item.givenAt)) < 0.01 &&
                    (item.details == nil || (hit.clientKey == item.id && hit.details == item.details))
            }) {
                return nil
            }
            // A web edit, a later dose, or a lost acknowledgement is never a reason
            // to start a second write with a new key. Hold ambiguous entries for review.
            if item.received || !fresh.medications.contains(item.med)
                || fresh.fetchedAt.timeIntervalSince(item.givenAt) >= 30 * 86400
                || matches.contains(where: { abs($0.givenAt.timeIntervalSince(item.givenAt)) < 60 }) {
                entry.held = true
            }
            return entry
        }
    }

    mutating func hold(_ key: String, received: Bool = false) {
        guard let index = entries.firstIndex(where: { $0.id == key }) else { return }
        entries[index].received = received
        entries[index].held = !received
    }
}
