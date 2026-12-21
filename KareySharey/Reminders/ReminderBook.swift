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

        func occurrence(on day: Date, calendar: Calendar = .current) -> Date? {
            guard let date = calendar.date(bySettingHour: minute / 60, minute: minute % 60,
                                           second: 0, of: day),
                  calendar.isDate(date, inSameDayAs: day) else { return nil }
            return date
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

    init(pet: ReminderPet, menu: FeedingMenu, previous: MealPlan? = nil) {
        self.pet = pet
        self.menu = menu
        let prior = previous?.pet == pet ? previous?.slots ?? [] : []
        slots = menu.enabled ? menu.minutes.map { minute in
            prior.first { $0.minute == minute } ?? Slot(minute: minute, requestID: Self.prefix + UUID().uuidString)
        } : []
    }
}

/// Only opaque request IDs leave this object for Notification Center.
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
    enum Time: Equatable {
        case once(Date)
        case daily(Int)
    }
    let id: String
    let time: Time
    var isMeal: Bool { id.hasPrefix(MealPlan.prefix) }

    static func owned(_ id: String) -> Bool {
        id.hasPrefix(ReminderPlan.prefix) || id.hasPrefix(MealPlan.prefix)
    }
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
        for meal in meals.values where meal.slots.contains(where: {
            $0.requestID == request || $0.later?.requestID == request
        }) {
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
        var alerts = entries.map { LocalAlert(id: $0.requestID, time: .once($0.fire)) }
        for key in meals.keys.sorted() {
            guard let meal = meals[key] else { continue }
            for slot in meal.slots {
                if let later = slot.later, later.fire > now {
                    alerts.append(LocalAlert(id: later.requestID, time: .once(later.fire)))
                }
                alerts.append(LocalAlert(id: slot.requestID, time: .daily(slot.minute)))
            }
        }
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
