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
    var targetKcal: Double
    var foods: [FeedingFood]
    /// Treats, supplements and other extras stay outside the meal portions.
    var extrasKcal: Double
    var enabled = false
    var snoozeMinutes = 45
    var minutes = [480, 1080]

    init(targetKcal: Double = 0, foods: [FeedingFood] = [], extrasKcal: Double = 0) {
        self.targetKcal = targetKcal
        self.foods = foods
        self.extrasKcal = extrasKcal
    }

    var foodKcal: Double { foods.reduce(0) { $0 + $1.kcal } }
    var totalKcal: Double { foodKcal + extrasKcal }

    var isValid: Bool {
        (1...1440).contains(snoozeMinutes) && (1...4).contains(minutes.count) &&
            minutes == Set(minutes).sorted() &&
            minutes.allSatisfy { (0..<1440).contains($0) } &&
            (50...10_000).contains(targetKcal) && (0...10_000).contains(extrasKcal) &&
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
