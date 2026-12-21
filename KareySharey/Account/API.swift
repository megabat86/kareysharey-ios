import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A pet as the sign-in routes return it.
struct PetRef: Codable, Identifiable, Hashable {
    let name: String
    let slug: String
    // Public sign-in replies can omit the stable ID returned by the owner family API.
    var petID: String? = nil
    enum CodingKeys: String, CodingKey { case name, slug, petID = "id" }
    var id: String { slug }
}

struct LookupMethods: Codable {
    let password: Bool
    let text: String?      // "ending in 94" when a phone is on file
    let apple: Bool
}

struct LookupReply: Codable {
    let pets: [PetRef]
    let methods: LookupMethods?
}

struct PetsReply: Codable { let pets: [PetRef] }
struct SignInReply: Codable { let token: String; let slug: String? }
struct CodeSentReply: Codable { let sentTo: String }
struct ForgotReply: Codable { let sentTo: String }
struct AppleStartReply: Codable { let nonce: String }
struct OkReply: Codable { let ok: Bool? }
struct AvailableReply: Codable { let available: Bool }
struct SignupReply: Codable { let slug: String; let token: String? }

struct AppleReply: Codable {
    let status: String             // "ok" or "unlinked"
    let token: String?
    let slug: String?
    let pets: [PetRef]?
    let appleTicket: String?
    let appleEmail: String?
    let privateEmail: Bool?
    let name: String?
}

/// What Account › Sign-in & security shows: every device signed in, the password and Apple, and which pets can be deleted.
struct SecurityReply: Codable {
    struct Apple: Codable {
        let linked: Bool
        let email: String?
        let hidden: Bool?
    }
    struct Pet: Codable, Identifiable {
        let name: String
        let slug: String
        let current: Bool
        let locked: Bool
        var id: String { slug }
    }
    struct Device: Codable, Identifiable {
        let id: String
        let pet: String
        let method: String?
        let device: String?
        let signedInAt: Double?    // milliseconds since 1970
        let lastUsedAt: Double?
        let current: Bool
    }
    let apple: Apple
    let pets: [Pet]
    let hasPassword: Bool
    let sessions: [Device]
}

struct DeleteReply: Codable {
    struct Next: Codable {
        let slug: String
        let token: String
    }
    let next: Next?                // the pet the account opens on after one of several is deleted
}

struct APIError: LocalizedError {
    let message: String
    let code: String?
    let lockedUntil: Double?       // milliseconds since 1970, sent when text codes are paused
    let status: Int
    var errorDescription: String? { message }
}

private struct ErrorBody: Codable {
    let error: String?
    let code: String?
    let lockedUntil: Double?
}

/// Talks to the KareySharey Worker. Every call says it's the app, so sign-ins idle out at 90 days.
enum API {
    static let base = URL(string: "https://kareysharey.com")!
    static let familyTransport = OwnerTransport()

