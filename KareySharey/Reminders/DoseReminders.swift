import Foundation
#if canImport(Combine)
import Combine
#endif

struct ReminderAccess: Equatable {
    enum Setting { case unavailable, off, on }
    let allowed: Bool
    let timeSensitive: Setting
    let critical: Setting

    func applying(to alert: LocalAlert) -> LocalAlert {
        var result = alert
        if allowed && !alert.isMeal && critical == .on {
            result.priority = .critical
        } else if allowed && timeSensitive == .on {
            result.priority = .timeSensitive
        } else {
            result.priority = .standard
        }
        return result
    }
}

@MainActor
final class DoseReminders: ObservableObject {
    static let shared = DoseReminders()

    @Published private(set) var enabled = false
    @Published private(set) var notificationAccess: ReminderAccess?
    @Published private(set) var snoozed: [String: Date] = [:]
    @Published private(set) var errorMessage: String?
    @Published private(set) var review: ReminderTarget?
    @Published private(set) var mealPlan: MealPlan?
    var menu: FeedingMenu? { mealPlan?.menu }
    @Published private(set) var mealEntries: [MealEntry] = []
    @Published private(set) var mealHistoryError: String?
    private(set) var reviewMealDate: Date?
    private var scheduledAlerts: [String: LocalAlert] = [:]

    #if MEAL_TESTS
    private static let fixtureRoot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    #endif

    private func history(_ id: String) throws -> MealHistory {
        #if MEAL_TESTS
        return try MealHistory(petID: id, root: Self.fixtureRoot)
        #else
        return try MealHistory(petID: id)
        #endif
    }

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

    // Each pet has one writer. Never persist a sibling token, and recheck
    // the selected pet after every suspension, including a same-pet sign-in.
    @Published private(set) var syncingMeals = false
    @Published private(set) var mealSyncIssue: String?
    @Published private(set) var mealImportAvailable = false
    @Published private(set) var mealConflicts: Set<String> = []
    @Published private(set) var mealsVerified = false
    private var mealTask: Task<Void, Never>?
    private var syncAgain = false

    private func stopMealSync() {
        #if !MEAL_TESTS || MEAL_SYNC_TESTS
        for task in siblingTasks.values { task.cancel() }
        siblingTasks = [:]
        mealFamily = [:]
        siblingAgain = []
        siblingMealIssues = [:]
        #endif
        mealTask?.cancel()
        mealTask = nil
        syncingMeals = false
        syncAgain = false
        mealSyncIssue = nil
        mealImportAvailable = false
        mealConflicts = []
        mealsVerified = false
    }

    func importEarlierMeals(for pet: ReminderPet) {
        guard book.active == pet, signedInPet == pet, mealImportAvailable else { return }
        do {
            try history(pet.id).includeEarlierMeals()
            mealImportAvailable = false
            requestMealSync()
        } catch { mealSyncIssue = "Couldn’t import earlier meals. Try again." }
    }

    #if !MEAL_TESTS || MEAL_SYNC_TESTS
    private var mealRecords = MealRecords()
    #if MEAL_SYNC_TESTS
    func setTestTransport(_ transport: any KareyTransport) { mealRecords = MealRecords(transport: transport) }
    #endif

    func requestMealSync(preferServer: Set<String> = []) {
        guard let pet = book.active, pet == signedInPet, let token = Keychain.get("token"),
              mealHistoryError == nil else { return }
        mealsVerified = false
        if mealTask != nil { syncAgain = true; return }
        let context = selection
        syncingMeals = true
        mealSyncIssue = nil
        mealTask = Task {
            defer {
                if context == selection {
                    mealTask = nil
                    syncingMeals = false
                }
            }
            @MainActor func current() throws {
                guard context == selection, pet == book.active, pet == signedInPet,
                      token == Keychain.get("token"), !Task.isCancelled else { throw CancellationError() }
            }
            var accept = preferServer
            repeat {
                syncAgain = false
                do {
                    try current()
                    let choices = accept
                    accept.removeAll()
                    let changes = try await exchangeMeals(pet, token: token, preferServer: choices, current: current)
                    try current()
                    mealConflicts = changes.conflicts
                    if !mealConflicts.isEmpty { throw MealRecords.Issue.changed }
                    if !changes.writes.isEmpty && !syncAgain { throw MealRecords.Issue.unverified }
                    mealSyncIssue = nil
                    mealsVerified = !syncAgain
                } catch {
                    guard context == selection, !Task.isCancelled else { return }
                    mealSyncIssue = (error as? LocalizedError)?.errorDescription ?? MealRecords.Issue.offline.errorDescription
                }
                await reconcile()
            } while syncAgain && context == selection && !Task.isCancelled
        }
    }

