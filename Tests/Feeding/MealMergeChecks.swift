import Foundation

/// Synthetic independent device roots. Reopening the store before each operation
/// makes every assertion exercise the state that survives an app restart.
@main
enum MealMergeChecks {
    private struct LegacyHistory: Encodable { let petID: String; let entries: [MealEntry] }
    private struct LegacyMenu: Encodable { let petID: String; let menu: FeedingMenu }

    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        func device(_ name: String, pet: String = "pet") throws -> MealHistory {
            try MealHistory(petID: pet, root: root.appendingPathComponent(name))
        }
        func check(_ test: @autoclosure () throws -> Bool, line: UInt = #line) throws {
            let result = try test()
            precondition(result, "Failed meal merge check at line \(line)")
        }
        func rejects(_ action: () throws -> Void, line: UInt = #line) {
            do {
                try action()
                preconditionFailure("Expected rejection at line \(line)")
            } catch {}
        }
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        func meal(_ note: String, id: UUID = UUID(), scheduled: Date? = nil, offset: Double = 0) -> MealEntry {
            MealEntry(id: id, scheduled: scheduled, fedAt: start.addingTimeInterval(offset),
                      grams: 82.5, kcal: nil, note: note)
        }
        let initial = meal("breakfast", scheduled: start)
        let key = initial.id.uuidString
        let edited = meal("half eaten", id: initial.id, scheduled: start, offset: 30)
        let corrected = meal("finished", id: initial.id, scheduled: start, offset: 60)
        let v1: MealDocuments = [key: .meal(initial)]
        let v2: MealDocuments = [key: .meal(edited)]
        let v3: MealDocuments = [key: .meal(corrected)]
        let menu = FeedingMenu(simple: .init(grams: 85, kcal: 140))

        // Reproduce exactly the old JSON formats, with neither sync metadata nor a sharing flag.
        let legacy = try device("legacy")
        try legacy.save(initial, replacing: nil)
        try legacy.saveMenu(menu)
        let dir = root.appendingPathComponent("legacy").appendingPathComponent("MealHistory")
        let files = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        try check(files.count == 2)
        for file in files {
            if file.lastPathComponent.hasSuffix(".menu.json") {
                try JSONEncoder().encode(LegacyMenu(petID: "pet", menu: menu)).write(to: file)
            } else {
                try JSONEncoder().encode(LegacyHistory(petID: "pet", entries: [initial])).write(to: file)
            }
        }
        try check(device("legacy").needsImport())
        let untouched = try device("legacy").reconcile([:])
        try check(untouched.writes.isEmpty && untouched.target.isEmpty)
        try check(device("legacy").load() == [initial])
        try check(device("legacy").loadMenu() == menu)
        let snack = meal("snack", offset: 3600)
        let snackKey = snack.id.uuidString
        let onlySnack: MealDocuments = [snackKey: .meal(snack)]
        try device("legacy").save(snack, replacing: nil)
        let newOnly = try device("legacy").reconcile([:])
        try check(newOnly.target == onlySnack && newOnly.writes == [snackKey])
        try check(device("legacy").reconcile(onlySnack).writes.isEmpty)
        try check(device("legacy").needsImport())
        try device("legacy").includeEarlierMeals()
        let imported = try device("legacy").reconcile(onlySnack)
        try check(Set(imported.writes) == [key, "plan"])
        try check(imported.target == [key: .meal(initial), snackKey: .meal(snack), "plan": .plan(menu)])
        try check(!device("legacy").needsImport())
        try check(device("legacy").reconcile(imported.target).writes.isEmpty)
        print("Passed device-only migration, independent new logging and explicit import")

        // Each response can be lost either before the remote commits or just after it.
        try device("restart").save(initial, replacing: nil)
        let create = try device("restart").reconcile([:])
        try check(create.writes == [key] && create.target == v1)
        try check(device("restart").reconcile([:]).writes == [key])
        try check(device("restart").reconcile(v1).writes.isEmpty)
        try device("restart").save(edited, replacing: initial)
        let edit = try device("restart").reconcile(v1)
        try check(edit.writes == [key] && edit.target == v2)
        try check(device("restart").reconcile(v1).writes == [key])
        try check(device("restart").reconcile(v2).writes.isEmpty)
        try device("restart").delete(edited)
        let deleted = try device("restart").reconcile(v2)
        try check(deleted.writes == [key] && deleted.target.isEmpty)
        try check(device("restart").reconcile(v2).writes == [key])
        try check(device("restart").reconcile([:]).writes.isEmpty)
        try check(device("restart").load().isEmpty)
        print("Passed ambiguous creation, edit and deletion across restarts")