    static func send<T: Decodable>(
        _ method: String,
        _ path: String,
        body: [String: Any]? = nil,
        token: String? = nil,
        transport: (any KareyTransport)? = nil
    ) async throws -> T {
        guard let url = URL(string: path, relativeTo: base) else {
            throw APIError(message: "Bad address", code: nil, lockedUntil: nil, status: 0)
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 20
        req.setValue("ios", forHTTPHeaderField: "X-KS-Client")
        req.setValue("KareySharey/iOS", forHTTPHeaderField: "User-Agent")
        if let token { req.setValue(token, forHTTPHeaderField: "X-Owner-Token") }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let data: Data
        let status: Int
        do {
            if let transport {
                // Read current membership without cookies, cache or credential-bearing redirects.
                req.setValue("no-store", forHTTPHeaderField: "Cache-Control")
                (data, status) = try await transport.send(req)
            } else {
                let response: URLResponse
                (data, response) = try await URLSession.shared.data(for: req)
                status = (response as? HTTPURLResponse)?.statusCode ?? 0
            }
        } catch {
            throw APIError(message: "Couldn't reach KareySharey. Check your connection and try again.", code: "offline", lockedUntil: nil, status: 0)
        }
        guard (200..<300).contains(status) else {
            let e = try? JSONDecoder().decode(ErrorBody.self, from: data)
            throw APIError(message: e?.error ?? "Something went wrong (\(status)).", code: e?.code, lockedUntil: e?.lockedUntil, status: status)
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw APIError(message: "KareySharey sent a reply the app couldn't read.", code: "decode", lockedUntil: nil, status: status)
        }
    }

    static func lookup(email: String) async throws -> LookupReply {
        try await send("POST", "/api/public/lookup", body: ["email": email])
    }

    static func login(pet: String, password: String, appleTicket: String?) async throws -> SignInReply {
        var body: [String: Any] = ["pet": pet, "password": password]
        if let appleTicket { body["appleTicket"] = appleTicket }
        return try await send("POST", "/api/public/login", body: body)
    }

    static func sendCode(pet: String) async throws -> CodeSentReply {
        try await send("POST", "/api/public/login/code", body: ["pet": pet])
    }

    static func checkCode(pet: String, code: String, appleTicket: String?) async throws -> SignInReply {
        var body: [String: Any] = ["pet": pet, "code": code]
        if let appleTicket { body["appleTicket"] = appleTicket }
        return try await send("POST", "/api/public/login/code/check", body: body)
    }

    static func forgot(pet: String) async throws -> ForgotReply {
        try await send("POST", "/api/public/forgot", body: ["pet": pet])
    }

    static func appleStart() async throws -> AppleStartReply {
        try await send("GET", "/api/public/apple/start")
    }

    static func apple(idToken: String, code: String?, firstName: String?, lastName: String?) async throws -> AppleReply {
        var body: [String: Any] = ["idToken": idToken]
        if let code { body["code"] = code }
        if firstName != nil || lastName != nil {
            body["name"] = ["firstName": firstName ?? "", "lastName": lastName ?? ""]
        }
        return try await send("POST", "/api/public/apple", body: body)
    }

    static func signup(_ body: [String: Any]) async throws -> SignupReply {
        try await send("POST", "/api/public/signup", body: body)
    }

    static func slugCheck(_ slug: String) async throws -> AvailableReply {
        try await send("GET", "/api/public/slug-check?slug=\(slug)")
    }

    static func aliasCheck(_ alias: String) async throws -> AvailableReply {
        try await send("GET", "/api/public/alias-check?alias=\(alias)")
    }

    static func family(token: String, transport: any KareyTransport = familyTransport) async throws -> PetsReply {
        try await send("GET", "/api/owner/family", token: token, transport: transport)
    }

    static func switchPet(slug: String, token: String) async throws -> SignInReply {
        try await send("POST", "/api/owner/switch", body: ["slug": slug], token: token, transport: familyTransport)
    }

    static func signOut(token: String) async throws -> OkReply {
        try await send("POST", "/api/owner/signout", body: [:], token: token)
    }

    // MARK: Sign-in & security

    static func security(token: String) async throws -> SecurityReply {
        try await send("GET", "/api/owner/sessions", token: token)
    }

    static func revokeSession(id: String, token: String) async throws -> OkReply {
        try await send("DELETE", "/api/owner/sessions/\(id)", token: token)
    }

    static func signOutOthers(token: String) async throws -> OkReply {
        try await send("POST", "/api/owner/signout-all", body: ["keepThis": true], token: token)
    }

    static func changePassword(current: String, next: String, token: String) async throws -> OkReply {
        try await send("POST", "/api/owner/password", body: ["current": current, "next": next], token: token)
    }

    static func appleLink(idToken: String, code: String?, token: String) async throws -> OkReply {
        var body: [String: Any] = ["idToken": idToken]
        if let code { body["code"] = code }
        return try await send("POST", "/api/owner/apple/link", body: body, token: token)
    }

    static func appleUnlink(token: String) async throws -> OkReply {
        try await send("DELETE", "/api/owner/apple/link", token: token)
    }

    static func delete(scope: String, token: String) async throws -> DeleteReply {
        try await send("POST", "/api/owner/delete", body: ["scope": scope, "confirm": true], token: token)
    }
}
