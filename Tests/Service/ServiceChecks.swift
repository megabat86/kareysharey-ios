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

    static func checkRecentPrescriptions() async throws {
        // The owner log includes confirmed doses even when the schedule no longer lists the drug.
        let owner = """
        {"id":"petA","name":"Test","care":{"medTracker":[
          {"id":1,"name":"Active","intervalHours":8,"lastDose":"\(stamp)","nextDue":"\(later)"},
          {"id":2,"name":"Finished","done":true,"refills":0,"presentation":"capsule"},
          {"id":3,"name":"Closed","manualEnd":true,"presentation":"liquid"},
          {"id":4,"name":"Visit","inClinic":true},
          {"id":5,"name":"Office","done":true,"presentation":"Injectable"}
        ]}}
        """
        func row(_ id: String, _ med: Int, _ name: String, _ secondsAgo: Int,
                 source: String = "sms", route: String = "oral") -> String {
            let given = OwnerDate.string(OwnerDate.parse(now)!.addingTimeInterval(-Double(secondsAgo)))
            return """
            {"id":"\(id)","med_id":"\(med)","name":"\(name)","given_at":"\(given)",
             "logged_at":"\(now)","record_id":"record-\(id)","source":"\(source)","details":{"route":"\(route)"}}
            """
        }
        let boundary = 90 * 86400
        let log = [
            row("earlier", 9, "Amantadine", 3600), row("finished", 2, "Finished", 120),
            row("active", 1, "Active", 60), row("visit", 4, "Visit", 30),
            row("closed", 3, "Closed", boundary), row("old", 10, "Older", boundary + 1),
            row("office", 5, "Office", 15), row("iv", 6, "Infusion", 10, route: "IV"),
            row("clinic", 7, "Visit only", 5, source: "clinic"), row("latest", 9, "Amantadine", 0)
        ]
        let payload = """
        {"now":"\(now)","schedule":\(owner),"doses":[\(log.joined(separator: ","))]}
        """
        let snapshot = try await KareyAPI(transport: Stub([(payload, 200)])).snapshot(token: token)
        precondition(snapshot.medications.map(\.id) == ["1"] && snapshot.medications.first?.nextDue == OwnerDate.parse(later))
        precondition(snapshot.doses.count == log.count)
        let recent = snapshot.recentPrescriptions
        precondition(recent.map(\.id) == ["latest", "finished", "closed"])
        precondition(recent.first?.name == "Amantadine" && recent.first?.source == "sms")
        let saved = try JSONEncoder().encode(snapshot)
        let cached = try JSONDecoder().decode(UpcomingSnapshot.self, from: saved)
        precondition(cached.recentPrescriptions == recent)
        let unconfirmed = payload.replacingOccurrences(of: "\"record-latest\"", with: "null")
        try await fails(.unconfirmed) {
            _ = try await KareyAPI(transport: Stub([(unconfirmed, 200)])).snapshot(token: token)
        }
    }

    static func inventoryChecks() async throws {
        let start = OwnerDate.parse("2027-01-02T12:00:00Z")!
        let late = start.addingTimeInterval(5400)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let clock = PrescriptionInventory.clock(start, hours: 12, now: late, calendar: utc)!
        precondition(clock.start == start && clock.next == start.addingTimeInterval(43200))
        precondition(PrescriptionInventory.clock(start, hours: 0) == nil)
        let payload = """
        {"pet":{"id":"petA","name":"Test","care":{"medTracker":[
         {"id":1,"name":"Example","strength":"100 mg","presentation":"Tablet","perDose":1,"dosesGiven":32,
          "lastDose":"\(stamp)","firstDue":"\(later)","manualEnd":true,"endDate":"2026-12-01","scriptSeen":["abc"]},
         {"id":2,"name":"Clinic","inClinic":true},{"id":3,"name":"Shot","presentation":"Injection"},
         {"id":4,"name":"Liquid","presentation":"Solution","onHand":23,"countedAtDose":32,"dosesGiven":33,"perDose":0.5,"refills":0}
        ]}},"archived":["4"],"recentLogs":[{"med_id":5,"name":"From history","given_at":"\(stamp)"}]}
        """
        let stub = Stub([(payload,200),("{\"ok\":true}",200),("{}",409)])
        let client = InventoryClient(transport:stub)
        let book = try await client.read(token:token)
        precondition(Set(book.items.map(\.id)) == ["1","4","5"])
        precondition(book.items.first { $0.id == "4" }?.onHand == 22.5)
        precondition(book.items.first { $0.id == "4" }?.archived == true)
        precondition(book.items.first { $0.id == "4" }?.stopped == false)
        let count = PrescriptionInventory.Change(strength:"100 mg",form:"Tablet",perDose:0.5,onHand:23,refills:0)
        typealias Row = PrescriptionInventory.Row
        func first(_ data: Data) throws -> Row {
            let result = try JSONSerialization.jsonObject(with:data) as! Row
            let after = result["after"] as! Row
            return (after["medTracker"] as! [Row])[0]
        }
        let held = try first(book.payload(for:"1",change:count))
        precondition(held["manualEnd"] as? Bool == true && held["reactivatedAt"] == nil)
        var resume = count
        resume.restore = true
        try await client.save(book,id:"1",change:resume,token:token)
        let requests = await stub.history()
        let updated = try first(requests[1].httpBody!)
        precondition(updated["qty"] as? Int == 78 && updated["onHand"] as? Int == 23)
        precondition(updated["refills"] as? Int == 0 && updated["manualEnd"] as? Bool == false)
        precondition(updated["dosesGiven"] as? Int == 32 && updated["lastDose"] as? String == stamp)
        precondition(updated["scriptSeen"] as? [String] == ["abc"] && updated["id"] as? Int == 1)
        try await fails(.unauthorized) { try await client.save(book,id:"1",change:count,token:"petB.session") }
        try await fails(.rejected(409)) { try await client.save(book,id:"1",change:count,token:token) }
        print("Passed inventory counts, half units, zero refills, resumed IDs, time anchors and stale/sibling guards")
    }

    static func main() async throws {
        try await inventoryChecks()
        try await checkRecentPrescriptions()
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
