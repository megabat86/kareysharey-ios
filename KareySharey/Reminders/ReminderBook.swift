import Foundation

/// A slug is a routing hint. The token's pet ID is the primary key.
struct ReminderPet: Codable, Equatable {
    let id: String
    let slug: String

    init(id: String, slug: String) {
        self.id = id
        self.slug = slug
    }

    init?(token: String?, slug: String?) {
        guard let token, let slug, !slug.isEmpty, let dot = token.firstIndex(of: "."),
              dot != token.startIndex, token.index(after: dot) != token.endIndex else { return nil }
        self.id = String(token[..<dot])
        self.slug = slug
    }

    func matches(_ pet: Pet) -> Bool { pet.id == id && pet.slug == slug }
}

extension ReminderPlan {
    var pet: ReminderPet { ReminderPet(id: petID, slug: slug) }
}

struct MealPlan: Codable, Equatable {
    struct Slot: Codable, Equatable {
        let minute: Int
        let requestID: String
        var later: Later?
        var startsAt: Date?

        /// A dated request carries the original occurrence across midnight.
        func datedID(_ due: Date, primary: Bool = false) -> String {
            requestID + (primary ? ".at." : ".after.") + String(Int(due.timeIntervalSince1970))
        }

        func scheduled(for id: String, delivered: Date) -> Date? {
            if id == requestID { return occurrence(on: delivered) }
            if let later, later.requestID == id { return occurrence(on: later.occurrence) }
            guard id.hasPrefix(requestID + "."), let tail = id.split(separator: ".").last,
                  let stamp = Int(tail), (0...32_503_680_000).contains(stamp) else { return nil }
            let due = Date(timeIntervalSince1970: Double(stamp))
            guard id == datedID(due) || id == datedID(due, primary: true) else { return nil }
            return due
        }

        func occurrence(on day: Date, calendar: Calendar = .current) -> Date? {
            MealPlan.occurrence(minute, on: day, calendar: calendar)
        }
    }
    struct Later: Codable, Equatable {
        let requestID: String
        let occurrence: Date
        let fire: Date
    }

    static let prefix = "com.kareysharey.app.meal."
    let pet: ReminderPet
    let menu: FeedingMenu
    var slots: [Slot]
    var displayName: String?
    // Keep just the scheduling data needed to suppress a reminder and show the last meal.
    var completed: Set<Date>?
    var lastFed: Date?
    // A move changes the daily schedule, never a recorded feeding. Key by the
    // exact new occurrence so tomorrow's meal is independent, even with alerts off.
    private var movedMeals: [Date: Date]?

