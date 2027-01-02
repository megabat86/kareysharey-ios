// swiftc KareySharey/Feeding/FeedingMenu.swift Tests/Feeding/MenuChecks.swift -o /tmp/menu && /tmp/menu
import Foundation

@main
enum MenuChecks {
    static func main() throws {
        let dry = FeedingFood(name: "Example", amount: 180, unit: "g", kcal: 720, gramsPerCup: 120)
        let wet = FeedingFood(name: "Example", amount: 2, unit: "pouches", kcal: 150)
        var menu = FeedingMenu(targetKcal: 900, foods: [dry, wet], extrasKcal: 30)
        precondition(!FeedingMenu().isValid && menu.isValid && !menu.enabled && menu.snoozeMinutes == 45)
        menu.enabled = true
        for count in 1...4 {
            menu.minutes = Array([0, 480, 960, 1439].prefix(count))
            precondition(menu.isValid && menu.totalKcal == 900)
            let meal = menu.portions
            precondition(meal[0].amount == 180 / Double(count))
            precondition(meal[1].amount == 2 / Double(count) && meal[1].unit == "pouches")
            precondition(meal.reduce(0) { $0 + $1.kcal } == 870 / Double(count))
        }
        menu.snoozeMinutes = 80
        let restored = try JSONDecoder().decode(FeedingMenu.self, from: JSONEncoder().encode(menu))
        precondition(menu == restored)
        precondition(!restored.isSimple && restored.plannedKcal == 217.5 && restored.plannedGrams == nil)
        let cup = FeedingFood(name: "Cup", amount: 1.5, unit: "cups", kcal: 160, gramsPerCup: 80)
        let weighed = FeedingMenu(targetKcal: 900, foods: [dry, cup], extrasKcal: 20)
        precondition(weighed.plannedGrams == 150 && weighed.plannedKcal == 440)
        let portions = menu.portions
        menu.targetKcal = 1100
        precondition(menu.portions == portions && menu.totalKcal == 900)
        print("Passed one through four meals, extras, custom units, target independence and persistence")

        typealias Portion = FeedingMenu.SimplePortion
        for portion in [Portion(), Portion(grams: 52.5), Portion(kcal: 190), Portion(grams: 52.5, kcal: 190)] {
            var basic = FeedingMenu(simple: portion)
            basic.enabled = true
            basic.minutes = [480, 720, 960, 1200]
            precondition(basic.isValid && basic.isSimple && basic.portions.isEmpty)
            precondition(basic.plannedGrams == portion.grams && basic.plannedKcal == portion.kcal)
            if let kcal = portion.kcal { precondition(basic.totalKcal == 4 * kcal) }
            let restoredBasic = try JSONDecoder().decode(FeedingMenu.self, from: JSONEncoder().encode(basic))
            precondition(restoredBasic == basic)
            let weight = portion.grams.map(FeedingFoodDraft.display) ?? ""
            let calories = portion.kcal.map(FeedingFoodDraft.display) ?? ""
            precondition(Portion.draft(grams: weight, calories: calories) == portion)
            basic.minutes = [480, 480]
            precondition(!basic.isValid)
        }
        precondition(Portion.draft(grams: "invalid", calories: "75") == nil)
        precondition(Portion.draft(grams: "12", calories: "1.2.3") == nil)
        precondition(!FeedingMenu(foods: [dry], simple: Portion()).isValid)
        for bad in [0, -1, 1_000_001, Double.infinity, .nan] {
            precondition(!FeedingMenu(simple: Portion(grams: bad)).isValid)
            precondition(!FeedingMenu(simple: Portion(kcal: bad)).isValid)
        }
        precondition(!FeedingMenu(simple: Portion(kcal: 5_001)).isValid)
        print("Passed optional per-meal grams and calories, schedule only, daily limits and legacy plans")

        for times in [[], [480, 480], [-1], [1440], [100, 99], [1, 2, 3, 4, 5]] {
            var invalid = menu
            invalid.minutes = times
            precondition(!invalid.isValid && invalid.portions.isEmpty)
        }
        for minutes in [-1, 0, 1, 1440, 1441] {
            var copy = menu
            copy.snoozeMinutes = minutes
            precondition(copy.isValid == (1...1440).contains(minutes))
        }
        for target in [-1, 0, 49, 10_001, Double.nan, .infinity] {
            precondition(!FeedingMenu(targetKcal: target, foods: [dry]).isValid)
        }
        precondition(!FeedingMenu(targetKcal: 1000, foods: [dry, dry]).isValid)
        precondition(!FeedingMenu(targetKcal: 1000, foods: [dry], extrasKcal: -1).isValid)
        precondition(!FeedingMenu(targetKcal: 1000, foods: [dry], extrasKcal: .nan).isValid)
        for quantity in [-1, 0, .infinity, Double.nan] {
            var bad = dry
            bad.amount = quantity
            precondition(!bad.isValid)
            bad = dry
            bad.kcal = quantity
            precondition(!bad.isValid)
            bad = dry
            bad.gramsPerCup = quantity
            precondition(!bad.isValid)
        }
        print("Passed validation of meal times, snooze range, duplicate identifiers and invalid quantities")

        var draft = FeedingFoodDraft(dry)
        draft.changeUnit(to: "cups")
        precondition(draft.food?.amount == 1.5 && draft.food?.kcal == 720)
        draft.changeUnit(to: "tbsp")
        precondition(draft.food?.amount == 24 && draft.food?.kcal == 720)
        draft.changeUnit(to: "g")
        precondition(draft.food == dry)
        draft.gramsPerCup = ""
        draft.changeUnit(to: "cups")
        precondition(draft.food == nil && draft.amount.isEmpty && draft.kcalPerUnit.isEmpty)
        draft.amount = "2"
        draft.kcalPerUnit = "360"
        draft.changeUnit(to: "tbsp")
        precondition(draft.food?.amount == 32 && draft.food?.kcal == 720)
        draft.changeUnit(to: "")
        precondition(draft.custom && draft.food == nil && draft.kcalPerUnit.isEmpty)
        draft.unit = "scoop"
        draft.amount = "3"
        draft.kcalPerUnit = "240"
        precondition(draft.food?.kcal == 720 && draft.food?.unit == "scoop")
        for raw in ["", " ", "a\nb", String(repeating: "a", count: 33)] {
            draft.unit = raw
            precondition(draft.food == nil)
        }
        for raw in ["", "NaN", "1.2.3", "3e2", "20g", "4\n", "-1"] {
            precondition(FeedingFoodDraft.number(raw) == nil)
        }
        let imported = FeedingFood(name: "Sample", amount: 150, unit: "g", kcal: 547.4, gramsPerCup: 105)
        var copy = FeedingFoodDraft(imported)
        precondition(copy.food == imported)
        copy.changeUnit(to: "cups")
        precondition(copy.food?.kcal == 547.4)
        copy.amount = "2"
        precondition(abs((copy.food?.kcal ?? 0) - 547.4 / 150 * 105 * 2) < 0.000001)
        var label = FeedingFoodDraft()
        label.name = "Food"
        label.gramsPerCup = "100"
        label.kcalPerUnit = "4"
        let daily = FeedingFoodDraft.daily([label], target: 1022, extras: 30, shares: [:])!
        var automatic = FeedingMenu(targetKcal: 1022, foods: daily, extrasKcal: 30)
        automatic.minutes = [480, 720, 960, 1200]
        precondition(automatic.totalKcal == 1022 && automatic.plannedGrams == 62)
        precondition(daily[0].amount == 248 && daily[0].converted(to: "cups")?.amount == 2.48)
        let saved = FeedingFoodDraft(daily[0])
        precondition(FeedingFoodDraft.daily([saved], target: 800, extras: 0, shares: [:])?.first?.amount == 200)
        let allocation = FeedingFoodDraft.daily([saved, FeedingFoodDraft(imported)], target: 900, extras: 0, shares: [saved.id: 3, imported.id: 1])!
        precondition(allocation.map(\.kcal) == [675,225])
        precondition(FeedingFoodDraft.daily([saved], target: 100, extras: 100, shares: [:]) == nil)
        print("Passed target-only calculation, extras, grams, cups, saved values and mixed foods")
        print("Passed US volume conversion, food-specific density, custom units and planner precision")
    }
}
