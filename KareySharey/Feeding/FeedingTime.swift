import Foundation

/// A draft owns a stable ID, including across retries when only part of a family
/// was saved. The date used to link a reminder is independent of the time fed.
struct FeedingTime: Identifiable, Equatable {
    let pet: ReminderPet
    var id: String { pet.id }
    let name: String
    let menu: FeedingMenu?
    let choices: [Date]
    let due: Date?
    let lastFed: Date?
    let nextMeal: Date?
    let completed: [Date: Date]
    let entryID = UUID()
    let balance: Double?
    let balancedGrams: Double?
    var catchUpAmount: String? {
        guard unit == "g", let grams = balancedGrams, grams.isFinite, grams > 0 else { return nil }
        let value = Self.display(grams)
        guard value != amount, let parsed = FeedingFoodDraft.number(value), parsed > 0 else { return nil }
        return value
    }
    let splitGrams: Double?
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
        lastFed = entries.map(\.fedAt).max()
        let menu = plan?.menu
        self.menu = menu
        let totals = MealProgress(menu: menu, entries: entries, now: now, calendar: calendar,
                                  original: { plan?.originalOccurrence($0) ?? $0 })
        balance = totals.balance
        let adjust = abs(totals.balance ?? 0) >= 0.005
        balancedGrams = adjust ? totals.nextMeal : nil
        splitGrams = adjust && totals.mealsLeft > 1 ? totals.adjustedAverage : nil
        // Wall times use local calendar days, including on DST transitions.
        // Keep the previous day's options for late entries and include early
        // tomorrow when the two-hour window crosses midnight.
        let horizon = now.addingTimeInterval(2 * 3600)
        var times = Set<Date>()
        for offset in -1...1 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: now) else { continue }
            for minute in menu?.minutes ?? [] {
                guard let date = calendar.date(bySettingHour: minute / 60, minute: minute % 60,
                                               second: 0, of: day),
                      calendar.isDate(date, inSameDayAs: day),
                      offset < 1 || date <= horizon else { continue }
                times.insert(date)
            }
        }
        let slots = times.sorted()
        choices = slots
        var logged = [Date: Date]()
        for date in slots {
            let original = plan?.originalOccurrence(date) ?? date
            logged[date] = entries.first { $0.scheduled == original }?.fedAt
        }
        completed = logged
        // Offer one serving per pet, never a backlog of skipped meals. A
        // completed serving also closes older slots for one-tap logging.
        let last = slots.last(where: { $0 <= now })
        let next = slots.first(where: { $0 > now && $0 <= horizon })
        let latestCompleted = logged.keys.max() ?? .distantPast
        let candidates = [last, next].compactMap { $0 }.filter {
            $0 > latestCompleted &&
                (calendar.isDate($0, inSameDayAs: now) || $0 >= now.addingTimeInterval(-12 * 3600))
        }
        let nearest = { (a: Date, b: Date) in abs(a.timeIntervalSince(now)) < abs(b.timeIntervalSince(now)) }
        let suggestion = candidates.min(by: nearest)
        due = suggestion
        // The overview extends beyond the quick-log window, including tomorrow.
        nextMeal = suggestion ?? plan?.slots.compactMap { slot -> Date? in
            for offset in 0...1 {
                guard let day = calendar.date(byAdding: .day, value: offset, to: now),
                      let date = slot.occurrence(on: day, calendar: calendar),
                      date > max(now, latestCompleted), date >= (slot.startsAt ?? .distantPast),
                      !entries.contains(where: { $0.scheduled == (plan?.originalOccurrence(date) ?? date) })
                else { continue }
                return date
            }
            return nil
        }.min()
        let chosen = suggestion ?? slots.min(by: nearest)
        scheduled = chosen
        included = chosen.flatMap { logged[$0] } == nil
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

/// A home tap only commits the exact occurrences and portions that were on
/// screen. Re-reading history excludes remote completions and stale pet plans.
enum QuickFeed {
    static func due(_ rows: [FeedingTime]) -> [FeedingTime] {
        rows.filter { $0.included && !$0.saved && $0.due != nil && $0.scheduled == $0.due }
    }

    // Validate one named pet without requiring another pet to be ready or due.
    static func single(_ shown: FeedingTime, catchUp: Bool, current: [FeedingTime], at time: Date) -> FeedingTime? {
        let matching = current.filter { $0.pet == shown.pet }
        guard matching.count == 1, let fresh = matching.first,
              var result = checked([shown], current: matching, at: time)?.first else { return nil }
        if catchUp {
            guard let amount = shown.catchUpAmount, amount == fresh.catchUpAmount,
                  shown.balance == fresh.balance else { return nil }
            result.amount = amount
        }
        return result.entry == nil ? nil : result
    }

    static func checked(_ shown: [FeedingTime], current: [FeedingTime], at time: Date) -> [FeedingTime]? {
        let fresh = due(current)
        guard !shown.isEmpty, shown.count == fresh.count,
              Set(shown.map(\.id)).count == shown.count else { return nil }
        var validated = [FeedingTime]()
        for var row in shown {
            guard let actual = fresh.first(where: { $0.pet == row.pet }),
                  row.name == actual.name, row.menu == actual.menu, row.scheduled == actual.scheduled,
                  row.amount == actual.amount, row.unit == actual.unit else { return nil }
            row.fedAt = time
            guard row.entry != nil else { return nil }
            validated.append(row)
        }
        return validated
    }
}
