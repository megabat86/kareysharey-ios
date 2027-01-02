import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

protocol KareyTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, Int)
}

/// Never follow a redirect with a session token or an Apple credential. No disk cache or cookies.
final class OwnerTransport: NSObject, KareyTransport, URLSessionTaskDelegate, @unchecked Sendable {
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 45
        return URLSession(configuration: config)
    }()

    func send(_ request: URLRequest) async throws -> (Data, Int) {
        let (data, response) = try await session.data(for: request, delegate: self)
        guard let http = response as? HTTPURLResponse else { throw KareyAPIError.invalidResponse }
        return (data, http.statusCode)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct KareyAPI: Sendable {
    private let transport: any KareyTransport

    init() { transport = OwnerTransport() }
    init(transport: any KareyTransport) { self.transport = transport }

    private func request<Output: Decodable>(
        _ path: String, token: String? = nil, body: [String: String]? = nil
    ) async throws -> Output {
        guard let url = URL(string: "https://kareysharey.com/api/" + path),
              url.host == "kareysharey.com", url.scheme == "https" else {
            throw KareyAPIError.invalidResponse
        }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        req.setValue("ios", forHTTPHeaderField: "X-KS-Client")
        req.setValue("KareySharey/iOS", forHTTPHeaderField: "User-Agent")
        if let token {
            guard !token.isEmpty, token.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else {
                throw KareyAPIError.unauthorized
            }
            req.setValue(token, forHTTPHeaderField: "X-Owner-Token")
        }
        if let body {
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONEncoder().encode(body)
        }
        let data: Data
        let status: Int
        do {
            try Task.checkCancellation()
            (data, status) = try await transport.send(req)
            try Task.checkCancellation()
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as KareyAPIError {
            throw error
        } catch {
            throw KareyAPIError.temporarilyUnavailable
        }
        switch status {
        case 200..<300: break
        case 401: throw KareyAPIError.unauthorized
        case 408, 429, 500...599: throw KareyAPIError.temporarilyUnavailable
        case 400...499: throw KareyAPIError.rejected(status)
        default: throw KareyAPIError.invalidResponse
        }
        do { return try JSONDecoder().decode(Output.self, from: data) }
        catch { throw KareyAPIError.invalidResponse }
    }

    func snapshot(token: String) async throws -> UpcomingSnapshot {
        let log: OwnerLog = try await request("owner/meds/log?days=all&schedule=1", token: token)
        if let owner = log.schedule {
            return try log.snapshot(owner, token: token, scheduleProvided: true)
        }
        // Older servers supply the medication tracker separately, with no computed next time.
        // Never fall back to the public homepage, an estimated prior dose, or a sample pet.
        let bootstrap: OwnerBootstrap = try await request("owner/bootstrap", token: token)
        return try log.snapshot(bootstrap.pet, token: token, scheduleProvided: false)
    }

    private func medPath(_ medicationID: String) throws -> String {
        guard !medicationID.isEmpty, medicationID != ".", medicationID != "..",
              medicationID.rangeOfCharacter(from: .controlCharacters) == nil,
              let identifier = medicationID.addingPercentEncoding(withAllowedCharacters:
                CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))) else {
            throw KareyAPIError.rejected(400)
        }
        return "owner/meds/\(identifier)"
    }

    func addMedication(token: String, name: String, strength: String, presentation: String,
                       hours: Double?, firstDue: Date?, usual: DoseDetails, key: String, start: Date? = nil) async throws -> String {
        guard usual.valid, UUID(uuidString: key) != nil, !name.isEmpty,
              (firstDue == nil) == (hours == nil) else { throw KareyAPIError.rejected(400) }
        var body = usual.fields
        body["key"] = key
        body["name"] = name
        body["strength"] = strength
        body["presentation"] = presentation
        body["firstDue"] = firstDue.map(OwnerDate.string) ?? ""
        if let start { body["clockStart"] = OwnerDate.string(start) }
        if let hours {
            let minutes = hours * 60
            guard minutes.isFinite, minutes >= 1, minutes <= 120_000,
                  abs(minutes - minutes.rounded()) < 0.000001 else { throw KareyAPIError.rejected(400) }
            body["intervalMin"] = String(Int(minutes.rounded()))
        } else {
            body["intervalMin"] = "off"
        }
        struct Reply: Decodable { let ok: Bool; let id: String }
        let response: Reply = try await request("owner/meds/add", token: token, body: body)
        guard response.ok, !response.id.isEmpty else { throw KareyAPIError.unconfirmed }
        return response.id
    }

    func edit(token: String, medication: Medication, hours: Double?, usual: DoseDetails) async throws {
        guard let revision = medication.revision, !revision.isEmpty, usual.valid else {
            throw KareyAPIError.rejected(400)
        }
        var body = usual.fields
        if let hours {
            let minutes = hours * 60
            guard minutes.isFinite, minutes >= 1, minutes <= 120_000,
                  abs(minutes - minutes.rounded()) < 0.000001 else { throw KareyAPIError.rejected(400) }
            body["intervalMin"] = String(Int(minutes.rounded()))
        } else {
            body["intervalMin"] = "off"
        }
        body["revision"] = revision
        struct Reply: Decodable { let ok: Bool; let id: String }
        let reply: Reply = try await request(try medPath(medication.id) + "/settings", token: token, body: body)
        guard reply.ok && reply.id == medication.id else { throw KareyAPIError.unconfirmed }
    }

    /// key belongs to exactly one saved user action and must survive every retry.
    func logDose(token: String, medicationID: String, givenAt: Date, key: String,
                 details: DoseDetails? = nil, revision: String? = nil) async throws -> DoseReceipt {
        guard !medicationID.isEmpty, medicationID != ".", medicationID != "..",
              medicationID.rangeOfCharacter(from: .controlCharacters) == nil,
              let identifier = medicationID.addingPercentEncoding(withAllowedCharacters:
                CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))),
              !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              key.utf16.count <= 80, givenAt.timeIntervalSince1970.isFinite else {
            throw KareyAPIError.rejected(400)
        }
        var body = ["key": key, "at": OwnerDate.string(givenAt)]
        if let details {
            guard details.valid, let revision, !revision.isEmpty else { throw KareyAPIError.rejected(400) }
            body.merge(details.fields, uniquingKeysWith: { _, v in v })
            body["revision"] = revision
        }
        struct Reply: Decodable {
            let ok: Bool
            let duplicate: Bool?
            let recordId: String?
            let givenAt: String?
            let next: String?
            let details: DoseDetails?
        }
        let reply: Reply
        do {
            // Older servers ignore amount fields on /dose. Never submit new entries there.
            let action = details == nil ? "dose" : "administration"
            reply = try await request("owner/meds/\(identifier)/\(action)", token: token, body: body)
        } catch KareyAPIError.invalidResponse {
            throw KareyAPIError.unconfirmed
        }
        // Concurrent retries can see a placeholder idempotency entry before a record exists.
        guard reply.ok, details == nil || reply.details == details, let id = reply.recordId, !id.isEmpty,
              let stamp = OwnerDate.parse(reply.givenAt),
              abs(stamp.timeIntervalSince(givenAt)) < 0.01 else { throw KareyAPIError.unconfirmed }
        let next = OwnerDate.parse(reply.next).flatMap { $0 > stamp ? $0 : nil }
        return DoseReceipt(recordID: id, givenAt: stamp, duplicate: reply.duplicate ?? false, nextDue: next)
    }
}