    private func exchangeMeals(_ pet: ReminderPet, token: String, preferServer: Set<String> = [],
                               current: @MainActor () throws -> Void) async throws -> MealHistory.Changes {
        try current()
        let file = try history(pet.id)
        let snapshot = try await mealRecords.read(pet: pet, token: token)
        try current()
        var changes = try file.reconcile(snapshot.documents, preferServer: preferServer)
        try publishMeals(file, for: pet)
        for key in changes.writes {
            try current()
            try await mealRecords.write(key: key, document: changes.target[key],
                                        snapshot: snapshot, pet: pet, token: token)
        }
        if !changes.writes.isEmpty {
            try current()
            let check = try await mealRecords.read(pet: pet, token: token)
            try current()
            // Even a successful PUT/DELETE may have affected zero rows.
            guard changes.writes.allSatisfy({ check.documents[$0] == changes.target[$0] })
            else { throw MealRecords.Issue.unverified }
            changes = try file.reconcile(check.documents)
            try publishMeals(file, for: pet)
        }
        return changes
    }

    // A signed-in family lookup authorizes the local views. A fresh switch
    // authorizes each cloud synchronization without changing the open pet.
    private var mealFamily = [String: PetRef]()
    @Published private var siblingTasks = [String: Task<Void, Never>]()
    var syncingSiblingIDs: [String] { siblingTasks.keys.sorted() }
    @Published private(set) var siblingMealIssues = [String: String]()
    private var siblingAgain = Set<String>()

    private func canLog(_ pet: ReminderPet) -> Bool {
        guard let owner = signedInPet, owner == book.active else { return false }
        if pet.id == owner.id { return pet == owner }
        return mealFamily[pet.id]?.slug == pet.slug
    }

    func feedingTime(pet: ReminderPet, name: String, now: Date) throws -> FeedingTime {
        guard canLog(pet) else { throw MealRecords.Issue.invalid }
        let file = try history(pet.id)
        let plan = book.meals[pet.id]
        guard try file.loadMenu() == plan?.menu, plan == nil || plan?.pet == pet else {
            throw MealRecords.Issue.changed
        }
        return FeedingTime(pet: pet, name: name, plan: plan, entries: try file.load(), now: now)
    }

    func logFeeding(_ row: FeedingTime) -> String? {
        let pet = row.pet
        guard canLog(pet), let entry = row.entry else { return "Check the pet, portion and feeding time." }
        let plan = book.meals[pet.id]
        guard plan?.menu == row.menu, plan == nil || plan?.pet == pet,
              entry.scheduled.map({ plan?.completed?.contains($0) != true }) ?? true else {
            return "This meal changed. Reopen Feeding time."
        }
        if pet == book.active {
            return changeMeals(pet) { file in
                guard try file.loadMenu() == row.menu else { throw MealRecords.Issue.changed }
                return try file.save(entry, replacing: nil, family: true)
            }
        }
        do {
            let file = try history(pet.id)
            guard try file.loadMenu() == row.menu else { throw MealRecords.Issue.changed }
            let entries = try file.save(entry, replacing: nil, family: true)
            updateMealAlerts(pet, entries: entries)
            syncSibling(pet)
            return nil
        } catch { return error.localizedDescription }
    }

    private func updateMealFamily(_ pets: [PetRef]) {
        var next = [String: PetRef]()
        if let owner = signedInPet, pets.contains(where: { $0.slug == owner.slug && $0.petID == owner.id }) {
            for ref in pets {
                guard let id = ref.petID, !id.isEmpty, !ref.slug.isEmpty, id != owner.id,
                      pets.filter({ $0.petID == id || $0.slug == ref.slug }).count == 1 else { continue }
                next[id] = ref
            }
        }
        for (id, old) in mealFamily where next[id]?.slug != old.slug {
            siblingTasks[id]?.cancel()
            siblingTasks[id] = nil
            siblingMealIssues[id] = nil
            siblingAgain.remove(id)
        }
        mealFamily = next
        for (id, ref) in next where siblingTasks[id] == nil {
            if (try? history(id).needsFamilySync) == true {
                syncSibling(ReminderPet(id: id, slug: ref.slug))
            }
        }
    }

