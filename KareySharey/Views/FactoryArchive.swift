import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct FactoryPhoto: Identifiable, Sendable {
    let id: Int
    let date: String
    let place: String
    let scene: String
    let favorite: Bool
    let note: String
    let filename: String
    let preview: URL
    let detail: URL?
    let searchText: String
    let extraTerms: String

    var caption: String {
        [String(date.prefix(10)), place, scene].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    // The gallery's fixed-width rows are published by the archive, after privacy filtering.
    init?(_ row: [Any]) {
        guard row.count >= 25, let id = row[0] as? Int, id > 0,
              let tile = row[1] as? String, let preview = Self.asset(tile, prefix: "t") else { return nil }
        func text(_ index: Int) -> String { row.indices.contains(index) ? (row[index] as? String ?? "") : "" }
        self.id = id
        self.preview = preview
        date = text(2).replacingOccurrences(of: "T", with: " ")
        favorite = row[7] as? Int == 1
        filename = text(8)
        place = text(22).isEmpty ? text(16) : text(22)
        scene = text(21)
        note = text(27)
        searchText = [date, filename, text(16), place, scene, text(26), note].joined(separator: " ").lowercased()

        extraTerms = FactoryTerms.extras(note: note, scene: scene, date: date, favorite: favorite)

        // Prefer the archive's JPEG copy of a HEIC. Don't download raw files or videos on swipe.
        let original = text(24)
        let ext = (original as NSString).pathExtension.lowercased()
        if ext == "heic", (filename as NSString).pathExtension.lowercased() == ext {
            detail = Self.asset("j/" + (filename as NSString).deletingPathExtension + ".jpg", prefix: "j")
        } else if ["jpg", "jpeg", "png"].contains(ext), let bytes = row[25] as? Int,
                  (1...18_000_000).contains(bytes) {
            detail = Self.asset(original, prefix: "o")
        } else {
            detail = nil
        }
    }

    private static func asset(_ path: String, prefix: String) -> URL? {
        let parts = path.components(separatedBy: "/")
        guard parts.first == prefix, parts.count == (prefix == "t" ? 3 : 2),
              !path.contains("\\"), !path.contains("%"),
              path.rangeOfCharacter(from: .controlCharacters) == nil,
              !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else { return nil }
        return parts.reduce(FactoryArchive.host) { $0.appendingPathComponent($1, isDirectory: false) }
    }
}

enum FactoryError: Error { case noArchive, unavailable }

/// Per signed-in screen. Owner credentials never go to the separate gallery origin.
/// Use its regular filtered feed, without a private key, cookies, disk caching or redirects.
final class FactoryArchive: @unchecked Sendable {
    static let host = URL(string: "https://archive.kareysharey.com")!
    private let owner: any KareyTransport
    private let gallery: any KareyTransport
    private let previews = NSCache<NSURL, NSData>()

    init(owner: any KareyTransport = OwnerTransport(), gallery: any KareyTransport = OwnerTransport()) {
        self.owner = owner
        self.gallery = gallery
        previews.totalCostLimit = 12 * 1024 * 1024
        previews.countLimit = 90
    }

    func photos(token: String) async throws -> [FactoryPhoto] {
        struct Permission: Decodable { let available: Bool }
        var req = URLRequest(url: URL(string: "https://kareysharey.com/api/owner/factory")!)
        req.setValue("ios", forHTTPHeaderField: "X-KS-Client")
        req.setValue("KareySharey/iOS", forHTTPHeaderField: "User-Agent")
        req.setValue(token, forHTTPHeaderField: "X-Owner-Token")
        req.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        let (data, status) = try await owner.send(req)
        try Task.checkCancellation()
        guard status != 401 else { throw KareyAPIError.unauthorized }
        guard status == 200 else { throw FactoryError.unavailable }
        guard try JSONDecoder().decode(Permission.self, from: data).available else { throw FactoryError.noArchive }
        let page = try await fetch(Self.host.appendingPathComponent("browse"), accept: "text/html")
        let result = try Self.decode(page)
        try Task.checkCancellation()
        previews.removeAllObjects()
        return result
    }

    /// Decode the published JSON only. Never load a web page into a view or execute scripts.
    static func decode(_ page: Data) throws -> [FactoryPhoto] {
        guard let marker = page.range(of: Data("const P = [".utf8)),
              let end = page[marker.upperBound...].firstIndex(of: 10),
              let close = page.range(of: Data("];".utf8), options: .backwards, in: marker.upperBound..<end),
              let rows = try JSONSerialization.jsonObject(with: page.subdata(in: (marker.upperBound - 1)..<(close.lowerBound + 1))) as? [[Any]]
        else { throw FactoryError.unavailable }
        var ids: Set<Int> = []
        var result: [FactoryPhoto] = []
        result.reserveCapacity(rows.count)
        for row in rows {
            if result.count % 256 == 0 { try Task.checkCancellation() }
            if let photo = FactoryPhoto(row), ids.insert(photo.id).inserted { result.append(photo) }
        }
        guard rows.isEmpty || !result.isEmpty else { throw FactoryError.unavailable }
        return result
    }

    func imageData(_ url: URL, preview: Bool) async throws -> Data {
        if preview, let cached = previews.object(forKey: url as NSURL) { return cached as Data }
        let data = try await fetch(url, accept: "image/*")
        if preview { previews.setObject(data as NSData, forKey: url as NSURL, cost: data.count) }
        return data
    }

    private func fetch(_ url: URL, accept: String) async throws -> Data {
        guard url.host == Self.host.host, url.scheme == "https", url.user == nil,
              url.password == nil, url.port == nil else { throw FactoryError.unavailable }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        req.setValue("KareySharey/iOS", forHTTPHeaderField: "User-Agent")
        req.setValue(accept, forHTTPHeaderField: "Accept")
        let (data, status) = try await gallery.send(req)
        try Task.checkCancellation()
        guard status == 200 else { throw FactoryError.unavailable }
        return data
    }
}

struct FactoryFilter: Equatable, Sendable {
    enum Sort: String, CaseIterable, Sendable {
        case recent = "Newest first"
        case oldest = "Oldest first"
        case archive = "Archive order"
    }

    var sort = Sort.recent
    var query = ""
    var favorites = false

    func apply(to source: [FactoryPhoto]) async -> [FactoryPhoto] {
        let terms = query.lowercased().split(whereSeparator: { $0.isWhitespace }).map(String.init)
        var filtered = source.filter { photo in
            (!favorites || photo.favorite) && terms.allSatisfy { photo.searchText.contains($0) || photo.extraTerms.contains($0) }
        }
        if sort != .archive {
            filtered.sort { a, b in
                if a.date == b.date { return a.id > b.id }
                if a.date.isEmpty { return false }
                if b.date.isEmpty { return true }
                return sort == .recent ? a.date > b.date : a.date < b.date
            }
        }
        return filtered
    }
}
