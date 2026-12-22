import Foundation

@main
struct FactoryChecks {
    static func main() async throws {
        let note = "young Pepper sitting on blue sofa, looking up, head tilt, dim light"
        func fixture(_ id: Int, _ text: String) -> FactoryPhoto {
            var row = [Any](repeating: "", count: 28)
            row[0] = id
            row[1] = "t/01/test.jpg"
            row[2] = "2024-06-01"
            row[7] = 1
            row[8] = "example.jpg"
            row[16] = "Home"
            row[21] = "indoors"
            row[22] = "Lounge"
            row[26] = "Owner"
            row[27] = text
            return FactoryPhoto(row)!
        }
        var row = [Any](repeating: "", count: 28)
        row[0] = 91
        row[1] = "t/03/thumb.jpg"
        row[2] = "2026-09-05T17:33"
        row[3] = 6
        row[4] = 4.9
        row[5] = -1
        row[7] = 1
        row[8] = "Camera copy(2).HEIC"
        row[15] = -999
        row[18] = 3024
        row[19] = 4032
        row[21] = "field"
        row[22] = "Park"
        row[23] = "45.12345,-122.12345"
        row[24] = "o/Camera copy(2).HEIC"
        row[25] = 1_712_345
        let source = try JSONSerialization.data(withJSONObject: [row, row])
        let page = Data("const P = ".utf8) + source + Data(";\n".utf8)
        let published = try FactoryArchive.decode(page)
        precondition(published.count == 1)
        let original = published[0]
        precondition(original.displayName == "Camera copy(2).HEIC")
        precondition(original.dimensions == "3024 × 4032 px" && original.byteCount == 1_712_345)
        precondition(original.date == "2026-09-05 17:33" && original.genre == "Portrait")
        precondition(original.ratings["Cute"] == 4.9 && original.ratings["Silly"] == nil)
        precondition(original.coordinates != nil && original.sunElevation == nil)
        precondition(original.browserURL.lastPathComponent == "Camera copy(2).jpg")
        precondition(original.directURL.lastPathComponent == original.filename && original.isStill)
        precondition(original.browserURL.host == FactoryArchive.host.host && original.directURL.query == nil)
        precondition(original.browserURL.path.hasPrefix("/j/") && original.directURL.path.hasPrefix("/o/"))
        row[2] = ""
        row[24] = "o/Original.jpg"
        row[23] = "91.0,0"
        let short = FactoryPhoto(Array(row.prefix(25)))!
        precondition(short.date.isEmpty && short.byteCount == nil && short.coordinates == nil)
        precondition(short.directURL == short.original && short.detail == nil)
        for bad in ["../escape.jpg", "o/../a.jpg", "o/x%2fy", "o/a?key=secret", "o/a#bad", "https://example.org/a.jpg"] {
            row[24] = bad
            let fallback = FactoryPhoto(row)!
            precondition(fallback.original == nil && fallback.directURL == fallback.preview && !fallback.isStill)
        }
        row[24] = "o/Clip.mov"
        precondition(FactoryPhoto(row)?.isStill == false)
        print("Factory metadata, HEIC originals, browser copies, short rows and link validation passed")
        let photo = fixture(1, note)
        precondition(photo.note == note)
        precondition(FactoryCaption.sentence(note, pet: "Pepper") == "A young Pepper sits on the blue sofa, looking up with a slight head tilt.")
        precondition(FactoryCaption.sentence(note, pet: "Other") == nil)
        precondition(FactoryCaption.sentence("no subject", pet: "") == nil)
        for query in ["home owner", "indoors", "sofa", "lounge", "example.jpg", "dim light",
                      "head tilt", "blue couch", "low light", "june favorite", "sits inside", "tilted"] {
            var filter = FactoryFilter()
            filter.query = query
            let hits = await filter.apply(to: [photo])
            precondition(hits.map(\.id) == [1], query)
        }
        var empty = FactoryFilter()
        empty.query = "volcano"
        let noHits = await empty.apply(to: [photo])
        precondition(noHits.isEmpty)
        print("Caption, original notes, metadata, new keywords and negative tests passed")
        // Optional local read-only corpus. Never put the archive or real notes into the repo.
        if CommandLine.arguments.count == 3 {
            let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
            let notes = try JSONDecoder().decode([String].self, from: data)
            let pet = CommandLine.arguments[2]
            let captioned = notes.filter { FactoryCaption.sentence($0, pet: pet) != nil }.count
            let photos = notes.enumerated().map { fixture($0.offset + 1, $0.element) }
            for (photo, original) in zip(photos, notes) {
                precondition(photo.note == original && photo.searchText.contains(original.lowercased()))
            }
            for q in ["dim light", "sofa", "couch", "head tilt", "snow", "napping", "trail", "puppy", "blanket"] {
                var filter = FactoryFilter()
                filter.query = q
                let terms = q.split(separator: " ").map(String.init)
                let original = Set(photos.filter { p in terms.allSatisfy { p.searchText.contains($0) } }.map(\.id))
                let now = Set(await filter.apply(to: photos).map(\.id))
                precondition(original.isSubset(of: now))
                print(q, original.count, now.count)
            }
            print("Original notes preserved", photos.count, "local captions without a model", captioned)
            if let note = notes.first(where: { $0.contains("black leather couch") && $0.contains("head tilt") }) {
                print(FactoryCaption.sentence(note, pet: pet) ?? "No caption")
            }
        }
    }
}
