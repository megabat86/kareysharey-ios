#if SERVICE_TESTS
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private actor Stub: KareyTransport {
    private var replies: [(String, Int)]
    private var requests: [URLRequest] = []
    init(_ replies: [(String, Int)]) { self.replies = replies }
    func send(_ request: URLRequest) async throws -> (Data, Int) {
        requests.append(request)
        guard !replies.isEmpty else { throw URLError(.notConnectedToInternet) }
        let (body, status) = replies.removeFirst()
        return (Data(body.utf8), status)
    }
    func history() -> [URLRequest] { requests }
}

@main
private struct ServiceChecks {
    static let token = "petA.1.sfixture"
    static let now = "2026-12-16T10:15:00.000Z"
    static let stamp = "2026-12-16T10:14:30.125Z"
    static let later = "2026-12-16T18:00:00.000Z"
    static let animal = """
    {"id":"petA","name":"Test","slug":"test-pet","care":{"medTracker":[
      {"id":1,"name":"First","strength":"1 mg","presentation":"tablet","perDose":"0.5","intervalHours":"8","lastDose":"\(stamp)","nextDue":"\(later)"},
      {"id":2,"name":"As needed","asNeeded":true,"intervalHours":12,"nextDue":"\(later)"},
      {"id":3,"name":"Closed","manualEnd":true},{"id":4,"name":"Visit","inClinic":true},
      {"id":5,"name":"Unknown","last":"\(stamp)","nextDue":"\(later)"},
      {"id":6,"name":"Stale","intervalHours":24,"lastDose":"2026-12-15T10:00:00Z","nextDue":"\(later)"},
      {"id":7,"name":"Backwards","intervalHours":48,"lastDose":"\(stamp)","nextDue":"2026-12-15T10:00:00Z"},
      {"id":8,"name":"Unconfirmed","intervalHours":24,"scheduleUnconfirmed":true,"nextDue":"\(later)"}
    ]}}
    """
    static let rows = """
    [{"id":"a","med_id":"1","name":"First","given_at":"\(stamp)","logged_at":"\(now)","record_id":"recordA"},
     {"id":"b","med_id":"6","name":"Stale","given_at":"\(now)","logged_at":"\(now)","record_id":"recordB"}]
    """
    static let patched = """
    {"now":"\(now)","schedule":\(animal),"doses":\(rows)}
    """
    static let old = """
    {"now":"\(now)","doses":\(rows)}
    """
    static func fails(_ expected: KareyAPIError, _ work: () async throws -> Void) async throws {
        do { try await work(); fatalError("Expected \(expected)") }
        catch let error as KareyAPIError { precondition(error == expected, "\(error) differs from \(expected)") }
    }

    static func main() async throws {
        let stub = Stub([(patched, 200)])
        let snapshot = try await KareyAPI(transport: stub).snapshot(token: token)
        precondition(snapshot.pet == Pet(id: "petA", name: "Test", slug: "test-pet"))
        precondition(snapshot.medications.map(\.id) == ["1", "2", "5", "6", "7", "8"])
        precondition(snapshot.doses.map(\.id) == ["b", "a"] && snapshot.appointments.isEmpty)
        let meds = snapshot.medications
        precondition(meds[0].nextDue == OwnerDate.parse(later))
        precondition(meds[0].lastDose == OwnerDate.parse(stamp))
        precondition(meds[0].intervalHours == 8 && meds[0].perDose == 0.5)
        precondition(meds[1].asNeeded && meds[2].lastDose == nil)
        precondition(meds[3].lastDose == OwnerDate.parse(now))
        precondition(meds.dropFirst().allSatisfy { $0.nextDue == nil })
        let requests = await stub.history()
        precondition(requests.count == 1)
        precondition(requests[0].url?.absoluteString == "https://kareysharey.com/api/owner/meds/log?days=all&schedule=1")
        precondition(requests[0].httpMethod == "GET")
        precondition(requests[0].value(forHTTPHeaderField: "X-Owner-Token") == token)
        precondition(requests[0].value(forHTTPHeaderField: "X-KS-Client") == "ios")

        let legacy = Stub([(old, 200), ("{\"pet\":\(animal)}", 200)])
        let fallback = try await KareyAPI(transport: legacy).snapshot(token: token)
        precondition(fallback.medications.allSatisfy { $0.nextDue == nil })
        precondition(fallback.medications[0].lastDose == OwnerDate.parse(stamp))
        let history = await legacy.history()
        precondition(history.count == 2 && history[1].url?.path == "/api/owner/bootstrap")

        let invalidSession = KareyAPI(transport: Stub([(patched, 200)]))
        try await fails(.invalidResponse) { _ = try await invalidSession.snapshot(token: "petAB.1.sfixture") }
        let pending = patched.replacingOccurrences(of: "\"recordA\"", with: "null")
        try await fails(.unconfirmed) {
            _ = try await KareyAPI(transport: Stub([(pending, 200)])).snapshot(token: token)
        }
        let malformed = patched.replacingOccurrences(of: stamp, with: "invalid")
        try await fails(.invalidResponse) {
            _ = try await KareyAPI(transport: Stub([(malformed, 200)])).snapshot(token: token)
        }

        let given = OwnerDate.parse(stamp)!
        let key = UUID().uuidString
        let success = """
        {"ok":true,"recordId":"saved","givenAt":"\(stamp)","next":"\(later)"}
        """
        let duplicate = """
        {"ok":true,"duplicate":true,"recordId":"saved","givenAt":"\(stamp)"}
        """
        let writes = Stub([(success, 200), (duplicate, 200)])
        let api = KareyAPI(transport: writes)
        let first = try await api.logDose(token: token, medicationID: "1", givenAt: given, key: key)
        let repeatCall = try await api.logDose(token: token, medicationID: "1", givenAt: given, key: key)
        precondition(first.recordID == repeatCall.recordID && !first.duplicate && repeatCall.duplicate)
        precondition(first.nextDue == OwnerDate.parse(later) && repeatCall.nextDue == nil)
        for request in await writes.history() {
            precondition(request.httpMethod == "POST" && request.url?.path == "/api/owner/meds/1/dose")
            let body = try JSONDecoder().decode([String:String].self, from: request.httpBody!)
            precondition(body == ["key":key, "at":stamp])
        }
        let errors: [(String, Int, KareyAPIError)] = [
            ("{}", 401, .unauthorized), ("{}", 409, .rejected(409)),
            ("{}", 429, .temporarilyUnavailable), ("{}", 500, .temporarilyUnavailable),
            ("{}", 200, .unconfirmed), ("{\"ok\":true,\"duplicate\":true}", 200, .unconfirmed),
            (duplicate.replacingOccurrences(of: stamp, with: now), 200, .unconfirmed)
        ]
        for (body,status,expected) in errors {
            let failing = KareyAPI(transport: Stub([(body,status)]))
            try await fails(expected) {
                _ = try await failing.logDose(token: token, medicationID: "1", givenAt: given, key: key)
            }
        }
        let offline = KareyAPI(transport: Stub([]))
        try await fails(.temporarilyUnavailable) { _ = try await offline.snapshot(token: token) }
        try await fails(.rejected(400)) {
            _ = try await offline.logDose(token: token, medicationID: "..", givenAt: given, key: key)
        }
        print("Owner API transport checks passed (fixtures only)")
    }
}
#endif
