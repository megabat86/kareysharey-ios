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

    var valid: Bool {
        fedAt.timeIntervalSinceReferenceDate.isFinite &&
        scheduled?.timeIntervalSinceReferenceDate.isFinite != false &&
        [grams, kcal].compactMap { $0 }.allSatisfy { $0.isFinite && $0 >= 0 }
    }
}

/// The same identifiers survive retries and a new device. Never infer a deletion
/// from an empty cache unless this pet previously verified the matching record.
enum MealDocument: Codable, Equatable {
    case meal(MealEntry)
    case plan(FeedingMenu)

    var key: String {
        switch self {
        case .meal(let entry): return entry.id.uuidString
        case .plan: return "plan"
        }
    }

    var valid: Bool {
        switch self {
        case .meal(let entry): return entry.valid
        case .plan(let menu): return menu.isValid
        }
    }
}

typealias MealDocuments = [String: MealDocument]

/// Protected per-pet cache. Both older file formats remain readable.
struct MealHistory {
    private struct Record: Codable, Equatable {
        let petID: String
        var entries: [MealEntry]
        // nil means a pre-sync file. Those entries were promised device-only storage.
        var deviceOnly: [UUID]?
        var confirmed: MealDocuments?
        var sending: MealDocuments?
        var pendingFamily: Set<UUID>?

        var privateIDs: Set<UUID> { Set(deviceOnly ?? entries.map(\.id)) }
    }

    private struct SavedMenu: Codable {
        let petID: String
        let menu: FeedingMenu
        var shared: Bool?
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

    func loadMenu() throws -> FeedingMenu? { try savedMenu()?.menu }

    private func savedMenu() throws -> SavedMenu? {
        guard let data = try read(menuURL) else { return nil }
        let plan = try JSONDecoder().decode(SavedMenu.self, from: data)
        guard plan.petID == petID, plan.menu.isValid else { throw Failure.invalidPlan }
        return plan
    }

    func saveMenu(_ menu: FeedingMenu?, shared: Bool = true) throws {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        guard let menu else { return try remove(menuURL) }
        guard menu.isValid else { throw Failure.invalidPlan }
        try write(SavedMenu(petID: petID, menu: menu, shared: shared), to: menuURL)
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
        try record().entries.sorted { $0.fedAt > $1.fedAt }
    }

    private func record() throws -> Record {
        guard let data = try read(url) else { return Record(petID: petID, entries: [], deviceOnly: []) }
        let record = try JSONDecoder().decode(Record.self, from: data)
        let entries = record.entries
        let scheduled = entries.compactMap(\.scheduled)
        guard record.petID == petID, entries.allSatisfy(\.valid),
              Set(entries.map(\.id)).count == entries.count, Set(scheduled).count == scheduled.count else {
            throw Failure.unreadable
        }
        for docs in [record.confirmed, record.sending].compactMap({ $0 }) {
            guard docs.allSatisfy({ $0.key == $0.value.key && $0.value.valid }) else { throw Failure.unreadable }
        }
        return record
    }

    @discardableResult
    func save(_ entry: MealEntry, replacing old: MealEntry?, family: Bool = false) throws -> [MealEntry] {
        guard entry.valid, entry.fedAt <= Date() else { throw Failure.invalid }
        if let old, old.id != entry.id { throw Failure.changed }
        return try update(removing: old, inserting: entry, family: family)
    }

    @discardableResult
    func delete(_ entry: MealEntry) throws -> [MealEntry] {
        try update(removing: entry, inserting: nil)
    }

    /// Serialize read-modify-write across sheets. Reject stale edits and repeated taps.
    private func update(removing old: MealEntry?, inserting new: MealEntry?, family: Bool = false) throws -> [MealEntry] {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        var state = try record()
        var entries = state.entries.sorted { $0.fedAt > $1.fedAt }
        var legacy = state.privateIDs
        if let old {
            guard let i = entries.firstIndex(of: old) else { throw Failure.changed }
            entries.remove(at: i)
            if new == nil { legacy.remove(old.id); state.pendingFamily?.remove(old.id) }
        }
        if let new {
            guard !entries.contains(where: { $0.id == new.id || (new.scheduled != nil && $0.scheduled == new.scheduled) })
            else { throw Failure.duplicate }
            if family {
                state.pendingFamily = (state.pendingFamily ?? []).union([new.id])
            }
            entries.insert(new, at: 0)
            entries.sort { $0.fedAt > $1.fedAt }
        }
        state.deviceOnly = Array(legacy)
        state.entries = entries
        try write(state, to: url)
        return entries
    }
}

extension MealHistory {
    var needsFamilySync: Bool {
        get throws { try record().pendingFamily?.isEmpty == false }
    }

