import Foundation

/// Like the planner's food rows, amount and kcal are totals for the whole day.
struct FeedingFood: Codable, Equatable, Identifiable {
    let id: UUID
    var name: String
    var amount: Double
    var unit: String
    var kcal: Double
    var gramsPerCup: Double?

    init(name: String, amount: Double, unit: String, kcal: Double,
         gramsPerCup: Double? = nil, id: UUID = UUID()) {
        self.id = id
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.amount = amount
        self.unit = unit.trimmingCharacters(in: .whitespacesAndNewlines)
        self.kcal = kcal
        self.gramsPerCup = gramsPerCup
    }

    var isValid: Bool {
        func label(_ value: String, limit: Int) -> Bool {
            !value.isEmpty && value.utf16.count <= limit &&
                value == value.trimmingCharacters(in: .whitespacesAndNewlines) &&
                value.rangeOfCharacter(from: .controlCharacters) == nil
        }
        return label(name, limit: 120) && label(unit, limit: 32) &&
            amount.isFinite && amount > 0 && amount <= 1_000_000 &&
            kcal.isFinite && kcal > 0 && kcal <= 10_000 &&
            (kcal / amount).isFinite && gramsPerCup.map { $0.isFinite && $0 > 0 } != false
    }

    /// US volume measures. Weight requires this food's own density.
    func converted(to newUnit: String) -> FeedingFood? {
        guard isValid else { return nil }
        if unit == newUnit { return self }
        func perCup(_ label: String) -> Double? {
            switch label {
            case "cups": return 1
            case "tbsp": return 16
            case "g": return gramsPerCup
            default: return nil
            }
        }
        guard let from = perCup(unit), let to = perCup(newUnit) else { return nil }
        var result = self
        result.amount = amount / from * to
        result.unit = newUnit
        return result.isValid ? result : nil
    }
}

struct FeedingMenu: Codable, Equatable {
    /// A missing portion denotes the original food planner. An empty portion
    /// means the owner wants meal times without any default measurements.
    struct SimplePortion: Codable, Equatable {
        var grams: Double?
        var kcal: Double?

        static func draft(grams: String, calories: String) -> SimplePortion? {
            let weight = FeedingFoodDraft.number(grams)
            let energy = FeedingFoodDraft.number(calories)
            guard grams.isEmpty || weight != nil, calories.isEmpty || energy != nil else { return nil }
            return SimplePortion(grams: weight, kcal: energy)
        }

        func isValid(meals: Int) -> Bool {
            grams.map { $0.isFinite && $0 > 0 && $0 <= 1_000_000 } != false &&
                kcal.map { $0.isFinite && $0 > 0 && $0 * Double(meals) <= 10_000 } != false
        }
    }
    // A new default must not turn a correctly measured earlier meal into a deficit.
    struct PriorPortion: Codable, Equatable {
        let until: Date
        let grams: Double
    }
    private(set) var priorPortions: [PriorPortion]?

    mutating func carryPortions(from old: FeedingMenu?, at now: Date, hasMeals: Bool) {
        priorPortions = old?.priorPortions
        guard hasMeals, let before = old?.plannedGrams, before != plannedGrams else { return }
        var history = priorPortions ?? []
        history.append(PriorPortion(until: now, grams: before))
        priorPortions = history
    }

    var simple: SimplePortion?
    var targetKcal: Double
    var foods: [FeedingFood]
    /// Treats, supplements and other extras stay outside the meal portions.
    var extrasKcal: Double
    var enabled = false
    var snoozeMinutes = 45
    var minutes = [480, 1080]

    init(targetKcal: Double = 0, foods: [FeedingFood] = [], extrasKcal: Double = 0,
         simple: SimplePortion? = nil) {
        self.simple = simple
        self.targetKcal = targetKcal
        self.foods = foods
        self.extrasKcal = extrasKcal
    }

    var isSimple: Bool { simple != nil }

    var foodKcal: Double {
        if let simple { return (simple.kcal ?? 0) * Double(minutes.count) }
        return foods.reduce(0) { $0 + $1.kcal }
    }
    var totalKcal: Double { foodKcal + extrasKcal }

    var plannedKcal: Double? {
        guard isValid else { return nil }
        if let simple { return simple.kcal }
        return foodKcal / Double(minutes.count)
    }

    var plannedGrams: Double? {
        guard isValid else { return nil }
        if let simple { return simple.grams }
        // A partial sum would understate the serving for a mixed menu.
        var grams = 0.0
        for food in foods {
            guard let converted = food.converted(to: "g") else { return nil }
            grams += converted.amount
        }
        return grams / Double(minutes.count)
    }

    var isValid: Bool {
        guard priorPortions?.allSatisfy({ $0.grams.isFinite && $0.grams > 0 &&
            $0.until.timeIntervalSinceReferenceDate.isFinite }) != false else { return false }
        guard (1...1440).contains(snoozeMinutes), (1...4).contains(minutes.count),
              minutes == Set(minutes).sorted(),
              minutes.allSatisfy({ (0..<1440).contains($0) }) else { return false }
        if let simple {
            return foods.isEmpty && targetKcal == 0 && extrasKcal == 0 && simple.isValid(meals: minutes.count)
        }
        return (50...10_000).contains(targetKcal) && (0...10_000).contains(extrasKcal) &&
            (1...40).contains(foods.count) && Set(foods.map(\.id)).count == foods.count &&
            foods.allSatisfy(\.isValid) && totalKcal.isFinite && totalKcal <= 10_000
    }