    func refreshFeedings() {
        if !syncingMeals { requestMealSync() }
        for (id, ref) in mealFamily where siblingTasks[id] == nil {
            syncSibling(ReminderPet(id: id, slug: ref.slug))
        }
    }

    private func syncSibling(_ pet: ReminderPet) {
        guard canLog(pet), pet != book.active, let ownerToken = Keychain.get("token") else { return }
        let id = pet.id
        if siblingTasks[id] != nil { siblingAgain.insert(id); return }
        let context = selection
        let records = mealRecords
        siblingTasks[id] = Task {
            defer {
                if context == selection && !Task.isCancelled {
                    siblingTasks[id] = nil
                    if siblingAgain.remove(id) != nil { syncSibling(pet) }
                }
            }
            @MainActor func current() throws {
                guard context == selection, !Task.isCancelled, canLog(pet), pet != book.active,
                      Keychain.get("token") == ownerToken else { throw CancellationError() }
            }
            do {
                try current()
                let session: SignInReply = try await API.send("POST", "/api/owner/switch",
                    body: ["slug": pet.slug], token: ownerToken, transport: records.transport)
                guard session.token != ownerToken, session.slug == pet.slug,
                      ReminderPet(token: session.token, slug: session.slug) == pet else { throw MealRecords.Issue.invalid }
                // Revoke only our short-lived sibling session, even after task cancellation.
                defer {
                    Task {
                        let _: OkReply? = try? await API.send("POST", "/api/owner/signout",
                            body: [:], token: session.token, transport: records.transport)
                    }
                }
                try current()
                let changes = try await exchangeMeals(pet, token: session.token, current: current)
                try current()
                if !changes.conflicts.isEmpty { throw MealRecords.Issue.changed }
                if !changes.writes.isEmpty && !siblingAgain.contains(id) { throw MealRecords.Issue.unverified }
                siblingMealIssues[id] = nil
            } catch {
                guard context == selection, !Task.isCancelled else { return }
                siblingMealIssues[id] = (error as? LocalizedError)?.errorDescription ?? MealRecords.Issue.offline.errorDescription
            }
            await reconcile()
        }
    }

