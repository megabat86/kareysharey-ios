import Foundation

@main
struct HomeChecks {
    static func main() throws {
        func make(_ id: Int, _ type: String, _ title: String, _ clinic: String = "@Home", _ vet: String = "",
                  document: Bool = false) throws -> PetRecord {
            var row: [String: Any] = ["id": id, "type": type, "title": title, "clinic": clinic, "vet": vet]
            if document { row["fileKey"] = "visit.pdf" }
            return try PetRecord(row, ownerID: "sample")
        }
        let records = try [
            make(1,"Rx","Self-administered — Example tablet · 5 mg"),
            make(2,"Preventative Care","Self-administered preventative — Example chew"),
            make(3,"ER","Emergency visit","Emergency hospital",document: true),
            make(4,"Rx","Self-administered — Example tablet","Veterinary clinic"),
            make(5,"Weigh In","Self-performed weighing"),
            make(6,"Vaccine","Manually logged — Vaccine"),
            make(7,"Rx","Prescription refill"),
            make(8,"Rx","Self-administered — Example tablet","@Home","Example vet"),
            make(9,"ER","Self-administered — Example tablet"),
            make(10,"Preventative Care","Self-administered preventative (home)")
        ]
        var filters = RecordFilters()
        let hidden = filters.results(in: records)
        precondition(hidden.homeCount == 3 && hidden.visible.map(\.id) == ["3","4","5","6","7","8","9"])
        filters.showHomeDoses = true
        precondition(filters.results(in: records).visible.map(\.id) == records.map(\.id))
        filters.query = "example chew"
        filters.showHomeDoses = false
        precondition(filters.results(in: records).visible.isEmpty && filters.results(in: records).homeCount == 1)
        filters.showHomeDoses = true
        precondition(filters.results(in: records).visible.map(\.id) == ["2"])
        filters.query = ""
        filters.category = "Rx"
        precondition(filters.results(in: records).visible.map(\.id) == ["1","4","7","8"])
        filters.category = ""
        filters.filesOnly = true
        precondition(filters.results(in: records).visible.map(\.id) == ["3"])
        print("Records passed default filter, restore, search, type, document, visit and @Home checks")
        func photo(_ id: Int, _ date: String, _ heart: Bool = false) -> FactoryPhoto {
            var r = [Any](repeating: "", count: 28)
            r[0] = id; r[1] = "t/01/test.jpg"; r[2] = date; r[7] = heart ? 1 : 0
            return FactoryPhoto(r)!
        }
        let cal = Calendar(identifier: .gregorian)
        let today = cal.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 12))!
        let photos = [photo(1,"2021-12-17"), photo(2,"2022-12-16",true), photo(3,"2026-12-17"), photo(4,"2022-12-17",true)]
        func pick(_ pool: [FactoryPhoto], _ pin: Int = 0) -> Int? {
            HomeMemory.pick(from: pool, pinned: pin, today: today, calendar: cal)?.id
        }
        precondition(pick(photos) == 4 && pick(photos,3) == 3)
        precondition(pick(Array(photos.prefix(3))) == 1 && pick(Array(photos[1...2])) == 2)
        precondition(pick(photos,99) == nil && pick([]) == nil)
        precondition(HomeMemory.key(for:"first") != HomeMemory.key(for:"second"))
        print("Home passed date, favorites, pin, unlinked photo, empty archive and pet isolation checks")
    }
}
