import Foundation

// Compile Session without a device, credentials, network or persistent user defaults.
struct LAContext {
    enum Policy { case deviceOwnerAuthentication }
    func canEvaluatePolicy(_ policy: Policy, error: inout NSError?) -> Bool { false }
    func evaluatePolicy(_ policy: Policy, localizedReason: String) async throws -> Bool { false }
}

struct UserDefaults {
    static let standard = UserDefaults()
    func string(forKey: String) -> String? { nil }
    func set(_ value: String?, forKey: String) {}
    func removeObject(forKey: String) {}
}

// Exercise the real dose journal, with just its storage boundary in memory.
@MainActor
struct JournalFile {
    static var saved = [String: DoseJournal]()
    static var ended = [String]()
    static var failWrite = false
    let petID: String
    init(petID: String) throws { self.petID = petID }
    func load() throws -> DoseJournal { Self.saved[petID] ?? DoseJournal(petID: petID) }
    func save(_ journal: DoseJournal) throws {
        precondition(journal.petID == petID)
        if Self.failWrite { throw KareyAPIError.invalidResponse }
        Self.saved[petID] = journal
    }
    static func endSession(_ token: String?) {
        if let token { ended.append(token) }
    }
}

@MainActor
enum API {
    static let first = PetRef(name: "Twin", slug: "red", petID: "one")
    static let second = PetRef(name: "Twin", slug: "blue", petID: "two")
    static var members = [first, second]
    static var expired = false
    static var wrongSwitch = false

    static func family(token: String) async throws -> PetsReply {
        if expired { throw APIError(message: "Expired", code: "signed_out", lockedUntil: nil, status: 401) }
        return PetsReply(pets: members)
    }
    static func switchPet(slug: String, token: String) async throws -> SignInReply {
        guard let pet = members.first(where: { $0.slug == slug }) else { throw CancellationError() }
        let id = wrongSwitch ? "wrong" : pet.petID!
        return SignInReply(token: id + "." + UUID().uuidString, slug: slug)
    }
    static func signOut(token: String) async throws -> OkReply { OkReply(ok: true) }
}

@MainActor
struct KareyAPI {
    static let meds = ["shared", "other"].map { id in
        Medication(id: id, name: id, strength: "", presentation: "", perDose: nil,
                   intervalHours: 8, asNeeded: false, lastDose: nil,
                   nextDue: Date().addingTimeInterval(-60), revision: "fixture")
    }
    static var replyAs: PetRef?
    static var duringEdit: (() async throws -> Void)?

    func snapshot(token: String) async throws -> UpcomingSnapshot {
        let ref = Self.replyAs ?? API.members.first { token.hasPrefix($0.petID! + ".") }!
        return UpcomingSnapshot(pet: Pet(id: ref.petID!, name: ref.name, slug: ref.slug),
                                medications: Self.meds, doses: [], appointments: [], fetchedAt: Date())
    }
    func edit(token: String, medication: Medication, hours: Double?, usual: DoseDetails) async throws {
        try await Self.duringEdit?()
    }
    func addMedication(token: String, name: String, strength: String, presentation: String,
                       hours: Double?, firstDue: Date?, usual: DoseDetails, key: String, start: Date? = nil) async throws -> String {
        fatalError("Unexpected medication creation")
    }
    func logDose(token: String, medicationID: String, givenAt: Date, key: String,
                 details: DoseDetails?, revision: String?) async throws -> DoseReceipt {
        fatalError("An undone or inactive dose reached the network boundary")
    }
}