    private func publishMeals(_ file: MealHistory, for pet: ReminderPet) throws {
        let entries = try file.load()
        let saved = try file.loadMenu()
        if pet == book.active {
            mealImportAvailable = try file.needsImport()
            guard entries != mealEntries || menu != saved else { return }
            mealEntries = entries
        }
        var next = book
        if let saved {
            var plan = MealPlan(pet: pet, menu: saved, previous: book.meals[pet.id])
            let name = pet == book.active ? UserDefaults.standard.string(forKey: "ks.petName") : mealFamily[pet.id]?.name
            plan.displayName = plan.displayName ?? name
            plan.updateCompletions(entries)
            next.meals[pet.id] = plan
        } else {
            next.meals[pet.id] = nil
        }
        commit(next, invalidating: true)
    }
    #else
    // The reminder, session and notification adapter tests never open a network connection.
    func requestMealSync(preferServer: Set<String> = []) {}
    #endif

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
        // Migrate every v2 family menu before a sign-out can clear the session book.
        var restored = book
        for plan in book.meals.values where plan.pet != pet {
            restoreMenu(plan.pet, in: &restored, name: nil)
        }
        restoreMenu(pet, in: &restored, name: UserDefaults.standard.string(forKey: "ks.petName"))
        commit(restored, invalidating: true)
        reloadMeals()
    }

    func install() {
        guard !installed else { return }
        installed = true
        center.install()
        Task { await reconcile() }
    }

    func refreshMealAlerts() async {
        guard let pet = signedInPet, book.active == pet else { return }
        if mealHistoryError != nil { reloadMeals() }
        requestMealSync()
        await reconcile()
    }

    private func publish() {
        let plan = book.active.flatMap { book.doses[$0.id] }
        enabled = plan?.automatic ?? false
        let now = Date()
        snoozed = plan?.entries.compactMapValues { $0.snooze.flatMap { $0 > now ? $0 : nil } } ?? [:]
        mealPlan = book.active.flatMap { book.meals[$0.id] }
        if let review, book.target(for: review.requestID) != review { consumeReview() }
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

    func select(_ pet: ReminderPet, deletingPrevious: Bool = false, petName: String? = nil) {
        ready = false
        stopMealSync()
        selection = UUID()
        errorMessage = nil
        var next = book
        if deletingPrevious, let previous = book.active { eraseMeals(for: [previous.id]) }
        next.select(pet, deletingPrevious: deletingPrevious)
        restoreMenu(pet, in: &next, name: petName)
        commit(next, invalidating: true)
        reloadMeals()
        Task { await reconcile() }
    }

    func retainFamily(_ pets: [PetRef], token: String) {
        guard Keychain.get("token") == token, signedInPet == book.active else { return }
        var next = book
        next.retain(pets)
        #if !MEAL_TESTS || MEAL_SYNC_TESTS
        updateMealFamily(pets)
        #endif
        // Only the authenticated family reply can restore sibling plans.
        for ref in pets {
            guard let id = ref.petID, !id.isEmpty, !ref.slug.isEmpty else { continue }
            let pet = ReminderPet(id: id, slug: ref.slug)
            if next.meals[id] == nil {
                restoreMenu(pet, in: &next, name: ref.name)
            } else if !ref.name.isEmpty {
                next.meals[id]?.displayName = ref.name
            }
        }
        if next != book {
            commit(next, invalidating: true)
            Task { await reconcile() }
        }
    }

    func reset() {
        ready = false
        stopMealSync()
        selection = UUID()
        errorMessage = nil
        consumeReview()
        mealEntries = []
        mealHistoryError = nil
        center.remove(Set(scheduledAlerts.keys))
        scheduledAlerts.removeAll()
        commit(ReminderBook(), invalidating: true)
        Keychain.set(nil, for: storageKey)
        Keychain.set(nil, for: legacyKey)
        Task { await reconcile() }
    }

    private func canUpdate(_ pet: Pet, family: Bool) -> Bool {
        if !family { return book.active?.matches(pet) == true }
        #if !MEAL_TESTS || MEAL_SYNC_TESTS
        return signedInPet == book.active && book.active?.id != pet.id &&
            mealFamily[pet.id]?.slug == pet.slug
        #else
        return book.active?.id != pet.id && book.doses[pet.id]?.pet.matches(pet) == true
        #endif
    }

    func homeSnoozes(_ pet: Pet) -> [String: Date] {
        guard let plan = book.doses[pet.id], plan.pet.matches(pet) else { return [:] }
        return plan.entries.compactMapValues { $0.snooze }
    }

    func syncFamily(_ snapshot: UpcomingSnapshot, excluding: Set<String>) async {
        guard canUpdate(snapshot.pet, family: true), book.doses[snapshot.pet.id] != nil else { return }
        var next = book
        next.doses[snapshot.pet.id]?.update(from: snapshot, excluding: excluding)
        commit(next, invalidating: true)
        await reconcile()
    }

    /// Save the original alerts for Undo. The durable journal is already on disk.
    @discardableResult
    func cancel(_ ids: Set<String>, pet: Pet, family: Bool = false) -> [String: ReminderPlan.Entry] {
        guard canUpdate(pet, family: family), var plan = book.doses[pet.id] else { return [:] }
        let removed = plan.entries.filter { ids.contains($0.key) }
        for id in ids { plan.remove(id: id) }
        var next = book
        next.doses[pet.id] = plan
        commit(next, invalidating: true)
        return removed
    }

    func undo(_ removed: [String: ReminderPlan.Entry], snapshot: UpcomingSnapshot, excluding: Set<String>, family: Bool = false) {
        guard canUpdate(snapshot.pet, family: family), var plan = book.doses[snapshot.pet.id] else { return }
        plan.update(from: snapshot, excluding: excluding)
        for (id, old) in removed {
            guard let current = plan.entries[id], old.due == current.due, old.last == current.last else { continue }
            var restored = old
            restored.notice = current.notice
            plan.replace(id, with: restored)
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
        if !snapshot.pet.name.isEmpty { next.meals[pet.id]?.displayName = snapshot.pet.name }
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

    /// The session book is disposable. The per-pet files survive sign-out.
    private func restoreMenu(_ pet: ReminderPet, in next: inout ReminderBook, name: String?) {
        do {
            let file = try history(pet.id)
            let saved = try file.loadMenu()
            let prior = next.meals[pet.id]
            guard let menu = saved ?? prior?.menu else { return }
            if saved == nil { try file.saveMenu(menu, shared: false) }
            var plan = MealPlan(pet: pet, menu: menu, previous: prior)
            if saved != nil, prior == nil {
                // Signing back in between a meal and its follow-up does not start a new schedule.
                for i in plan.slots.indices { plan.slots[i].startsAt = nil }
            }
            if let name, !name.isEmpty { plan.displayName = name }
            if let entries = try? file.load() { plan.updateCompletions(entries) }
            next.meals[pet.id] = plan
        } catch {
            errorMessage = "Couldn’t restore the saved meal plan on this iPhone."
        }
    }

    func eraseMeals(for ids: Set<String>) {
        for id in ids {
            do { try history(id).removeAll() }
            catch { errorMessage = "Couldn’t remove all local meal data." }
        }
    }

    func reloadMeals() {
        mealEntries = []
        mealHistoryError = nil
        guard let pet = book.active, pet == signedInPet else { return }
        do {
            let file = try history(pet.id)
            mealEntries = try file.load()
            mealImportAvailable = try file.needsImport()
        }
        catch { mealHistoryError = "Couldn’t read saved meals. Unlock this iPhone and try again." }
    }

    func logMeal(_ entry: MealEntry, replacing old: MealEntry?, pet: ReminderPet) -> String? {
        changeMeals(pet) { try $0.save(entry, replacing: old) }
    }

    func deleteMeal(_ entry: MealEntry, pet: ReminderPet) -> String? {
        changeMeals(pet) { try $0.delete(entry) }
    }

    private func changeMeals(_ pet: ReminderPet, write: (MealHistory) throws -> [MealEntry]) -> String? {
        guard pet == book.active, signedInPet == pet else { return "Reopen Meals for the current pet." }
        do {
            // Do not silence anything until the log is on disk.
            let file = try history(pet.id)
            let entries = try write(file)
            mealImportAvailable = (try? file.needsImport()) ?? mealImportAvailable
            requestMealSync()
            mealEntries = entries
            mealHistoryError = nil
            updateMealAlerts(pet, entries: entries)
            return nil
        } catch { return error.localizedDescription }
    }

    private func updateMealAlerts(_ pet: ReminderPet, entries: [MealEntry]) {
        guard var plan = book.meals[pet.id] else { return }
        plan.updateCompletions(entries)
        for slot in plan.slots {
            for due in plan.completed ?? [] where slot.occurrence(on: due) == due {
                center.remove([slot.datedID(due), slot.datedID(due, primary: true)])
                if Calendar.current.isDateInToday(due) {
                    center.clearDelivered([slot.requestID])
                }
            }
        }
        var next = book
        next.meals[pet.id] = plan
        commit(next, invalidating: true)
        Task { await reconcile() }
    }

    func saveMeal(_ menu: FeedingMenu, pet: ReminderPet, petName: String? = nil) async -> String? {
        guard menu.isValid else { return "Check the portions and meal times." }
        let changed = "The open pet changed. Reopen feeding reminders."
        guard pet == book.active, signedInPet == pet else { return changed }
        errorMessage = nil
        if menu.enabled {
            let before = book.meals[pet.id]?.menu
            let context = selection
            guard await permission(prompt: true) else { return permissionError }
            guard context == selection, signedInPet == pet else { return changed }
            guard before == book.meals[pet.id]?.menu else { return "The plan changed. Reopen Meals." }
        }
        var next = book
        var menu = menu
        menu.carryPortions(from: book.meals[pet.id]?.menu, at: Date(), hasMeals: !mealEntries.isEmpty)
        var plan = MealPlan(pet: pet, menu: menu, previous: book.meals[pet.id])
        if let petName, !petName.isEmpty { plan.displayName = petName }
        plan.updateCompletions(mealEntries)
        next.meals[pet.id] = plan
        do {
            let file = try history(pet.id)
            let previous = try file.loadMenu()
            let wasPrivate = try file.hasPrivateMenu
            try file.saveMenu(menu)
            guard commit(next) else {
                try file.saveMenu(previous, shared: !wasPrivate)
                return errorMessage
            }
            mealImportAvailable = (try? file.needsImport()) ?? mealImportAvailable
        } catch { return "Couldn’t save this meal plan. Please try again." }
        requestMealSync()
        await reconcile()
        return errorMessage
    }

    /// A settings change also affects already queued requests for other pets.
    func refreshNotificationAccess(requestCritical: Bool = false) async {
        if requestCritical { await center.requestCriticalAlerts() }
        let access = await center.permission(prompt: false)
        guard access != notificationAccess else { return }
        notificationAccess = access
        revision += 1
        await reconcile()
    }

    private func permission(prompt: Bool) async -> Bool {
        let access = await center.permission(prompt: prompt)
        if notificationAccess != access {
            notificationAccess = access
            revision += 1
        }
        let allowed = access.allowed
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
        if await addSnooze(later.alert) { return true }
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
              var meal = book.meals[key], let match = meal.match(target.requestID, delivered: delivered),
              let i = meal.slots.firstIndex(where: { $0.requestID == match.slot.requestID }),
              target.requestID == match.slot.requestID || target.requestID == match.slot.datedID(match.due, primary: true),
              delivered <= Date(), Date().timeIntervalSince(delivered) < 86400 else { return }
        let due = match.due
        guard meal.completed?.contains(due) != true else { return }
        let old = meal.slots[i].later
        if let old, old.occurrence >= delivered || Calendar.current.isDate(old.occurrence, inSameDayAs: delivered) { return }
        errorMessage = nil
        let later = MealPlan.Later(requestID: MealPlan.prefix + UUID().uuidString, occurrence: delivered,
                                   fire: Date().addingTimeInterval(Double(meal.menu.snoozeMinutes * 60)))
        meal.slots[i].later = later
        var next = book
        next.meals[key] = meal
        guard commit(next) else { return }
        // A manual snooze replaces this occurrence's automatic follow-up.
        center.remove([meal.slots[i].datedID(due)])
        let notice = meal.notice(minute: meal.slots[i].minute, followUp: true)
        if await addSnooze(LocalAlert(id: later.requestID, time: .once(later.fire), notice: notice)) { return }
        if let index = book.meals[key]?.slots.firstIndex(where: { $0.later == later }) {
            var rollback = book
            rollback.meals[key]?.slots[index].later = old
            commit(rollback, invalidating: true)
            await reconcile()
        }
    }

    func consumeReview() {
        review = nil
        reviewMealDate = nil
    }

    func isCurrent(_ id: String) -> Bool {
        guard signedInPet == book.active, let target = book.target(for: id) else { return false }
        if target.kind == .meal, id.contains(".after.") || id.contains(".at.") {
            guard let plan = book.meals[target.pet.id], let match = plan.match(id, delivered: Date()),
                  plan.completed?.contains(match.due) != true else { return false }
            if id.contains(".after."), let later = match.slot.later,
               Calendar.current.isDate(later.occurrence, inSameDayAs: match.due) { return false }
        }
        return true
    }

    func handle(requestID: String, delivered: Date, snooze: Bool) async {
        guard isCurrent(requestID), let target = book.target(for: requestID) else { return }
        if !snooze {
            reviewMealDate = book.meals[target.pet.id]?.match(requestID, delivered: delivered)?.due
            review = target
            return
        }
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
            let alerts = book.schedule(now: Date())
            let live = Set(alerts.map(\.id))
            let expired = pending.filter(LocalAlert.owned).subtracting(live)
            let orphaned = delivered.filter { LocalAlert.owned($0) && book.target(for: $0) == nil }
            center.remove(expired.union(orphaned))
            scheduledAlerts = scheduledAlerts.filter { live.contains($0.key) }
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
            }
            // Distant follow-ups are a rolling buffer. A missing primary or imminent
            // follow-up is a real capacity problem and should be surfaced.
            let insufficient = deferred.contains { alert in
                guard alert.id.contains(".after."), case let .once(fire) = alert.time else { return true }
                return fire.timeIntervalSinceNow < 86400
            }
            if insufficient { errorMessage = capacityError }
            else if errorMessage == capacityError { errorMessage = nil }
            // Replace pending text or priority under the same ID without moving its deadline.
            guard let access = notificationAccess else { return }
            for request in selected {
                guard revision == start else { break }
                let alert = access.applying(to: request)
                if pending.contains(alert.id) && scheduledAlerts[alert.id] == alert { continue }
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
        if pending.count >= 64 {
            // Make room for an explicit action before a distant automatic follow-up.
            guard let last = scheduledAlerts.values.filter({ $0.isMeal && $0.id.contains(".after.") && pending.contains($0.id) })
                .max(by: { lhs, rhs in
                    guard case .once(let a) = lhs.time, case .once(let b) = rhs.time else { return false }
                    return a < b
                }) else {
                errorMessage = capacityError
                return false
            }
            center.remove([last.id])
            scheduledAlerts[last.id] = nil
        }
        guard let access = notificationAccess, access.allowed else { return false }
        return await add(access.applying(to: alert))
    }

    private func add(_ alert: LocalAlert) async -> Bool {
        guard isCurrent(alert.id) else { return false }
        do {
            try await center.add(alert)
            scheduledAlerts[alert.id] = alert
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
