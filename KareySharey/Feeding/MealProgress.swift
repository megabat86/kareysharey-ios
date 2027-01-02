import Foundation

/// A planned day uses the scheduled slot. An extra belongs to the day it was eaten.
/// The rolling history is always elapsed time, even across daylight saving changes.
struct MealProgress {
    struct Total {
        let count: Int
        let measured: Int
        let grams: Double
        var complete: Bool { count == measured && grams.isFinite }

        init(_ entries: [MealEntry]) {
            count = entries.count
            let weights = entries.compactMap(\.grams)
            measured = weights.count
            grams = weights.reduce(0, +)
        }
    }

    let day: Total
    let goal: Double?
    let mealsLeft: Int
    let rolling: Total
    let recent: [MealEntry]
    let missedSlots: [Date]
    let crossMidnight: Bool
    let portion: Double?
    let balance: Double?

    // The owner can take the difference in the next portion OR share it among
    // open slots. These numbers never change the saved portion or the log.
    var nextMeal: Double? {
        guard let portion, let balance, portion + balance > 0 else { return nil }
        return portion + balance
    }

    var adjustedAverage: Double? {
        guard let portion, let balance, mealsLeft > 0 else { return nil }
        return max(0, portion + balance / Double(mealsLeft))
    }

    // Match opposite deviations in order. Once a difference has been made up,
    // expiring just its older half must never produce a second adjustment.
    private static func outstanding(_ entries: [MealEntry], portion: Double, prior: [FeedingMenu.PriorPortion], now: Date) -> Double? {
        let window: TimeInterval = 30 * 3600
        var open = [(time: Date, grams: Double)]()
        for entry in entries.sorted(by: { $0.fedAt < $1.fedAt }) {
            open.removeAll { entry.fedAt.timeIntervalSince($0.time) >= window }
            guard let amount = entry.grams else {
                if now.timeIntervalSince(entry.fedAt) < window { return nil }
                open.removeAll()
                continue
            }
            let target = prior.first(where: { entry.fedAt < $0.until })?.grams ?? portion
            var difference = (entry.scheduled == nil ? 0 : target) - amount
            while let first = open.first, difference * first.grams < 0 {
                let matched = min(abs(first.grams), abs(difference)) * (first.grams > 0 ? 1 : -1)
                difference += matched
                open[0].grams -= matched
                if abs(open[0].grams) < 0.000001 { open.removeFirst() }
            }
            if abs(difference) >= 0.000001 { open.append((entry.fedAt, difference)) }
        }
        let result = open.filter { now.timeIntervalSince($0.time) < window }.reduce(0) { $0 + $1.grams }
        return result.isFinite ? result : nil
    }

    var remaining: Double? {
        guard let goal, day.complete else { return nil }
        return max(0, goal - day.grams)
    }

    var perMeal: Double? {
        guard let remaining, mealsLeft > 0 else { return nil }
        return remaining / Double(mealsLeft)
    }

    init(menu: FeedingMenu?, entries: [MealEntry], now: Date, calendar: Calendar = .current,
         original: (Date) -> Date = { $0 }) {
        let available = entries.filter { $0.fedAt <= now }
        let belongsToday: (Date) -> Bool = { calendar.isDate($0, inSameDayAs: now) }
        let planned = available.filter { belongsToday($0.scheduled ?? $0.fedAt) }
        day = Total(planned)
        crossMidnight = available.contains { belongsToday($0.fedAt) != belongsToday($0.scheduled ?? $0.fedAt) }
        let start = now.addingTimeInterval(-30 * 3600)
        let history = available.filter { $0.fedAt > start }.sorted { $0.fedAt > $1.fedAt }
        recent = history
        rolling = Total(history)

        let times = menu?.minutes ?? []
        portion = menu?.plannedGrams
        balance = portion.flatMap { Self.outstanding(available, portion: $0, prior: menu?.priorPortions ?? [], now: now) }
        goal = portion.map { $0 * Double(times.count) }
        let done = Set(available.compactMap(\.scheduled))
        func openSlots(_ date: Date) -> [Date] {
            times.compactMap { minute in
                guard let slot = calendar.date(bySettingHour: minute / 60, minute: minute % 60,
                                               second: 0, of: date),
                      calendar.isDate(slot, inSameDayAs: date),
                      !done.contains(original(slot)) else { return nil }
                return slot
            }
        }
        mealsLeft = openSlots(now).count
        // These are unlogged times under the current plan. Never infer a missed feeding.
        let days = (-2...0).compactMap { calendar.date(byAdding: .day, value: $0, to: now) }
        missedSlots = days.flatMap(openSlots).filter { $0 > start && $0 <= now }
    }
}
