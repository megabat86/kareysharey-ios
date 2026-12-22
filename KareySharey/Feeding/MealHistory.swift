import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// A reminder identifies the planned occurrence. The history and daily totals use fedAt.
struct MealEntry: Codable, Equatable, Identifiable {
    let id: UUID
    let scheduled: Date?
    let fedAt: Date
    let grams: Double?
    let kcal: Double?
    let note: String

    init(id: UUID = UUID(), scheduled: Date?, fedAt: Date, grams: Double?, kcal: Double?, note: String) {
        self.id = id
        self.scheduled = scheduled
        self.fedAt = fedAt
        self.grams = grams
        self.kcal = kcal
        self.note = note
    }

    fileprivate var valid: Bool {
        fedAt.timeIntervalSinceReferenceDate.isFinite &&
        scheduled?.timeIntervalSinceReferenceDate.isFinite != false &&
        [grams, kcal].compactMap { $0 }.allSatisfy { $0.isFinite && $0 >= 0 }
    }
}

/// Each pet's local history and menu live in separate protected files.
struct MealHistory {
    private struct Record: Codable {
        let petID: String
        let entries: [MealEntry]
    }

    private struct SavedMenu: Codable {
        let petID: String
        let menu: FeedingMenu
    }

    private enum Failure: LocalizedError {
        case unreadable, invalid, duplicate, changed, invalidPlan

        var errorDescription: String? {
            switch self {
            case .unreadable: return "Couldn’t verify this pet’s meal history."
            case .invalid: return "Check the feeding time and any amounts you entered."
            case .duplicate: return "This meal is already logged. Open it in history to make changes."
            case .changed: return "This entry changed. Reopen it in history."
            case .invalidPlan: return "Couldn’t verify this pet’s feeding plan."
            }
        }
    }

    private let petID: String
    private let url: URL
    private var menuURL: URL { url.deletingPathExtension().appendingPathExtension("menu.json") }
    private static let lock = NSLock()

    init(petID: String) throws {
        let root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                appropriateFor: nil, create: true)
        try self.init(petID: petID, root: root)
    }

    init(petID: String, root: URL) throws {
        guard !petID.isEmpty else { throw Failure.unreadable }
        self.petID = petID
        var dir = root.appendingPathComponent("MealHistory", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        #if canImport(CryptoKit)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try dir.setResourceValues(flags)
        let name = SHA256.hash(data: Data(petID.utf8)).map { String(format: "%02x", $0) }.joined()
        #else
        // Linux test fixtures only.
        let name = petID.utf8.map { String(format: "%02x", $0) }.joined()
        #endif
        url = dir.appendingPathComponent(name + ".json")
    }

    private func read(_ file: URL) throws -> Data? {
        do { return try Data(contentsOf: file) }
        catch CocoaError.fileReadNoSuchFile { return nil }
    }

    private func write<T: Encodable>(_ value: T, to file: URL) throws {
        let data = try JSONEncoder().encode(value)
        #if os(iOS)
        try data.write(to: file, options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: file, options: .atomic)
        #endif
    }

    private func remove(_ file: URL) throws {
        do { try FileManager.default.removeItem(at: file) }
        catch CocoaError.fileNoSuchFile { return }
    }

    func loadMenu() throws -> FeedingMenu? {
        guard let data = try read(menuURL) else { return nil }
        let plan = try JSONDecoder().decode(SavedMenu.self, from: data)
        guard plan.petID == petID, plan.menu.isValid else { throw Failure.invalidPlan }
        return plan.menu
    }

    func saveMenu(_ menu: FeedingMenu?) throws {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        guard let menu else { return try remove(menuURL) }
        guard menu.isValid else { throw Failure.invalidPlan }
        try write(SavedMenu(petID: petID, menu: menu), to: menuURL)
    }

    /// Only for confirmed deletion of this pet. Signing out leaves both files intact.
    func removeAll() throws {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        var failure: Error?
        for file in [url, menuURL] {
            do { try remove(file) }
            catch { failure = error }
        }
        if let failure { throw failure }
    }

    func load() throws -> [MealEntry] {
        guard let data = try read(url) else { return [] }
        let record = try JSONDecoder().decode(Record.self, from: data)
        let entries = record.entries
        let scheduled = entries.compactMap(\.scheduled)
        guard record.petID == petID, entries.allSatisfy(\.valid),
              Set(entries.map(\.id)).count == entries.count, Set(scheduled).count == scheduled.count else {
            throw Failure.unreadable
        }
        return entries.sorted { $0.fedAt > $1.fedAt }
    }

    @discardableResult
    func save(_ entry: MealEntry, replacing old: MealEntry?) throws -> [MealEntry] {
        guard entry.valid, entry.fedAt <= Date() else { throw Failure.invalid }
        if let old, old.id != entry.id { throw Failure.changed }
        return try update(removing: old, inserting: entry)
    }

    @discardableResult
    func delete(_ entry: MealEntry) throws -> [MealEntry] {
        try update(removing: entry, inserting: nil)
    }

    /// Serialize read-modify-write across sheets. Reject stale edits and repeated taps.
    private func update(removing old: MealEntry?, inserting new: MealEntry?) throws -> [MealEntry] {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        var entries = try load()
        if let old {
            guard let i = entries.firstIndex(of: old) else { throw Failure.changed }
            entries.remove(at: i)
        }
        if let new {
            guard !entries.contains(where: { $0.id == new.id || (new.scheduled != nil && $0.scheduled == new.scheduled) })
            else { throw Failure.duplicate }
            entries.insert(new, at: 0)
            entries.sort { $0.fedAt > $1.fedAt }
        }
        try write(Record(petID: petID, entries: entries), to: url)
        return entries
    }
}
