import Foundation
#if canImport(Combine)
import Combine
#endif

@MainActor
final class DoseReminders: ObservableObject {
    static let shared = DoseReminders()

    @Published private(set) var enabled = false
    @Published private(set) var snoozed: [String: Date] = [:]
    @Published private(set) var errorMessage: String?
    @Published private(set) var review: ReminderTarget?
    @Published private(set) var mealPlan: MealPlan?
    var menu: FeedingMenu? { mealPlan?.menu }

    private let center = ReminderNotifications()
    private let storageKey = "medication-reminders-v2"
    private let legacyKey = "medication-reminders-v1"
    private var book = ReminderBook()
    private var ready = false
    private var selection = UUID()
    private var revision = 0
    private var reconciling = false
    private var installed = false
    private var retryStorage = false
    private let capacityError = "Too many reminders for this iPhone. Check Upcoming and reduce scheduled alerts."
    private let permissionError = "Allow notifications for KareySharey in Settings to get reminders."

    private var signedInPet: ReminderPet? {
        ReminderPet(token: Keychain.get("token"), slug: Keychain.get("slug"))
    }

    init() {
        guard let pet = signedInPet else {
            Keychain.set(nil, for: storageKey)
            Keychain.set(nil, for: legacyKey)
            return
        }
        book.active = pet
        if let value = Keychain.get(storageKey) {
            if let data = Data(base64Encoded: value),
               let saved = try? JSONDecoder().decode(ReminderBook.self, from: data), saved.valid(for: pet) {
                book = saved
            } else {
                Keychain.set(nil, for: storageKey)
            }
            Keychain.set(nil, for: legacyKey)
        } else if let value = Keychain.get(legacyKey) {
            var migrated = book
            if let data = Data(base64Encoded: value),
               let saved = try? JSONDecoder().decode(ReminderPlan.self, from: data), saved.pet == pet {
                migrated.doses[pet.id] = saved
            }
            // Preserve request IDs and snooze deadlines across a matching v1 upgrade.
            if migrated.valid(for: pet) { commit(migrated, invalidating: true) }
            if !retryStorage { Keychain.set(nil, for: legacyKey) }
        }
        publish()
    }

    func install() {
        guard !installed else { return }
        installed = true
        center.install()
        Task { await reconcile() }
    }

    private func publish() {
        let plan = book.active.flatMap { book.doses[$0.id] }
        enabled = plan?.automatic ?? false
        let now = Date()
        snoozed = plan?.entries.compactMapValues { $0.snooze.flatMap { $0 > now ? $0 : nil } } ?? [:]
        mealPlan = book.active.flatMap { book.meals[$0.id] }
        if let review, book.target(for: review.requestID) != review { self.review = nil }
    }

    private func save(_ next: ReminderBook) -> Bool {
        if next.doses.isEmpty && next.meals.isEmpty {
            Keychain.set(nil, for: storageKey)
            return Keychain.get(storageKey) == nil
        }
        guard let data = try? JSONEncoder().encode(next) else { return false }
        let value = data.base64EncodedString()
        Keychain.set(value, for: storageKey)
        return Keychain.get(storageKey) == value
    }

    /// A failed new preference leaves the last working plans in place. A committed
    /// dose or removal must still invalidate its alert even if the disk write fails.
    @discardableResult
    private func commit(_ next: ReminderBook, invalidating: Bool = false) -> Bool {
        let stored = next.stored
        if retryStorage || stored != book.stored {
            retryStorage = !save(stored)
            if retryStorage {
                errorMessage = "Couldn’t save reminders. Reopen Upcoming to try again."
                guard invalidating else { return false }
                Keychain.set(nil, for: storageKey)
            }
            Keychain.set(nil, for: legacyKey)
        }
        revision += 1
        center.remove(book.ids.subtracting(next.ids))
        book = next
        publish()
        return !retryStorage
    }

    func select(_ pet: ReminderPet, deletingPrevious: Bool = false) {
        ready = false
        selection = UUID()
        errorMessage = nil
        var next = book
        next.select(pet, deletingPrevious: deletingPrevious)
        commit(next, invalidating: true)
        Task { await reconcile() }
    }

    func retainFamily(_ pets: [PetRef], token: String) {
        guard Keychain.get("token") == token, signedInPet == book.active else { return }
        var next = book
        next.retain(pets)
        if next != book { commit(next, invalidating: true) }
    }

