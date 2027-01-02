import Foundation

/// A draft owns a stable ID, including across retries when only part of a family
/// was saved. The date used to link a reminder is independent of the time fed.
struct FeedingTime: Identifiable, Equatable {
    let pet: ReminderPet
    var id: String { pet.id }
    let name: String
    let menu: FeedingMenu?
    let choices: [Date]
    let completed: [Date: Date]
    let entryID = UUID()
    var scheduled: Date?
    var fedAt: Date
    var included: Bool
    var amount: String
    var unit: String
    var extra = ""
    var extraGrams = ""
    var extraKcal = ""
    var saved = false
    var failure: String?

    init(pet: ReminderPet, name: String, plan: MealPlan?, entries: [MealEntry],
         now: Date = Date(), calendar: Calendar = .current) {
        self.pet = pet
        self.name = name
        let menu = plan?.menu
        self.menu = menu
        let slots = (menu?.minutes ?? []).compactMap { minute -> Date? in
            guard let date = calendar.date(bySettingHour: minute / 60, minute: minute % 60,
                                           second: 0, of: now),
                  calendar.isDate(date, inSameDayAs: now) else { return nil }
            return date
        }
        choices = slots
        var logged = [Date: Date]()
        for date in slots {
            let original = plan?.originalOccurrence(date) ?? date
            logged[date] = entries.first { $0.scheduled == original }?.fedAt
        }
        completed = logged
        // Never advance to the next feeding just because this one was already logged.
        let nearest = slots.min { abs($0.timeIntervalSince(now)) < abs($1.timeIntervalSince(now)) }
        scheduled = nearest
        included = nearest.flatMap { logged[$0] } == nil
        fedAt = now
        let portion = menu?.portions.count == 1 ? menu?.portions.first : nil
        unit = menu?.plannedGrams != nil ? "g" : (portion?.unit ?? (menu?.plannedKcal == nil ? "g" : "kcal"))
        amount = (menu?.plannedGrams ?? portion?.amount ?? menu?.plannedKcal).map(Self.display) ?? ""
    }

    var units: [String] {
        var result = ["g", "kcal"]
        if let portions = menu?.portions, portions.count == 1, let label = portions.first?.unit,
           !result.contains(label) { result.append(label) }
        return result
    }

    private static func display(_ value: Double) -> String {
        value.formatted(.number.grouping(.never).precision(.significantDigits(1...6)))
    }

    mutating func changeUnit(_ new: String) {
        guard new != unit else { return }
        unit = new
        amount = planned.map(Self.display) ?? ""
    }

    private var planned: Double? {
        if unit == "g" { return menu?.plannedGrams }
        if unit == "kcal" { return menu?.plannedKcal }
        return menu?.portions.first(where: { $0.unit == unit })?.amount
    }

    var entry: MealEntry? {
        guard included, !saved, units.contains(unit), fedAt <= Date(),
              scheduled.map({ choices.contains($0) && completed[$0] == nil }) ?? true,
              let parsed = FeedingFoodDraft.number(amount) else { return nil }
        let base = planned
        // Formatting a fractional planned portion for the screen must not round the stored amount.
        let value = base.flatMap { Self.display($0) == amount ? $0 : nil } ?? parsed
        let grams = unit == "g" ? value : nil
        var energy: Double?
        if unit == "kcal" { energy = value }
        else if let base, base > 0, let kcal = menu?.plannedKcal {
            energy = value == base ? kcal : kcal * (value / base)
        }
        let moreGrams = FeedingFoodDraft.number(extraGrams)
        let moreKcal = FeedingFoodDraft.number(extraKcal)
        guard extraGrams.isEmpty || moreGrams != nil, extraKcal.isEmpty || moreKcal != nil else { return nil }
        let details = extra.trimmingCharacters(in: .whitespacesAndNewlines)
        var notes = [String]()
        if !["g", "kcal"].contains(unit) || moreGrams != nil || moreKcal != nil {
            notes.append("Meal · " + Self.display(value) + " " + unit)
        }
        if !details.isEmpty || moreGrams != nil || moreKcal != nil {
            var items = [details.isEmpty ? "Extra" : details]
            if let moreGrams { items.append(Self.display(moreGrams) + " g") }
            if let moreKcal { items.append(Self.display(moreKcal) + " kcal") }
            notes.append(items.joined(separator: " · "))
        }
        // Never count an unmeasured main serving as zero when only the extra has a weight.
        let result = MealEntry(id: entryID, scheduled: scheduled, fedAt: fedAt,
                               grams: grams.map { $0 + (moreGrams ?? 0) },
                               kcal: energy.map { $0 + (moreKcal ?? 0) },
                               note: notes.joined(separator: "\n"))
        return result.valid ? result : nil
    }
}