    private static func occurrence(_ minute: Int, on day: Date, calendar: Calendar = .current) -> Date? {
        guard let date = calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day),
              calendar.isDate(date, inSameDayAs: day) else { return nil }
        return date
    }

    func originalOccurrence(_ date: Date) -> Date { movedMeals?[date] ?? date }

    private mutating func refreshCompleted(_ logged: Set<Date>) {
        // A deletion or a separate history entry at the new time breaks the link.
        let moves = (movedMeals ?? [:]).filter { logged.contains($0.value) && !logged.contains($0.key) }
        movedMeals = moves.isEmpty ? nil : moves
        completed = logged.isEmpty ? nil : logged.union(moves.keys)
    }

    mutating func updateCompletions(_ entries: [MealEntry], now: Date = Date()) {
        let recent = Set(entries.compactMap(\.scheduled).filter { $0 > now.addingTimeInterval(-48 * 3600) })
        refreshCompleted(recent)
        lastFed = entries.map(\.fedAt).max()
        for i in slots.indices {
            if let later = slots[i].later, let due = slots[i].occurrence(on: later.occurrence),
               completed?.contains(due) == true { slots[i].later = nil }
        }
    }

    private mutating func carryCompletions(from prior: MealPlan, now: Date) {
        let oldTimes = Set(prior.menu.minutes.compactMap { Self.occurrence($0, on: now) })
        let newTimes = Set(menu.minutes.compactMap { Self.occurrence($0, on: now) })
        let moves = prior.movedMeals ?? [:]
        let logged = (prior.completed ?? []).subtracting(moves.keys)
        // Keep yesterday's completion while a follow-up could still cross midnight.
        var retained = moves.filter {
            !Calendar.current.isDate($0.key, inSameDayAs: now) ||
                (newTimes.contains($0.key) && !newTimes.contains($0.value))
        }
        let removed = oldTimes.subtracting(newTimes)
        let added = newTimes.subtracting(oldTimes)
        // Only a one-for-one change identifies which slot moved. Never guess
        // when the full plan editor replaces multiple times at once.
        if removed.count == 1, added.count == 1, let old = removed.first, let new = added.first {
            let original = prior.originalOccurrence(old)
            if logged.contains(original), !newTimes.contains(original) { retained[new] = original }
        }
        movedMeals = retained
        refreshCompleted(logged)
    }

    func match(_ request: String, delivered: Date) -> (slot: Slot, due: Date)? {
        for slot in slots {
            if let due = slot.scheduled(for: request, delivered: delivered) {
                return (slot, due)
            }
        }
        return nil
    }

    func notice(minute: Int, followUp: Bool) -> ReminderNotice {
        let clock = Date(timeIntervalSinceReferenceDate: TimeInterval(minute * 60))
        let formatter = DateFormatter()
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.timeStyle = .short
        let time = formatter.string(from: clock)
        let name = displayName.flatMap { $0.isEmpty ? nil : $0 } ?? "Your pet"
        let title = followUp ? "\(name)’s \(time) meal is unlogged" : "\(name) needs to be fed at \(time)"
        var amounts: [String] = []
        func number(_ value: Double) -> String {
            value.formatted(.number.precision(.significantDigits(1...5)))
        }
        if let grams = menu.plannedGrams {
            amounts.append("\(number(grams)) g")
        } else {
            for portion in menu.portions {
                amounts.append("\(number(portion.amount)) \(portion.unit) \(portion.name)")
            }
        }
        if let kcal = menu.plannedKcal { amounts.append("\(number(kcal)) kcal") }
        var body = amounts.isEmpty ? "Tap to log the meal." : amounts.joined(separator: " · ") + " • Tap to log."
        if let lastFed {
            let stamp = lastFed.formatted(.dateTime.month(.abbreviated).day().hour().minute())
            body += "\nLast fed \(stamp)."
        }
        return ReminderNotice(title: title, body: body, followUp: followUp)
    }

    init(pet: ReminderPet, menu: FeedingMenu, previous: MealPlan? = nil, now: Date = Date()) {
        self.pet = pet
        self.menu = menu
        let saved = previous?.pet == pet ? previous : nil
        self.displayName = saved?.displayName
        self.lastFed = saved?.lastFed
        let prior = saved?.slots ?? []
        slots = menu.enabled ? menu.minutes.map { minute in
            prior.first { $0.minute == minute } ?? Slot(minute: minute, requestID: Self.prefix + UUID().uuidString, startsAt: now)
        } : []
        if let saved { carryCompletions(from: saved, now: now) }
    }
}

struct ReminderTarget: Equatable {
    enum Kind: Equatable {
        case medication(String)
        case meal
    }
    let pet: ReminderPet
    let kind: Kind
    let requestID: String
}

struct LocalAlert: Equatable {
    enum Priority { case standard, timeSensitive, critical }
    enum Time: Equatable {
        case once(Date)
        case daily(Int)
    }
    let id: String
    let time: Time
    var notice: ReminderNotice?
    // Device settings are applied at scheduling time, never saved in a pet's plan.
    var priority: Priority = .standard
    var isMeal: Bool { id.hasPrefix(MealPlan.prefix) }

    static func owned(_ id: String) -> Bool {
        id.hasPrefix(ReminderPlan.prefix) || id.hasPrefix(MealPlan.prefix)
    }
}

extension ReminderPlan.Entry {
    var alert: LocalAlert { LocalAlert(id: requestID, time: .once(fire), notice: notice) }
}

/// The active pet binds the persisted family to the current Keychain session.
/// Only an explicit owner switch may carry other plans across that boundary.
struct ReminderBook: Codable, Equatable {
    var active: ReminderPet?
    var doses: [String: ReminderPlan] = [:]
    var meals: [String: MealPlan] = [:]

    var stored: ReminderBook {
        var copy = self
        copy.doses = doses.filter { $0.value.automatic || $0.value.entries.values.contains { $0.snooze != nil } }
        return copy
    }

    var ids: Set<String> {
        var result = Set(doses.values.flatMap(\.ids))
        for meal in meals.values {
            for slot in meal.slots {
                result.insert(slot.requestID)
                if let later = slot.later { result.insert(later.requestID) }
            }
        }
        return result
    }

    func target(for request: String) -> ReminderTarget? {
        for plan in doses.values {
            if let id = plan.id(for: request), plan.automatic || plan.entries[id]?.snooze != nil {
                return ReminderTarget(pet: plan.pet, kind: .medication(id), requestID: request)
            }
        }
        for meal in meals.values where meal.match(request, delivered: Date()) != nil {
            return ReminderTarget(pet: meal.pet, kind: .meal, requestID: request)
        }
        return nil
    }

