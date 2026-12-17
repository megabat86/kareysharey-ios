// Run from the repository root with Swift 5.9 or later.
// swiftc -swift-version 5 KareySharey/Service/*.swift KareySharey/Views/{RecordsService,LabSeries}.swift Tests/Labs/LabChecks.swift -o /tmp/labchecks && /tmp/labchecks
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private struct Reports: KareyTransport {
    func send(_ request: URLRequest) async throws -> (Data, Int) {
        precondition(request.url?.absoluteString == "https://kareysharey.com/api/owner/bootstrap")
        precondition(request.httpMethod == "GET" && request.value(forHTTPHeaderField: "Cache-Control") == "no-store")
        let response = #"""
        {"pet":{"id":"fixture"},"records":[
          {"id":"copy","type":"Visit","date":"2025-02-01","labs":[{"name":"ALKP","value":22.00,"unit":"IU/L"}]},
          {"id":5,"type":"Lab","date":"2025-02-01","clinic":"Clinic","vet":"Provider","fileKey":"lab.pdf",
           "labs":[{"name":"ALP","value":"22.0","lo":10,"hi":"18","unit":"U/L"},
                   {"name":"Neutrophils","value":0.1,"unit":"K/µL","lo":1},
                   {"name":"% NEUT","value":5,"unit":"%","lo":5,"hi":12},
                   {"name":"Screen","value":"Negative"},
                   {"name":"B","value":"<2","hi":1,"unit":"U/L"},
                   {"name":"Test","value":0,"lo":0,"hi":0},
                   {"name":"Bad limits","value":3,"lo":9,"hi":4},
                   {"name":"Qualitative","value":true,"unit":null},
                   {"name":"Panel","value":null},
                   {"name":"Nonfinite","value":"NaN"}]},
          {"id":"history","type":"Summary","date":"2024-02-29","notes":"Estimated reference ranges",
           "labs":[{"name":"Alkaline phosphatase","unit":"U/L","value":"8.0","lo":10,"hi":25},
                   {"name":"NEU#","unit":"10^3/uL","value":4},
                   {"name":"ABS NEUTS","unit":"/uL","value":4000}]},
          {"id":"late","type":"Emergency","date":"2025-02-03","labs":[
                   {"name":"ALP","unit":"U/L","value":26,"hi":"25"},
                   {"name":"ALP","unit":"U/L","value":21,"lo":"11"},
                   {"name":"NEUT","unit":"K/uL","value":"1.3"},
                   {"name":"Screen","value":"Inconclusive"}]},
          {"id":"unknown","date":"2025-02-30","labs":[
                   {"name":"ALP","unit":"U/L","value":999},
                   {"name":"Different","value":7,"hi":"none"},
                   {"name":"","value":42},null,"legacy note"]},
          {"id":"ordinary","labs":null}
        ]}
        """#
        return (Data(response.utf8), 200)
    }
}

@main private struct LabChecks {
    static func main() async throws {
        let api = RecordsService(transport: Reports())
        let rows = try await api.records(token: "fixture.test")
        let panels = rows.filter { !$0.labs.isEmpty }
        precondition(panels.count == 5 && panels[1].files.first?.key == "lab.pdf")
        let tests = LabSeries.group(rows)
        let alp = tests.first { $0.name == "ALP" }!
        precondition(alp.results.count == 5 && alp.points.count == 4)
        precondition(alp.points.map(\.date) == ["2024-02-29", "2025-02-01", "2025-02-03", "2025-02-03"])
        precondition(alp.results.last?.day == nil && alp.latest.date == "2025-02-03")
        precondition(alp.searchable.contains("alkp") && alp.searchable.contains("alkaline phosphatase"))
        precondition(alp.results.filter { $0.flag == .high }.count == 2)
        precondition(alp.results.filter { $0.flag == .low }.count == 1)
        precondition(alp.results.filter { $0.flag == .normal }.count == 1)
        precondition(alp.latestRange?.recordID == "5" && alp.latestRange?.rangeText == "10–18")
        precondition(alp.latestRange?.value == "22.0" && alp.latestRange?.vet == "Provider")
        precondition(alp.points.first?.rangeText == "10–25 (estimated)")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        precondition(calendar.component(.day, from: alp.points.first!.day!) == 29)
        precondition(Set(alp.results.map(\.id)).count == alp.results.count)
        let diff = tests.first { $0.unit == "K/uL" }!
        precondition(diff.points.compactMap(\.number) == [4, 0.1, 1.3])
        precondition(diff.points[1].flag == .low)
        precondition(tests.first { $0.unit == "%" }?.latest.flag == .normal)
        precondition(tests.first { $0.unit == "/uL" }?.points.count == 1)
        let screen = tests.first { $0.name == "Screen" }!
        precondition(screen.points.isEmpty && screen.results.map(\.value) == ["Inconclusive", "Negative"])
        let panel = rows[1].labs
        precondition(panel[4].value == "<2" && panel[4].number == nil && panel[4].flag == .unknown)
        precondition(panel[5].number == 0 && panel[5].flag == .normal)
        precondition(panel[6].low == nil && panel[6].high == nil && panel[6].flag == .unknown)
        precondition(panel.suffix(3).allSatisfy { $0.number == nil })
        precondition(rows[4].labs.count == 2 && rows[4].labs[1].flag == .unknown)
        precondition(LabSeries.group([]).isEmpty)
        let sameRow: [String: Any] = ["id":"report", "date":"2025-01-10",
            "labs":[["name":"Ca","unit":"mg/dL","value":1], ["name":"Ca (CORR)","unit":"mg/dL","value":2]]]
        let mixed = try ["one","two"].map { try PetRecord(sameRow, ownerID:$0) }
        precondition(LabSeries.group(mixed).count == 4)
        do {
            _ = try await api.records(token: "wrong.test")
            preconditionFailure("Wrong-pet reports must not load")
        } catch RecordsIssue.unreadable {}
        print("Lab checks passed: report links, aliases, deduplication, date order, reference ranges, missing values, units and pet isolation.")
    }
}
