import Foundation

/// A sibling uses the signed-in owner's credentials. Never request or resend them as signup fields.
struct FamilyPetDraft {
    var name = ""
    var species = "Dog"
    var breed = ""
    var sex = ""
    var birthday: Date?
    var agreed = false
    private var address: String?
    private var inbox: String?

    private var base: String {
        String(name.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.prefix(34))
    }

    // Match the website's editable suggestions. Preserve the birthday as a local calendar day.
    private func stamp(_ format: String) -> String {
        guard let birthday else { return "" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = format
        return formatter.string(from: birthday)
    }

    var slug: String {
        get { address ?? (base.isEmpty ? "" : base + stamp("MMddyy")) }
        set { address = newValue.lowercased() }
    }
    var alias: String {
        get { inbox ?? (base.isEmpty ? "" : base + stamp("MMyy")) }
        set { inbox = newValue.lowercased() }
    }

    func fields() throws -> [String: String] {
        func invalid(_ message: String) -> APIError {
            APIError(message: message, code: "validation", lockedUntil: nil, status: 400)
        }
        let petName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let breed = breed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...60).contains(petName.utf16.count), breed.utf16.count <= 80 else {
            throw invalid("Enter a pet name up to 60 characters and a breed up to 80 characters.")
        }
        guard let birthday, birthday <= Date() else {
            throw invalid("Choose a birthday on or before today.")
        }
        for value in [slug, alias] {
            guard (3...40).contains(value.count),
                  value.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else {
                throw invalid("Use 3–40 letters (a–z), numbers or hyphens for each address.")
            }
        }
        guard agreed else { throw invalid("Confirm the account and email details.") }
        return ["name": petName, "species": species, "breed": breed, "sex": sex,
                "dob": stamp("yyyy-MM-dd"), "slug": slug, "emailAlias": alias]
    }
}

extension API {
    static func addPet(_ pet: FamilyPetDraft, token: String, transport: any KareyTransport) async throws {
        struct Reply: Decodable { let slug: String }
        let reply: Reply = try await send("POST", "/api/owner/family", body: pet.fields(),
                                          token: token, transport: transport)
        guard reply.slug == pet.slug else {
            throw APIError(message: "Unexpected pet address.", code: "decode", lockedUntil: nil, status: 200)
        }
    }
}

@MainActor
extension Session {
    /// A successful POST is not a sign-in. Only a refreshed family can supply a new switch target.
    /// If the connection failed after sending, check membership before considering another POST.
    func addPet(_ draft: FamilyPetDraft, screen: UUID, verifyOnly: Bool,
                transport: any KareyTransport = API.familyTransport) async throws -> Bool {
        guard let token, !token.isEmpty, screenID == screen, !locked else { throw CancellationError() }
        func current() -> Bool { self.token == token && screenID == screen && !locked }
        if !verifyOnly {
            if pets.contains(where: { $0.slug == draft.slug || $0.slug == draft.alias }) {
                throw APIError(message: "A pet in this account already uses that address.",
                               code: "duplicate", lockedUntil: nil, status: 409)
            }
            do {
                try await API.addPet(draft, token: token, transport: transport)
            } catch let failure as APIError {
                guard current() else { throw CancellationError() }
                if failure.code == "signed_out" { forget(); throw CancellationError() }
                if (400...499).contains(failure.status) && failure.status != 408 { throw failure }
                // Lost or malformed acknowledgement. Verify through GET just as for success.
            }
        }
        guard current() else { throw CancellationError() }
        await refreshPets()
        guard current() else { throw CancellationError() }
        return pets.contains { $0.slug == draft.slug }
    }
}