    func reset() {
        ready = false
        selection = UUID()
        errorMessage = nil
        review = nil
        commit(ReminderBook(), invalidating: true)
        Keychain.set(nil, for: storageKey)
        Keychain.set(nil, for: legacyKey)
        Task { await reconcile() }
    }

    /// Save the original alerts for Undo. The durable journal is already on disk.
    @discardableResult
    func cancel(_ ids: Set<String>, pet: Pet) -> [String: ReminderPlan.Entry] {
        guard book.active?.matches(pet) == true, var plan = book.doses[pet.id] else { return [:] }
        let removed = plan.entries.filter { ids.contains($0.key) }
        for id in ids { plan.remove(id: id) }
        var next = book
        next.doses[pet.id] = plan
        commit(next, invalidating: true)
        return removed
    }

    func undo(_ removed: [String: ReminderPlan.Entry], snapshot: UpcomingSnapshot, excluding: Set<String>) {
        guard book.active?.matches(snapshot.pet) == true, var plan = book.doses[snapshot.pet.id] else { return }
        plan.update(from: snapshot, excluding: excluding)
        for (id, old) in removed {
            guard let current = plan.entries[id], old.due == current.due, old.last == current.last else { continue }
            plan.replace(id, with: old)
        }
        var next = book
        next.doses[plan.petID] = plan
        commit(next, invalidating: true)
        Task { await reconcile() }
    }

    func sync(_ snapshot: UpcomingSnapshot, token: String, excluding: Set<String>) async {
        guard Keychain.get("token") == token, let pet = signedInPet,
              pet == book.active, pet.matches(snapshot.pet) else { return }
        var next = book
        next.doses[pet.id, default: ReminderPlan()].update(from: snapshot, excluding: excluding)
        ready = true
        commit(next, invalidating: true)
        await reconcile()
    }

    func setEnabled(_ on: Bool, pet: ReminderPet) async {
        guard pet == book.active, signedInPet == pet else { return }
        errorMessage = nil
        let context = selection
        if on {
            guard ready else {
                errorMessage = "Refresh this pet’s schedule before enabling reminders."
                return
            }
            guard await permission(prompt: true), context == selection, ready, signedInPet == pet else { return }
        }
        guard var plan = book.doses[pet.id] else { return }
        if on { plan.automatic = true } else { plan.disable() }
        var next = book
        next.doses[pet.id] = plan
        if commit(next) { await reconcile() }
    }

    func saveMeal(_ menu: FeedingMenu, pet: ReminderPet) async -> String? {
        guard menu.isValid else { return "Check the foods, calories and meal times." }
        let changed = "The open pet changed. Reopen feeding reminders."
        guard pet == book.active, signedInPet == pet else { return changed }
        errorMessage = nil
        if menu.enabled {
            let context = selection
            guard await permission(prompt: true) else { return permissionError }
            guard context == selection, signedInPet == pet else { return changed }
        }
        var next = book
        next.meals[pet.id] = MealPlan(pet: pet, menu: menu, previous: book.meals[pet.id])
        guard commit(next) else { return errorMessage }
        await reconcile()
        return errorMessage
    }

    private func permission(prompt: Bool) async -> Bool {
        let allowed = await center.permission(prompt: prompt)
        if !allowed, book.active != nil { errorMessage = permissionError }
        else if allowed, errorMessage == permissionError { errorMessage = nil }
        return allowed
    }

    func canSnooze(_ id: String, petID: String?) -> Bool {
        guard let pet = book.active, pet.id == petID, let entry = book.doses[pet.id]?.entries[id] else { return false }
        return entry.due <= Date()
    }

    /// An explicit in-app snooze works with automatic alerts off.
    func snooze(_ id: String, petID: String?) async -> Bool {
        guard let pet = book.active, pet.id == petID, canSnooze(id, petID: petID),
              let entry = book.doses[pet.id]?.entries[id] else { return false }
        return await snoozeDose(id, pet: pet, entry: entry, prompt: true)
    }

    private func snoozeDose(_ id: String, pet: ReminderPet, entry: ReminderPlan.Entry, prompt: Bool) async -> Bool {
        errorMessage = nil
        let context = selection
        guard await permission(prompt: prompt), !prompt || (pet == book.active && context == selection),
              signedInPet == book.active, var plan = book.doses[pet.id], plan.pet == pet,
              plan.entries[id] == entry, let later = plan.snoozeCandidate(id, now: Date()) else { return false }
        plan.replace(id, with: later)
        var next = book
        next.doses[pet.id] = plan
        guard commit(next) else { return false }
        if await addSnooze(LocalAlert(id: later.requestID, time: .once(later.fire))) { return true }
        if book.doses[pet.id]?.entries[id] == later {
            var rollback = book
            rollback.doses[pet.id]?.replace(id, with: entry)
            commit(rollback, invalidating: true)
            await reconcile()
        }
        return false
    }