    var hasPrivateMenu: Bool {
        get throws {
            guard let saved = try savedMenu() else { return false }
            return saved.shared != true
        }
    }

    func needsImport() throws -> Bool {
        try !record().privateIDs.isEmpty || hasPrivateMenu
    }

    func includeEarlierMeals() throws {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        var state = try record()
        if var saved = try savedMenu(), saved.shared != true {
            saved.shared = true
            try write(saved, to: menuURL)
        }
        state.deviceOnly = []
        try write(state, to: url)
    }

    struct Changes {
        let target: MealDocuments
        let writes: [String]
        let conflicts: Set<String>
    }

    /// Three-way merge. Apply remote-only changes, keep unconfirmed edits and
    /// deletions across restarts, and never replace a conflicting server value.
    func reconcile(_ remote: MealDocuments, preferServer: Set<String> = []) throws -> Changes {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        guard remote.allSatisfy({ $0.key == $0.value.key && $0.value.valid }) else { throw Failure.unreadable }
        let before = try record()
        let plan = try savedMenu()
        var local = MealDocuments()
        let privateIDs = before.privateIDs
        var personal = [MealEntry]()
        for entry in before.entries {
            let doc = MealDocument.meal(entry)
            if privateIDs.contains(entry.id) && remote[doc.key] != doc {
                personal.append(entry)
            } else {
                local[doc.key] = doc
            }
        }
        let hiddenPlan = plan != nil && plan?.shared != true
        if let plan, !hiddenPlan { local["plan"] = .plan(plan.menu) }

        var base = before.confirmed ?? [:]
        var target = remote
        var conflicts = Set<String>()
        var writes = [String]()
        let keys = Set(local.keys).union(remote.keys).union(base.keys).union(before.sending?.keys ?? [:].keys)
        for key in keys.sorted() {
            let cloud = remote[key]
            if key == "plan" && hiddenPlan { continue }
            // The app has no delete-plan action. A missing cache file cannot authorize deletion.
            if key == "plan" && local[key] == nil { base[key] = cloud; continue }
            // The server may have applied the previous request before its reply was lost.
            if let sending = before.sending, sending[key] == cloud { base[key] = cloud }
            if local[key] == cloud || local[key] == base[key] || preferServer.contains(key) {
                base[key] = cloud
            } else if cloud == base[key] {
                target[key] = local[key]
                writes.append(key)
            } else {
                conflicts.insert(key)
                target[key] = local[key]
            }
        }
        var entries = personal
        for doc in target.values {
            guard doc.valid else { throw Failure.invalid }
            if case .meal(let entry) = doc { entries.append(entry) }
        }
        let scheduled = entries.compactMap(\.scheduled)
        guard Set(entries.map(\.id)).count == entries.count, Set(scheduled).count == scheduled.count
        else { throw Failure.duplicate }

        var next = before
        next.entries = entries.sorted { $0.fedAt > $1.fedAt }
        next.deviceOnly = personal.map(\.id)
        next.confirmed = base
        // A reply can be lost or an edit can win the race with an upload.
        // Retire the outbox flag only after the same document is read back.
        next.pendingFamily = before.pendingFamily?.filter { id in
            let key = id.uuidString
            return target[key] != remote[key]
        }
        // Persist the write intent BEFORE issuing any request. A new edit during
        // an upload changes entries but leaves the in-flight snapshot intact.
        next.sending = writes.isEmpty ? nil : target
        if !hiddenPlan {
            if case .plan(let menu) = target["plan"] {
                if menu != plan?.menu {
                    try write(SavedMenu(petID: petID, menu: menu, shared: true), to: menuURL)
                }
            } else if plan != nil {
                try remove(menuURL)
            }
        }
        if next != before { try write(next, to: url) }
        return Changes(target: target, writes: writes, conflicts: conflicts)
    }
}
