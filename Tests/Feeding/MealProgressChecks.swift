import Foundation

@main
struct MealProgressChecks {
    static func main() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            calendar.date(from: DateComponents(year: 2027, month: 1, day: day, hour: hour, minute: minute))!
        }
        var menu = FeedingMenu(simple: .init(grams: 56.25, kcal: nil))
        menu.minutes = [480, 720, 1020, 1380]
        func meal(_ slot: Date?, _ at: Date, _ grams: Double?) -> MealEntry {
            MealEntry(scheduled: slot, fedAt: at, grams: grams, kcal: nil, note: "")
        }
        let late = meal(date(1,23), date(2,1,30), 56.25)
        let first = meal(date(2,8), date(2,8,5), 76.25)
        let now = date(2,9)
        func progress(_ entries: [MealEntry]) -> MealProgress {
            .init(menu: menu, entries: entries, now: now, calendar: calendar)
        }
        let start = progress([late])
        precondition(start.day.grams == 0 && start.goal == 225 && start.mealsLeft == 4)
        precondition(start.rolling.grams == 56.25 && start.crossMidnight)
        precondition(!start.missedSlots.contains(date(1,23)) && start.missedSlots.contains(date(2,8)))
        let after = progress([late,first])
        precondition(after.day.grams == 76.25 && after.remaining == 148.75 && after.mealsLeft == 3)
        precondition(abs(after.perMeal! - 49.5833333333) < 0.00001 && after.rolling.grams == 132.5)
        precondition(after.nextMeal == 36.25 && after.balance == -20 && after.adjustedAverage == after.perMeal)
        let short = progress([meal(date(2,8),now,36.25)])
        precondition(short.nextMeal == 76.25 && short.balance == 20)
        let yesterday = meal(date(1,23), date(1,23), 76.25)
        let early = meal(date(2,8),date(2,7),36.25)
        let carry = progress([yesterday])
        precondition(carry.remaining == 225 && carry.adjustedAverage == 51.25 && carry.nextMeal == 36.25)
        let even = progress([yesterday,early])
        precondition(even.balance == 0 && even.adjustedAverage == 56.25 && even.nextMeal == 56.25)
        let aged = MealProgress(menu: menu, entries: [yesterday, early], now: date(3,6), calendar: calendar)
        precondition(aged.balance == 0 && aged.rolling.count == 1)
        let earlyNight = meal(date(2,0), date(1,23,40), 52)
        let night = MealProgress(menu: menu, entries: [earlyNight], now: date(1,23,50), calendar: calendar)
        precondition(night.day.count == 0 && night.rolling.grams == 52 && night.crossMidnight)
        let extra = meal(nil, now, 10)
        let withExtra = progress([first, extra])
        precondition(withExtra.remaining == 138.75 && withExtra.mealsLeft == 3 && withExtra.perMeal == 46.25)
        let unknown = progress([first, meal(nil,now,nil)])
        precondition(unknown.remaining == nil && unknown.perMeal == nil && !unknown.rolling.complete && unknown.nextMeal == nil)
        let over = progress([first,meal(nil,now,151)])
        precondition(over.remaining == 0 && over.perMeal == 0 && over.day.grams == 227.25 && over.nextMeal == nil)
        let done = progress(menu.minutes.map { meal(date(2,$0/60),now,45) })
        precondition(done.mealsLeft == 0 && done.perMeal == nil && done.remaining == 45)
        let moved = MealProgress(menu: menu, entries: [meal(date(2,7),now,22)], now: now,
                                 calendar: calendar, original: { $0 == date(2,8) ? date(2,7) : $0 })
        precondition(moved.mealsLeft == 3 && !moved.missedSlots.contains(date(2,8)))
        for hour in [now, Date(timeIntervalSince1970: 1805011200), Date(timeIntervalSince1970: 1825581600)] {
            let edge = hour.addingTimeInterval(-30*3600)
            let boundary = MealProgress(menu: nil, entries: [meal(nil,edge,5),meal(nil,edge.addingTimeInterval(1),6),
                meal(nil,hour,7),meal(nil,hour.addingTimeInterval(1),8)], now: hour, calendar: calendar)
            precondition(boundary.rolling.grams == 13 && boundary.rolling.count == 2 && boundary.remaining == nil)
        }
        print("Meal progress passed: 225 g plan, remaining portions, extras, unknown weights, moving slots and 30 elapsed hours.")
    }
}
