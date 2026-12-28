import Foundation

struct Pet: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let name: String
    let slug: String
}

/// A record of what was given, independent of the label strength and the usual dose.
struct DoseDetails: Codable, Hashable, Sendable {
    let amount: Double?
    let unit: String?
    let route: String?

    var valid: Bool {
        func label(_ text: String?, limit: Int) -> Bool {
            guard let text else { return true }
            return !text.isEmpty && text.utf16.count <= limit &&
                text.trimmingCharacters(in: .whitespacesAndNewlines) == text &&
                text.rangeOfCharacter(from: .controlCharacters) == nil
        }
        return (amount == nil) == (unit == nil) &&
            (amount.map { $0.isFinite && $0 > 0 && $0 <= 1_000_000 } ?? true) &&
            label(unit, limit: 16) && label(route, limit: 80)
    }

    var summary: String {
        var parts: [String] = []
        if let amount, let unit {
            parts.append(amount.formatted(.number.precision(.significantDigits(1...15))) + " " + unit)
        }
        if let route { parts.append(route) }
        return parts.joined(separator: " · ")
    }

    var fields: [String: String] {
        ["amount": amount.map { String($0) } ?? "", "unit": unit ?? "", "route": route ?? ""]
    }
}

struct Medication: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let name: String
    let strength: String
    let presentation: String
    let perDose: Double?
    let intervalHours: Double?
    let asNeeded: Bool
    /// The most recent recorded administration. Never use a schedule's estimated "last".
    let lastDose: Date?
    /// A server-provided schedule only. Missing dates must not be synthesized by the app.
    let nextDue: Date?
    // Optional fields keep previously saved offline entries readable.
    var paused: Bool? = nil
    var isPaused: Bool { paused == true }
    var usual: DoseDetails? = nil
    var revision: String? = nil
    var scheduleSource: String? = nil
    var defaultSaved: Bool? = nil
    var hasDefault: Bool { defaultSaved == true }
}

struct Dose: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let medicationID: String
    let name: String
    let givenAt: Date
    let loggedAt: Date
    var details: DoseDetails? = nil
    var clientKey: String? = nil
    var source: String? = nil
    // Optional so journals saved before this field was added remain readable.
    var officeOrInjection: Bool? = nil

    static func isInjection(_ label: String?) -> Bool {
        guard let label else { return false }
        let words = label.lowercased().split { !$0.isLetter }
        return words.contains { word in
            word.hasPrefix("inject") || word.hasPrefix("subcut") ||
            word.hasPrefix("intramuscul") || word.hasPrefix("intraven") ||
            ["inj", "iv", "im", "sq", "sc", "subq"].contains(word)
        }
    }

    var isHomeRecord: Bool {
        guard officeOrInjection != true, !Self.isInjection(details?.route) else { return false }
        let origin = (source ?? "").lowercased().filter(\.isLetter)
        return !["clinic", "inclinic", "office", "inoffice", "hospital", "vet"].contains(origin)
    }
}

struct Appointment: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let title: String
    let date: Date
    let location: String?
}

struct UpcomingSnapshot: Codable, Hashable, Sendable {
    let pet: Pet
    let medications: [Medication]
    let doses: [Dose]
    /// The current owner API has no structured appointments feed.
    let appointments: [Appointment]
    let fetchedAt: Date
    var units: [String]? = nil

    /// History can establish that a drug was given, never that another dose is due.
    /// Keep these rows outside medications, which drives logging and notifications.
    var recentPrescriptions: [Dose] {
        let visible = Set(medications.map(\.id))
        let cutoff = fetchedAt.addingTimeInterval(-90 * 86400)
        var latest: [String: Dose] = [:]
        for dose in doses where dose.givenAt >= cutoff && dose.givenAt <= fetchedAt {
            guard !visible.contains(dose.medicationID), dose.isHomeRecord,
                  !dose.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            if let previous = latest[dose.medicationID],
               (previous.givenAt, previous.loggedAt, previous.id) >= (dose.givenAt, dose.loggedAt, dose.id) {
                continue
            }
            latest[dose.medicationID] = dose
        }
        return latest.values.sorted {
            if $0.givenAt != $1.givenAt { return $0.givenAt > $1.givenAt }
            return ($0.name, $0.medicationID) < ($1.name, $1.medicationID)
        }
    }
}

struct DoseReceipt: Codable, Hashable, Sendable {
    let recordID: String
    let givenAt: Date
    let duplicate: Bool
    let nextDue: Date?
}

enum KareyAPIError: Error, LocalizedError, Equatable, Sendable {
    case unauthorized
    case unlinked
    case temporarilyUnavailable
    case invalidResponse
    case unconfirmed
    case rejected(Int)

    var errorDescription: String? {
        switch self {
        case .unauthorized:
            return "Sign in again to refresh your records."
        case .unlinked:
            return "Sign in to KareySharey on the web and link your Apple account under Sign-in & security."
        case .temporarilyUnavailable:
            return "KareySharey is temporarily unavailable. Check your connection and try again."
        case .invalidResponse:
            return "We couldn't verify the information from KareySharey. Refresh before logging a dose."
        case .unconfirmed:
            return "We couldn't confirm this entry. Check the dose history before logging it again."
        case .rejected(let status):
            return "KareySharey declined the request (\(status)). Refresh and check your records."
        }
    }
}
