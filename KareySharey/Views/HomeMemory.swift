import Foundation

/// Choose only from the current pet's already filtered gallery. Never persist
/// a URL, token, image or archive note. An explicit choice wins over rotation.
enum HomeMemory {
    static func key(for petID: String) -> String { "home.photo.id." + petID }

    static func pick(from photos: [FactoryPhoto], pinned: Int, today: Date, calendar: Calendar) -> FactoryPhoto? {
        if pinned > 0 { return photos.first { $0.id == pinned } }
        guard !photos.isEmpty else { return nil }
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let day = gregorian.dateComponents([.year, .month, .day], from: today)
        let suffix = String(format: "-%02d-%02d", day.month ?? 0, day.day ?? 0)
        let memories = photos.filter {
            $0.date.prefix(10).hasSuffix(suffix) &&
            (Int($0.date.prefix(4)) ?? Int.max) < (day.year ?? 0)
        }
        let pool = memories.isEmpty ? photos : memories
        let hearts = pool.filter(\.favorite)
        let candidates = hearts.isEmpty ? pool : hearts
        let index = (gregorian.ordinality(of: .day, in: .year, for: today) ?? 1) - 1
        return candidates[index % candidates.count]
    }
}