    var portions: [FeedingFood] {
        guard isValid else { return [] }
        return foods.map { food in
            var portion = food
            portion.amount /= Double(minutes.count)
            portion.kcal /= Double(minutes.count)
            return portion
        }
    }
}

/// Only completed fields can reach the stored plan. A unit change either converts
/// both amount and kcal/unit, or asks for both anew. Never reinterpret a number.
struct FeedingFoodDraft: Identifiable {
    private static let standardUnits = ["g", "cups", "tbsp"]
    private let source: FeedingFood?
    let id: UUID
    var name: String
    var amount: String
    private(set) var custom: Bool
    var unit: String
    var kcalPerUnit: String
    var gramsPerCup: String

    init(_ food: FeedingFood? = nil) {
        source = food
        custom = !Self.standardUnits.contains(food?.unit ?? "g")
        id = food?.id ?? UUID()
        name = food?.name ?? ""
        amount = food.map { Self.editable($0.amount) } ?? ""
        unit = food?.unit ?? "g"
        kcalPerUnit = food.map { Self.editable($0.kcal / $0.amount) } ?? ""
        gramsPerCup = food?.gramsPerCup.map(Self.display) ?? ""
    }

    private static func editable(_ number: Double) -> String {
        number.formatted(.number.grouping(.never).precision(.significantDigits(1...8)))
    }

    static func display(_ number: Double) -> String {
        let text = NSDecimalNumber(string: String(number), locale: Locale(identifier: "en_US_POSIX")).stringValue
        return text.replacingOccurrences(of: ".", with: Locale.current.decimalSeparator ?? ".")
    }

    static func number(_ text: String) -> Double? {
        let raw = text.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: Locale.current.decimalSeparator ?? ".", with: ".")
        guard raw.range(of: #"^([0-9]+(\.[0-9]+)?|\.[0-9]+)$"#, options: .regularExpression) != nil,
              raw.rangeOfCharacter(from: .controlCharacters) == nil,
              let value = Double(raw), value.isFinite else { return nil }
        return value
    }

    var food: FeedingFood? {
        guard var quantity = Self.number(amount), var energy = Self.number(kcalPerUnit) else { return nil }
        let density = Self.number(gramsPerCup)
        guard gramsPerCup.isEmpty || density != nil else { return nil }
        // The planner rounds its displayed grams separately from kcal. Preserve
        // the original values when the user only edits the schedule or unit.
        var calories = quantity * energy
        if let source, source.unit == unit {
            let originalAmount = amount == Self.editable(source.amount)
            let originalRate = kcalPerUnit == Self.editable(source.kcal / source.amount)
            if originalAmount { quantity = source.amount }
            if originalRate { energy = source.kcal / source.amount }
            calories = originalAmount && originalRate ? source.kcal : quantity * energy
        }
        let result = FeedingFood(name: name, amount: quantity, unit: unit, kcal: calories,
                                 gramsPerCup: density, id: id)
        return result.isValid ? result : nil
    }

    mutating func changeUnit(to label: String) {
        guard unit != label || custom else { return }
        if let converted = food?.converted(to: label) {
            self = FeedingFoodDraft(converted)
        } else {
            custom = label.isEmpty
            gramsPerCup = ""
            amount = ""
            kcalPerUnit = ""
            unit = label
        }
    }
}

extension FeedingFoodDraft {
    /// Keep label precision even when the editable rate was rounded for display.
    func portion(for calories: Double) -> FeedingFood? {
        guard calories.isFinite, calories > 0, var rate = Self.number(kcalPerUnit), rate > 0 else { return nil }
        if let source, source.unit == unit, kcalPerUnit == Self.editable(source.kcal / source.amount) {
            rate = source.kcal / source.amount
        }
        let density = Self.number(gramsPerCup)
        guard gramsPerCup.isEmpty || density != nil else { return nil }
        let food = FeedingFood(name: name, amount: calories / rate, unit: unit, kcal: calories,
                               gramsPerCup: density, id: id)
        return food.isValid ? food : nil
    }

    var share: Double { source?.kcal ?? 1 }

    static func daily(_ drafts: [Self], target: Double, extras: Double,
                      shares: [UUID: Double]) -> [FeedingFood]? {
        guard !drafts.isEmpty, (50...10_000).contains(target), extras >= 0, extras < target else { return nil }
        let weights = drafts.map { shares[$0.id] ?? $0.share }
        let total = weights.reduce(0, +)
        guard total.isFinite, weights.allSatisfy({ $0 > 0 }) else { return nil }
        let available = target - extras
        var result = [FeedingFood]()
        var used = 0.0
        for (index, draft) in drafts.enumerated() {
            let kcal = index == drafts.count - 1 ? available - used : available * (weights[index] / total)
            guard let item = draft.portion(for: kcal) else { return nil }
            result.append(item)
            used += kcal
        }
        return result
    }
}
