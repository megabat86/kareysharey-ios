import Foundation

enum ReleaseInfo {
    static let marker = "kareysharey.revision.local"
    static var description: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "—"
        let number = info["CFBundleVersion"] as? String ?? "—"
        let revision = marker.split(separator: ".").last?.prefix(7) ?? "local"
        return "Version \(version) · Build \(number) · \(revision)"
    }
}

/// Old web shortcuts can still be present in text. Resolve the four known entry
/// points locally. Never hand a query, login token, or arbitrary URL to a tool.
enum AppDestination: Equatable {
    case records, factory, feeding, toxin
    init?(shortcut: URL) {
        guard shortcut.scheme?.lowercased() == "https",
              shortcut.user == nil, shortcut.password == nil, shortcut.port == nil,
              shortcut.path.isEmpty || shortcut.path == "/",
              shortcut.query == nil, shortcut.fragment == nil else { return nil }
        switch shortcut.host?.lowercased() {
        case "kareysharey.com": self = .records
        case "archive.kareysharey.com": self = .factory
        case "weight.kareysharey.com": self = .feeding
        case "tox.kareysharey.com": self = .toxin
        default: return nil
        }
    }
}