    func snoozeToday(_ slot: MealPlan.Slot, pet: ReminderPet) async {
        guard pet == book.active, let target = book.target(for: slot.requestID), target.pet == pet,
              let today = slot.occurrence(on: Date()) else { return }
        await snoozeMeal(target, delivered: today)
    }

    private func snoozeMeal(_ target: ReminderTarget, delivered: Date) async {
        let key = target.pet.id
        guard await permission(prompt: false), isCurrent(target.requestID),
              var meal = book.meals[key], let i = meal.slots.firstIndex(where: { $0.requestID == target.requestID }),
              delivered <= Date(), Date().timeIntervalSince(delivered) < 86400 else { return }
        let old = meal.slots[i].later
        if let old, old.occurrence >= delivered || Calendar.current.isDate(old.occurrence, inSameDayAs: delivered) { return }
        errorMessage = nil
        let later = MealPlan.Later(requestID: MealPlan.prefix + UUID().uuidString, occurrence: delivered,
                                   fire: Date().addingTimeInterval(Double(meal.menu.snoozeMinutes * 60)))
        meal.slots[i].later = later
        var next = book
        next.meals[key] = meal
        guard commit(next) else { return }
        if await addSnooze(LocalAlert(id: later.requestID, time: .once(later.fire))) { return }
        if let index = book.meals[key]?.slots.firstIndex(where: { $0.later == later }) {
            var rollback = book
            rollback.meals[key]?.slots[index].later = old
            commit(rollback, invalidating: true)
            await reconcile()
        }
    }

    func consumeReview() { review = nil }

    func isCurrent(_ id: String) -> Bool {
        signedInPet == book.active && book.target(for: id) != nil
    }

    func handle(requestID: String, delivered: Date, snooze: Bool) async {
        guard isCurrent(requestID), let target = book.target(for: requestID) else { return }
        guard snooze else { review = target; return }
        switch target.kind {
        case .medication(let id):
            guard let entry = book.doses[target.pet.id]?.entries[id] else { return }
            _ = await snoozeDose(id, pet: target.pet, entry: entry, prompt: false)
        case .meal:
            await snoozeMeal(target, delivered: delivered)
        }
    }

    /// Notification Center is shared by every pet. Recheck after each suspension.
    private func reconcile() async {
        guard !reconciling else { return }
        reconciling = true
        defer { reconciling = false }
        while true {
            let start = revision
            let pending = await center.pending()
            let delivered = await center.delivered()
            guard revision == start else { continue }
            let live = book.ids
            center.remove(pending.union(delivered).filter(LocalAlert.owned).subtracting(live))
            let alerts = book.schedule(now: Date())
            if alerts.isEmpty { return }
            let allowed = await permission(prompt: false)
            guard revision == start else { continue }
            guard allowed else {
                center.remove(live)
                return
            }
            // Reserve space for unrelated categories. Never silently displace a dose for a meal.
            let other = pending.filter { !LocalAlert.owned($0) }.count
            let selected = alerts.prefix(max(0, 64 - other))
            let deferred = alerts.dropFirst(selected.count)
            if !deferred.isEmpty {
                center.remove(Set(deferred.map(\.id)).intersection(pending))
                errorMessage = capacityError
            } else if errorMessage == capacityError {
                errorMessage = nil
            }
            for alert in selected where !pending.contains(alert.id) {
                guard revision == start else { break }
                _ = await add(alert)
            }
            if revision == start { return }
        }
    }

    // A direct action can run independently of a reconciliation pass. Never submit
    // a 65th request that could evict a medication or an unrelated alert.
    private func addSnooze(_ alert: LocalAlert) async -> Bool {
        let pending = await center.pending()
        guard isCurrent(alert.id) else { return false }
        if pending.contains(alert.id) { return true }
        guard pending.count < 64 else {
            errorMessage = capacityError
            return false
        }
        return await add(alert)
    }

    private func add(_ alert: LocalAlert) async -> Bool {
        guard isCurrent(alert.id) else { return false }
        do {
            try await center.add(alert)
            guard isCurrent(alert.id) else {
                center.remove([alert.id])
                return false
            }
            return true
        } catch {
            if isCurrent(alert.id) { errorMessage = "A reminder couldn’t be scheduled. Check Upcoming." }
            return false
        }
    }
}