        // An earlier request reached the server while a newer local action was pending.
        try device("inflight").save(initial, replacing: nil)
        _ = try device("inflight").reconcile([:])
        try device("inflight").save(edited, replacing: initial)
        let afterCreate = try device("inflight").reconcile(v1)
        try check(afterCreate.writes == [key] && afterCreate.target == v2 && afterCreate.conflicts.isEmpty)
        try device("inflight").save(corrected, replacing: edited)
        let afterEdit = try device("inflight").reconcile(v2)
        try check(afterEdit.writes == [key] && afterEdit.target == v3 && afterEdit.conflicts.isEmpty)
        try device("inflight").delete(corrected)
        let afterDelete = try device("inflight").reconcile(v3)
        try check(afterDelete.writes == [key] && afterDelete.target.isEmpty && afterDelete.conflicts.isEmpty)
        try check(device("inflight").reconcile([:]).writes.isEmpty)
        print("Passed edits and deletion made while prior requests were in flight")

        // Two devices converge on the same snapshot. Reject both stale sheet
        // actions and stale server edits without discarding unrelated new meals.
        try device("A").save(initial, replacing: nil)
        let first = try device("A").reconcile([:])
        try check(device("A").reconcile(first.target).writes.isEmpty)
        try check(device("B").reconcile(first.target).writes.isEmpty)
        try check(device("B").load() == [initial])
        try device("A").save(edited, replacing: initial)
        let second = try device("A").reconcile(first.target)
        try check(device("B").reconcile(second.target).writes.isEmpty)
        try check(device("B").load() == [edited])
        rejects { try device("B").save(corrected, replacing: initial) }
        rejects { try device("B").delete(initial) }
        try device("A").save(corrected, replacing: edited)
        let third = try device("A").reconcile(second.target)
        try device("B").save(initial, replacing: edited)
        try device("B").save(snack, replacing: nil)
        let conflict = try device("B").reconcile(third.target)
        try check(conflict.conflicts == [key] && conflict.writes == [snackKey])
        try check(device("B").load() == [snack, initial])
        let combined: MealDocuments = [key: .meal(corrected), snackKey: .meal(snack)]
        try check(device("B").reconcile(combined).conflicts == [key])
        let resolved = try device("B").reconcile(combined, preferServer: [key])
        try check(resolved.conflicts.isEmpty && resolved.writes.isEmpty)
        try check(device("B").load() == [snack, corrected])
        try check(device("A").reconcile(combined).writes.isEmpty)
        try device("A").delete(corrected)
        let removal = try device("A").reconcile(combined)
        try check(removal.target == onlySnack && removal.writes == [key])
        try check(device("B").reconcile(removal.target).writes.isEmpty)
        try check(device("B").load() == [snack])
        print("Passed two-device refresh, stale edits, conflict recovery and remote deletion")

        // An offline edit must not re-create a meal another device deleted.
        // A pending local deletion must not erase a correction from another device.
        _ = try device("opposite").reconcile(v1)
        try device("opposite").save(edited, replacing: initial)
        let missing = try device("opposite").reconcile([:])
        try check(missing.conflicts == [key] && missing.writes.isEmpty)
        try check(device("opposite").load() == [edited])
        _ = try device("opposite").reconcile([:], preferServer: [key])
        try check(device("opposite").load().isEmpty)
        _ = try device("opposite").reconcile(v1)
        try device("opposite").delete(initial)
        let changed = try device("opposite").reconcile(v2)
        try check(changed.conflicts == [key] && changed.writes.isEmpty)
        try check(device("opposite").load().isEmpty)
        _ = try device("opposite").reconcile(v2, preferServer: [key])
        try check(device("opposite").load() == [edited])
        print("Passed remote deletion versus local edit and remote edit versus local deletion")

        // No two meals can occupy a single scheduled slot. Preserve the local
        // copy if a different device logged it under a different UUID.
        let duplicate = meal("same reminder", scheduled: start, offset: 180)
        try device("slot").save(duplicate, replacing: nil)
        rejects { _ = try device("slot").reconcile(v1) }
        try check(device("slot").load() == [duplicate])
        try device("slot").delete(duplicate)
        try check(device("slot").reconcile(v1).writes.isEmpty)
        try check(device("slot").load() == [initial])
        try check(device("slot", pet: "other").load().isEmpty)
        try device("slot", pet: "other").save(edited, replacing: nil)
        try device("slot", pet: "other").saveMenu(menu)
        let sibling = try device("slot", pet: "other").reconcile([:])
        try check(sibling.target == [key: .meal(edited), "plan": .plan(menu)])
        try check(device("slot").reconcile(v1).writes.isEmpty)
        try check(device("slot").load() == [initial])
        try check(device("slot").loadMenu() == nil)
        try device("slot").removeAll()
        try check(device("slot", pet: "other").reconcile(sibling.target).writes.isEmpty)
        try check(device("slot", pet: "other").load() == [edited])
        try check(device("slot", pet: "other").loadMenu() == menu)
        print("Passed scheduled collision recovery and same-UUID pet isolation")
    }
}
