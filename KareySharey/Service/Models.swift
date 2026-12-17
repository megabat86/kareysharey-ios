import Foundation

struct Pet: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let name: String
    let slug: String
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
}

struct Dose: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let medicationID: String
    let name: String
    let givenAt: Date
    let loggedAt: Date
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
