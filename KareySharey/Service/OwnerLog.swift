import Foundation

/// Accept only timestamps with a zone. Device-local day strings aren't administration times.
enum OwnerDate {
    static func parse(_ value: String?) -> Date? {
        guard let value, value.contains("T") else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = f.date(from: value) { return date }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: value)
    }

    static func string(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: date)
    }
}

struct OwnerBootstrap: Decodable {
    let pet: OwnerPet
}

struct OwnerPet: Decodable {
    let id: String
    let name: String
    let slug: String?
    let care: Care

    struct Care: Decodable {
        let medTracker: [OwnerMed]?
    }
}

private struct WireString: Decodable {
    let value: String
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let text = try? c.decode(String.self) { value = text }
        else if let i = try? c.decode(Int64.self) { value = String(i) }
        else { value = String(try c.decode(Double.self)) }
    }
}

struct OwnerMed: Decodable {
    private let id: WireString
    private let name: String
    private let strength: WireString?
    private let presentation: String?
    private let perDose: WireString?
    private let intervalHours: WireString?
    private let asNeeded: Bool?
    private let manualEnd: Bool?
    private let done: Bool?
    private let inClinic: Bool?
    private let scheduleUnconfirmed: Bool?
    private let lastDose: String?
    private let nextDue: String?
    private let paused: Bool?
    private let usual: DoseDetails?
    private let revision: String?
    private let scheduleSource: String?
    private let hasDefault: Bool?

    private func positive(_ field: WireString?) -> Double? {
        guard let field, let n = Double(field.value), n.isFinite && n > 0 else { return nil }
        return n
    }

    var officeOrInjectionID: String? {
        inClinic == true || Dose.isInjection(presentation) || Dose.isInjection(usual?.route) ? id.value : nil
    }

    func medication(latest: [String: Date], scheduleProvided: Bool) throws -> Medication? {
        guard inClinic != true, manualEnd != true, done != true else { return nil }
        guard !id.value.isEmpty, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw KareyAPIError.invalidResponse
        }
        let recorded = OwnerDate.parse(lastDose)
        if let lastDose, !lastDose.isEmpty && recorded == nil { throw KareyAPIError.invalidResponse }
        let last = [recorded, latest[id.value]].compactMap { $0 }.max()
        let hours = scheduleUnconfirmed == true ? nil : positive(intervalHours)
        // An entry newer than the schedule indicates an overlapping refresh. Never show stale timing.
        let eligible = scheduleProvided && paused != true && last == recorded && (hours != nil || scheduleSource == "doses") && asNeeded != true
        let next = eligible ? OwnerDate.parse(nextDue) : nil
        let verifiedNext = next.flatMap { candidate in
            last.map { candidate > $0 } == false ? nil : candidate
        }
        return Medication(id: id.value, name: name, strength: strength?.value ?? "",
                          presentation: presentation ?? "", perDose: positive(perDose),
                          intervalHours: hours, asNeeded: asNeeded == true,
                          lastDose: last, nextDue: verifiedNext, paused: paused,
                          usual: usual?.valid == true ? usual : nil,
                          revision: revision, scheduleSource: scheduleSource, defaultSaved: hasDefault)
    }
}

struct OwnerLog: Decodable {
    let now: String
    let schedule: OwnerPet?
    let units: [String]?
    private let doses: [WireDose]

    private struct WireDose: Decodable {
        let id: String
        let med_id: WireString
        let name: String
        let given_at: String
        let logged_at: String
        let record_id: String?
        let details: DoseDetails?
        let clientKey: String?
        let source: String?

        func mapped() throws -> Dose {
            guard !id.isEmpty, !med_id.value.isEmpty, let at = OwnerDate.parse(given_at),
                  let logged = OwnerDate.parse(logged_at) else { throw KareyAPIError.invalidResponse }
            // The Worker's idempotency reservation precedes the record commit.
            guard let record_id, !record_id.isEmpty else { throw KareyAPIError.unconfirmed }
            return Dose(id: id, medicationID: med_id.value, name: name, givenAt: at, loggedAt: logged,
                        details: details, clientKey: clientKey, source: source)
        }
    }

    func snapshot(_ owner: OwnerPet, token: String, scheduleProvided: Bool) throws -> UpcomingSnapshot {
        guard let fetched = OwnerDate.parse(now), !owner.id.isEmpty, !owner.name.isEmpty,
              token.hasPrefix(owner.id + ".") else { throw KareyAPIError.invalidResponse }
        let pet = Pet(id: owner.id, name: owner.name, slug: owner.slug ?? owner.id)
        let tracker = owner.care.medTracker ?? []
        // Keep these exclusions even when the course is closed and has no schedule row.
        let excluded = Set(tracker.compactMap(\.officeOrInjectionID))
        let history = try doses.map { row -> Dose in
            var dose = try row.mapped()
            if excluded.contains(dose.medicationID) { dose.officeOrInjection = true }
            return dose
        }.sorted { $0.givenAt > $1.givenAt }
        var latest: [String: Date] = [:]
        for dose in history where latest[dose.medicationID] == nil {
            latest[dose.medicationID] = dose.givenAt
        }
        let meds = try tracker.compactMap {
            try $0.medication(latest: latest, scheduleProvided: scheduleProvided)
        }
        guard Set(meds.map(\.id)).count == meds.count, Set(history.map(\.id)).count == history.count else {
            throw KareyAPIError.invalidResponse
        }
        return UpcomingSnapshot(pet: pet, medications: meds, doses: history,
                                appointments: [], fetchedAt: fetched, units: units)
    }
}