    func schedule(now: Date) -> [LocalAlert] {
        var entries: [ReminderPlan.Entry] = doses.values.flatMap { $0.schedule(now: now) }
        entries.sort { lhs, rhs in
            if lhs.fire == rhs.fire { return lhs.requestID < rhs.requestID }
            return lhs.fire < rhs.fire
        }
        var alerts = entries.map(\.alert)
        var dated: [(Date, LocalAlert)] = []
        let calendar = Calendar.current
        for key in meals.keys.sorted() {
            guard let meal = meals[key] else { continue }
            for slot in meal.slots {
                let primary = meal.notice(minute: slot.minute, followUp: false)
                let followUp = meal.notice(minute: slot.minute, followUp: true)
                if let later = slot.later, later.fire > now {
                    alerts.append(LocalAlert(id: later.requestID, time: .once(later.fire), notice: followUp))
                }
                // iOS cannot skip just today's occurrence of a repeating alert.
                // If fed early, bridge the gap with dated primaries until the next refresh.
                let early = slot.occurrence(on: now).map {
                    $0 > now && meal.completed?.contains($0) == true
                } ?? false
                if !early {
                    alerts.append(LocalAlert(id: slot.requestID, time: .daily(slot.minute), notice: primary))
                }
                // Pre-schedule one follow-up so ignoring or clearing a banner also works
                // with the app suspended. Replenish on opening, syncing or logging.
                for offset in -1...7 {
                    guard let day = calendar.date(byAdding: .day, value: offset, to: now),
                          let due = slot.occurrence(on: day), meal.completed?.contains(due) != true,
                          due >= (slot.startsAt ?? .distantPast) else { continue }
                    if early && due > now {
                        dated.append((due, LocalAlert(id: slot.datedID(due, primary: true),
                                                      time: .once(due), notice: primary)))
                    }
                    let fire = due.addingTimeInterval(Double(meal.menu.snoozeMinutes * 60))
                    guard fire > now, slot.later.map({ calendar.isDate($0.occurrence, inSameDayAs: due) }) != true
                        else { continue }
                    dated.append((fire, LocalAlert(id: slot.datedID(due), time: .once(fire), notice: followUp)))
                }
            }
        }
        dated.sort { $0.0 == $1.0 ? $0.1.id < $1.1.id : $0.0 < $1.0 }
        alerts.append(contentsOf: dated.map { $0.1 })
        return alerts
    }

    mutating func select(_ pet: ReminderPet, deletingPrevious: Bool) {
        if deletingPrevious, let active { remove(active.id) }
        active = pet
        if doses[pet.id].map({ $0.slug != pet.slug }) == true ||
            meals[pet.id].map({ $0.pet != pet }) == true { remove(pet.id) }
    }

    mutating func remove(_ id: String) {
        doses[id] = nil
        meals[id] = nil
    }

    mutating func retain(_ family: [PetRef]) {
        func linked(_ pet: ReminderPet) -> Bool {
            family.contains { $0.slug == pet.slug && ($0.petID == nil || $0.petID == pet.id) }
        }
        doses = doses.filter { linked($0.value.pet) }
        meals = meals.filter { linked($0.value.pet) }
    }

    /// Reject corrupt or ambiguous mappings before using any ID for scheduling or removal.
    func valid(for owner: ReminderPet) -> Bool {
        guard active == owner else { return false }
        var seen: Set<String> = []
        var identities: [String: ReminderPet] = [owner.id: owner]
        func check(_ key: String, _ pet: ReminderPet) -> Bool {
            guard !key.isEmpty, key == pet.id, !pet.slug.isEmpty,
                  identities[key].map({ $0 == pet }) ?? true else { return false }
            identities[key] = pet
            return true
        }
        func accept(_ id: String, _ prefix: String) -> Bool {
            id.hasPrefix(prefix) && UUID(uuidString: String(id.dropFirst(prefix.count))) != nil &&
                seen.insert(id).inserted
        }
        for (key, plan) in doses {
            guard check(key, plan.pet), plan.entries.allSatisfy({
                !$0.key.isEmpty && accept($0.value.requestID, ReminderPlan.prefix)
            }) else { return false }
        }
        for (key, meal) in meals {
            guard check(key, meal.pet), meal.menu.isValid,
                  meal.slots.map(\.minute) == (meal.menu.enabled ? meal.menu.minutes : []) else { return false }
            for slot in meal.slots {
                guard accept(slot.requestID, MealPlan.prefix) else { return false }
                if let later = slot.later, !accept(later.requestID, MealPlan.prefix) { return false }
            }
        }
        return true
    }
}
