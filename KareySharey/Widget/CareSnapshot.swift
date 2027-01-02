import Foundation

/// Links describe a review screen only. No identifiers, amounts or write actions.
enum CareRoute: String, Identifiable, CaseIterable {
    case meds, meal
    var id: String { rawValue }
    var url: URL { URL(string: "kareysharey://review/" + rawValue)! }
    init?(link: URL) {
        guard let match = Self.allCases.first(where: { $0.url.absoluteString == link.absoluteString }) else { return nil }
        self = match
    }
}

/// This is the entire widget data contract. Never share tokens, notes or the journal.
struct CareRow: Codable, Equatable {
    let pet: String
    let title: String
    let due: Date?
    let last: Date?
    var detail: String = ""
}

struct CareSnapshot: Codable, Equatable {
    static let kind = "KareyShareyCare"
    static let group = "group.com.kareysharey.app"
    static let lifetime: TimeInterval = 24 * 3600
    let updated: Date
    let meds: [CareRow]
    let meals: [CareRow]

    func valid(at date: Date) -> Bool {
        let age = date.timeIntervalSince(updated)
        return age >= -60 && age < Self.lifetime
    }

    func rows(_ route: CareRoute) -> [CareRow] { route == .meds ? meds : meals }

    static func ordered(_ rows: [CareRow]) -> [CareRow] {
        rows.sorted {
            let a = $0.due ?? .distantFuture, b = $1.due ?? .distantFuture
            if a != b { return a < b }
            if $0.pet != $1.pet { return $0.pet < $1.pet }
            return $0.title < $1.title
        }
    }

    #if os(iOS)
    static var file: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appendingPathComponent("care-v1.json")
    }
    static func read() -> CareSnapshot? {
        guard let file, let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }
    #endif
}
