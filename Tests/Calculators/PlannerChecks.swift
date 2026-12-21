// swiftc KareySharey/Feeding/{FeedingMenu,PlannerImport}.swift Tests/Calculators/PlannerChecks.swift -o /tmp/planner && /tmp/planner
import Foundation

@main
struct PlannerChecks {
    static func main() throws {
        let row = #"{"name":"Mix","grams":150,"kcal":547.4,"gramsPerCup":94}"#
        let other = #"{"name":"Wet food","grams":80,"kcal":130,"gramsPerCup":null}"#
        func read(_ rows: String) -> FeedingMenu? {
            PlannerImport.menu(from: """
                {"targetKcal":750,"extrasKcal":60,"foods":[\(rows)],"enabled":true,"minutes":[123],"pet":"other"}
                """)
        }
        guard let menu = read("\(row),\(other)") else { fatalError("Missing imported plan") }
        precondition(!menu.enabled && menu.minutes == FeedingMenu().minutes)
        precondition(menu.targetKcal == 750 && menu.extrasKcal == 60 && menu.totalKcal == 737.4)
        precondition(menu.foods.map(\.name) == ["Mix", "Wet food"])
        precondition(menu.foods[0].gramsPerCup == 94 && menu.foods[1].gramsPerCup == nil)
        precondition(menu.portions[0].amount == 75 && menu.portions[0].unit == "g")
        precondition(read("") == nil)
        precondition(read(Array(repeating: row, count: 41).joined(separator: ",")) == nil)
        for (from, to) in [("150", "null"), ("150", "0"), ("547.4", "-1"), ("94", "0"),
                           ("Mix", " "), ("Mix", String(repeating: "x", count: 121))] {
            precondition(read(row.replacingOccurrences(of: from, with: to)) == nil)
        }
        precondition(PlannerImport.menu(from: String(repeating: "a", count: 32769)) == nil)
        print("Passed planner import, daily totals, serving units, invalid rows and schedule isolation")
    }
}
