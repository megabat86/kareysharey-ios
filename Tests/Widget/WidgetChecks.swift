import Foundation

@main
struct WidgetChecks {
    static func main() throws {
        for route in CareRoute.allCases { precondition(CareRoute(link: route.url) == route) }
        for value in ["kareysharey://log/meal", "kareysharey://review/meal?amount=20",
                      "https://review/meal", "kareysharey://review/meds#confirm", "kareysharey://review/meds/"] {
            precondition(CareRoute(link: URL(string: value)!) == nil)
        }
        let now = Date()
        func medication(_ id: String, _ offset: TimeInterval, paused: Bool = false) -> Medication {
            Medication(id: id, name: "Medicine " + id, strength: "", presentation: "tablet",
                       perDose: nil, intervalHours: 8, asNeeded: false, lastDose: nil,
                       nextDue: now.addingTimeInterval(offset), paused: paused)
        }
        let actual = now.addingTimeInterval(-3600)
        let pet = Pet(id: "private-id", name: "Example", slug: "hidden-slug")
        let doses = [Dose(id: "private-stale", medicationID: "5", name: "Old", givenAt: actual, loggedAt: now),
                     Dose(id: "private-row", medicationID: "4", name: "Medicine 4", givenAt: actual, loggedAt: now)]
        let snapshot = UpcomingSnapshot(pet: pet, medications: [medication("1",60), medication("2",90),
            medication("3",60,paused:true), medication("4",-100), medication("5",-4000), medication("6",100)],
            doses: doses, appointments: [], fetchedAt: now)
        let rows = CareSnapshot.medicationRows(snapshot, now: now, pending: ["1"], failed: ["2"],
                                               snoozed: ["6":now.addingTimeInterval(120)])
        precondition(rows.map(\.title) == ["Medicine 4", "Medicine 6"])
        precondition(rows.first?.last == actual && rows.last?.last == nil && rows.last?.detail == "Snoozed")
        let meal = CareRow(pet: "Second", title: "60 g", due: now, last: actual)
        let saved = CareSnapshot(updated: now, meds: CareSnapshot.ordered(rows.reversed()), meals: [meal])
        precondition(saved.rows(.meds) == rows && saved.rows(.meal) == [meal])
        precondition(saved.valid(at: now) && !saved.valid(at: now.addingTimeInterval(86400)))
        let data = try JSONEncoder().encode(saved)
        let copy = try JSONDecoder().decode(CareSnapshot.self, from: data)
        precondition(copy == saved)
        let text = String(decoding: data, as: UTF8.self)
        precondition(!text.contains("private-") && !text.contains(pet.slug))
        print("Widget routes, scope, pending/failed doses, order, last given, snooze, stale data and cache passed")
    }
}
