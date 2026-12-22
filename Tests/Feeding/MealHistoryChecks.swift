import Foundation

@main
enum MealHistoryChecks {
    static func rejects(_ action: () throws -> Void) {
        do {
            try action()
            preconditionFailure("Expected a rejected meal history change")
        } catch {}
    }

    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        func file(_ id: String = "first") throws -> MealHistory {
            try MealHistory(petID: id, root: root)
        }
        rejects { _ = try file("") }
        let a = try file()
        let start = Date().addingTimeInterval(-86_400)
        func meal(_ scheduled: Date?, at offset: Double, grams: Double? = nil, kcal: Double? = nil,
                  note: String = "", id: UUID = UUID()) -> MealEntry {
            MealEntry(id: id, scheduled: scheduled, fedAt: start.addingTimeInterval(offset),
                      grams: grams, kcal: kcal, note: note)
        }
        let late = meal(start, at: 7200, grams: 33.5)
        let early = meal(start.addingTimeInterval(3600), at: 3300, kcal: 105)
        let both = meal(nil, at: 3600, grams: 20, kcal: 80)
        let timeOnly = meal(nil, at: 9000)
        let notes = meal(nil, at: 4000, note: "A few bites")
        for input in [late, early, both, timeOnly, notes] { try a.save(input, replacing: nil) }
        let original = [timeOnly, late, notes, both, early]
        let reloaded = try file().load()
        precondition(reloaded == original)
        let dir = root.appendingPathComponent("MealHistory")
        let files = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        precondition(files.count == 1 && !files[0].lastPathComponent.contains("first"))
        let b = try file("second")
        let blank = try b.load()
        precondition(blank.isEmpty)
        try b.save(early, replacing: nil)
        print("Passed independent portions, actual-time ordering, restart and pet isolation")

        rejects { try a.save(meal(start, at: 8400), replacing: nil) }
        rejects { try a.save(meal(nil, at: 8400, id: late.id), replacing: nil) }
        rejects { try a.save(meal(nil, at: 8400), replacing: late) }
        rejects { try a.save(meal(start, at: 8400, id: early.id), replacing: early) }
        for invalid in [-0.1, Double.infinity, -Double.infinity, Double.nan] {
            rejects { try a.save(meal(nil, at: 350, grams: invalid), replacing: nil) }
            rejects { try a.save(meal(nil, at: 350, kcal: invalid), replacing: nil) }
        }
        rejects { try a.save(meal(nil, at: 100_000), replacing: nil) }
        rejects { try a.save(meal(nil, at: .nan), replacing: nil) }
        rejects { try a.save(meal(Date(timeIntervalSinceReferenceDate: .infinity), at: 350), replacing: nil) }
        let unchanged = try a.load()
        precondition(unchanged == original)
        let edited = meal(start, at: 3100, grams: 42, kcal: 162, id: late.id)
        let changed = try a.save(edited, replacing: late)
        precondition(changed == [timeOnly, notes, both, early, edited])
        rejects { try a.save(late, replacing: late) }
        rejects { try a.delete(late) }
        let removed = try a.delete(edited)
        precondition(removed == [timeOnly, notes, both, early])
        rejects { try a.delete(edited) }
        try a.save(late, replacing: nil)
        let stillIndependent = try b.load()
        precondition(stillIndependent == [early])
        print("Passed invalid values, duplicates, edits, stale actions and deletion")

        let other = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .first { $0 != files[0] }!
        var plan = FeedingMenu(simple: .init(grams: 45, kcal: nil))
        plan.minutes = [400, 700, 980, 1200]
        plan.enabled = true
        try a.saveMenu(plan)
        let restored = try file().loadMenu()
        let noPlan = try b.loadMenu()
        precondition(restored == plan && noPlan == nil)
        let menuFile = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .first { $0.lastPathComponent.hasSuffix(".menu.json") }!
        var invalidPlan = plan
        invalidPlan.minutes = []
        rejects { try a.saveMenu(invalidPlan) }
        let intact = try a.loadMenu()
        precondition(intact == plan)
        let good = try Data(contentsOf: menuFile)
        var invalidObject = try JSONSerialization.jsonObject(with: good) as! [String: Any]
        invalidObject["petID"] = "second"
        try JSONSerialization.data(withJSONObject: invalidObject).write(to: menuFile)
        rejects { _ = try a.loadMenu() }
        invalidObject["petID"] = "first"
        invalidObject["menu"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(invalidPlan))
        try JSONSerialization.data(withJSONObject: invalidObject).write(to: menuFile)
        rejects { _ = try a.loadMenu() }
        try a.saveMenu(nil)
        try a.saveMenu(nil)
        let cleared = try a.loadMenu()
        let retained = try a.load()
        precondition(cleared == nil && retained == original)
        try a.saveMenu(plan)
        try b.saveMenu(plan)
        print("Passed menu recovery, plan validation and independent plan removal")

        // A mismatched or unreadable file must never appear to be a fresh history.
        try Data(contentsOf: other).write(to: files[0])
        rejects { _ = try a.load() }
        let damaged = Data("incomplete".utf8)
        try damaged.write(to: files[0])
        rejects { try a.save(timeOnly, replacing: nil) }
        let preserved = try Data(contentsOf: files[0])
        precondition(preserved == damaged)
        print("Passed wrong-pet and corrupt file protection")

        let independent = try a.loadMenu()
        precondition(independent == plan)
        try a.removeAll()
        try a.removeAll()
        let erasedHistory = try a.load()
        let erasedMenu = try a.loadMenu()
        let otherHistory = try b.load()
        let otherMenu = try b.loadMenu()
        precondition(erasedHistory.isEmpty && erasedMenu == nil)
        precondition(otherHistory == [early] && otherMenu == plan)
        print("Passed pet-specific deletion of both files")
    }
}
