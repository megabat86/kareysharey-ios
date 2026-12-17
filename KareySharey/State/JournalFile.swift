import Foundation
import CryptoKit

/// This device only. No credentials or medical records in UserDefaults or filenames.
struct JournalFile {
    let petID: String
    private let url: URL

    init(petID: String) throws {
        guard !petID.isEmpty else { throw KareyAPIError.invalidResponse }
        self.petID = petID
        let manager = FileManager.default
        var dir = try manager.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                  appropriateFor: nil, create: true).appendingPathComponent("DoseJournal", isDirectory: true)
        try manager.createDirectory(at: dir, withIntermediateDirectories: true)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try dir.setResourceValues(flags)
        let name = SHA256.hash(data: Data(petID.utf8)).map { String(format: "%02x", $0) }.joined()
        url = dir.appendingPathComponent(name + ".json")
    }

    func load() throws -> DoseJournal {
        guard FileManager.default.fileExists(atPath: url.path) else { return DoseJournal(petID: petID) }
        let record = try JSONDecoder().decode(DoseJournal.self, from: Data(contentsOf: url))
        guard record.petID == petID, record.cached.map({ $0.pet.id == petID }) != false,
              Set(record.entries.map(\.med.id)).count == record.entries.count else {
            throw KareyAPIError.invalidResponse
        }
        return record
    }

    func save(_ journal: DoseJournal) throws {
        guard journal.petID == petID else { throw KareyAPIError.invalidResponse }
        try JSONEncoder().encode(journal).write(to: url, options: [.atomic, .completeFileProtection])
    }

    static func endSession(_ token: String?) {
        guard let petID = token?.components(separatedBy: ".").first,
              let file = try? JournalFile(petID: petID), var journal = try? file.load() else { return }
        journal.cached = nil
        for i in journal.entries.indices { journal.entries[i].held = true }
        if journal.entries.isEmpty {
            try? FileManager.default.removeItem(at: file.url)
        } else {
            try? file.save(journal)
        }
    }
}
