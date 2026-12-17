import Foundation
import Combine
import UserNotifications

/// The notification never contains a pet, medication, amount, session or account identifier.
/// Review opens the app; even from an unlocked screen it cannot record a dose.
private enum DoseAction {
    static let category = "com.kareysharey.dose.review"
    static let snooze = "com.kareysharey.dose.later"
    static let review = "com.kareysharey.dose.open"
}

private final class ReminderDelegate: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let request = response.notification.request
        guard request.content.categoryIdentifier == DoseAction.category else {
            completionHandler()
            return
        }
        let identifier = request.identifier
        let action = response.actionIdentifier
        Task { @MainActor in
            defer { completionHandler() }
            await DoseReminders.shared.handle(action: action, requestID: identifier)
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let request = notification.request
        guard request.content.categoryIdentifier == DoseAction.category else {
            completionHandler([])
            return
        }
        let identifier = request.identifier
        Task { @MainActor in
            let active = DoseReminders.shared.isCurrent(identifier)
            completionHandler(active ? [.banner, .sound] : [])
        }
    }
}

@MainActor
final class DoseReminders: ObservableObject {
    static let shared = DoseReminders()

    @Published private(set) var enabled = false
    @Published private(set) var snoozed: [String: Date] = [:]
    @Published private(set) var errorMessage: String?
    @Published private(set) var reviewID: String?

    private let center = UNUserNotificationCenter.current()
    private let delegate = ReminderDelegate()
    private let storageKey = "medication-reminders-v1"
    private var plan = ReminderPlan()
    private var pendingReview: String?
    private var ready = false
    private var revision = 0
    private var reconciling = false
    private var installed = false

    private init() {
        if let value = Keychain.get(storageKey), let data = Data(base64Encoded: value),
           let saved = try? JSONDecoder().decode(ReminderPlan.self, from: data) {
            if Keychain.get("token")?.hasPrefix(saved.petID + ".") == true {
                plan = saved
                publish()
            } else {
                remove(saved.ids)
                Keychain.set(nil, for: storageKey)
            }
        }
    }

    /// Called at launch so a notification tap can be handled before Face ID finishes.
    func install() {
        guard !installed else { return }
        installed = true
        center.delegate = delegate
        Task {
            await registerCategory()
            await clearOrphans()
        }
    }

    private func registerCategory() async {
        var categories = await center.notificationCategories()
        categories = categories.filter { $0.identifier != DoseAction.category }
        let review = UNNotificationAction(identifier: DoseAction.review, title: "Review doses",
                                          options: [.foreground, .authenticationRequired])
        let snooze = UNNotificationAction(identifier: DoseAction.snooze, title: "Remind in 25 min",
                                          options: [.authenticationRequired])
        let category = UNNotificationCategory(identifier: DoseAction.category,
            actions: [review, snooze], intentIdentifiers: [], options: [])
        categories.insert(category)
        center.setNotificationCategories(categories)
    }

    private func publish() {
        enabled = plan.automatic
        let now = Date()
        snoozed = plan.entries.compactMapValues { $0.snooze.flatMap { $0 > now ? $0 : nil } }
        if let pendingReview {
            if let id = plan.id(for: pendingReview) {
                if ready { reviewID = id }
            } else { consumeReview() }
        }
    }

    @discardableResult
    private func commit(_ next: ReminderPlan) -> Bool {
        let prior = plan
        let needsStorage = next.automatic || next.entries.values.contains { $0.snooze != nil }
        if needsStorage {
            guard let data = try? JSONEncoder().encode(next) else { return false }
            let value = data.base64EncodedString()
            if prior != next { Keychain.set(value, for: storageKey) }
            guard Keychain.get(storageKey) == value || prior == next else {
                remove(prior.ids.union(next.ids))
                plan = ReminderPlan()
                revision += 1
                publish()
                errorMessage = "Couldn’t save reminders. Reopen Upcoming to try again."
                return false
            }
        } else if prior.automatic || prior.entries.values.contains(where: { $0.snooze != nil }) {
            Keychain.set(nil, for: storageKey)
        }
        revision += 1
        remove(prior.ids.subtracting(next.ids))
        plan = next
        publish()
        return true
    }

    private func remove(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        center.removePendingNotificationRequests(withIdentifiers: Array(ids))
        center.removeDeliveredNotifications(withIdentifiers: Array(ids))
    }

    /// A crash or a restored device might leave alerts without their Keychain mapping.
    private func clearOrphans() async {
        let pending = await center.pendingNotificationRequests()
        let delivered = await center.deliveredNotifications()
        let identifiers = pending.map(\.identifier) + delivered.map { $0.request.identifier }
        remove(Set(identifiers.filter { $0.hasPrefix(ReminderPlan.prefix) }).subtracting(plan.ids))
    }

    func reset() {
        ready = false
        errorMessage = nil
        consumeReview()
        commit(ReminderPlan())
        Keychain.set(nil, for: storageKey)
        Task { await clearOrphans() }
    }

    func cancel(id: String) {
        guard plan.entries[id] != nil else { return }
        var updated = plan
        updated.remove(id: id)
        commit(updated)
    }

    /// A refresh never prompts for permission. Exclude every locally queued or disputed entry.
    func sync(_ snapshot: UpcomingSnapshot, excluding: Set<String> = []) async {
        guard Keychain.get("token")?.hasPrefix(snapshot.pet.id + ".") == true else { return }
        var updated = plan
        updated.update(from: snapshot, excluding: excluding)
        ready = true
        guard commit(updated) else { return }
        await reconcile()
    }

    func setEnabled(_ on: Bool) async {
        errorMessage = nil
        guard on else {
            var updated = plan
            updated.disable()
            commit(updated)
            return
        }
        guard ready, !plan.petID.isEmpty else {
            errorMessage = "Refresh this pet’s schedule before enabling reminders."
            return
        }
        let pet = plan.petID
        guard await permission(prompt: true), ready, pet == plan.petID else { return }
        var updated = plan
        updated.automatic = true
        guard commit(updated) else { return }
        await reconcile()
    }

    private func permission(prompt: Bool) async -> Bool {
        let status = await center.notificationSettings().authorizationStatus
        switch status {
        case .authorized, .provisional, .ephemeral: return true
        case .notDetermined where prompt:
            if (try? await center.requestAuthorization(options: [.alert, .sound])) == true { return true }
        default: break
        }
        errorMessage = "Allow notifications for KareySharey in Settings to get reminders."
        return false
    }

    func canSnooze(_ id: String) -> Bool {
        guard let entry = plan.entries[id] else { return false }
        return entry.due <= Date()
    }

    /// Explicit one-off snoozes are available even when automatic reminders are off.
    @discardableResult
    func snooze(_ id: String) async -> Bool {
        errorMessage = nil
        guard let current = plan.entries[id], canSnooze(id),
              await permission(prompt: true), plan.entries[id] == current,
              let candidate = plan.snoozeCandidate(id, now: Date()) else { return false }
        var updated = plan
        updated.replace(id, with: candidate)
        guard commit(updated) else { return false }
        let success = await add(candidate)
        if !success, plan.entries[id] == candidate {
            var reverted = plan
            reverted.replace(id, with: current)
            commit(reverted)
            await reconcile()
        }
        return success
    }

    func consumeReview() {
        reviewID = nil
        pendingReview = nil
    }

    fileprivate func isCurrent(_ requestID: String) -> Bool {
        plan.ids.contains(requestID) && Keychain.get("token")?.hasPrefix(plan.petID + ".") == true
    }

    fileprivate func handle(action: String, requestID: String) async {
        guard isCurrent(requestID), let id = plan.id(for: requestID) else { return }
        switch action {
        case DoseAction.snooze: _ = await snooze(id)
        case UNNotificationDefaultActionIdentifier, DoseAction.review:
            pendingReview = requestID
            publish()
        default: break
        }
    }

    private func reconcile() async {
        guard !reconciling else { return }
        reconciling = true
        defer { reconciling = false }
        // Permission and scheduling calls yield to notification actions. Start a new
        // pass if a dose changed so other medications still get their reminders.
        while true {
            let start = revision
            await schedulePass(start: start)
            if revision == start { return }
        }
    }

    private func schedulePass(start: Int) async {
        let pending = await center.pendingNotificationRequests()
        guard revision == start else { return }
        let ids = Set(pending.map(\.identifier).filter { $0.hasPrefix(ReminderPlan.prefix) })
        remove(ids.subtracting(plan.ids))
        let upcoming = plan.schedule(now: Date())
        guard plan.automatic || !upcoming.isEmpty else { return }
        let allowed = await permission(prompt: false)
        guard revision == start else { return }
        guard allowed else {
            var updated = plan
            updated.disable()
            commit(updated)
            return
        }
        for entry in upcoming where !ids.contains(entry.requestID) {
            guard revision == start else { return }
            _ = await add(entry)
        }
    }

    private func add(_ entry: ReminderPlan.Entry) async -> Bool {
        let delay = entry.fire.timeIntervalSinceNow
        guard delay > 0, isCurrent(entry.requestID) else { return false }
        let content = UNMutableNotificationContent()
        content.title = "Medication reminder"
        content.body = "Open Upcoming to review the schedule and last log."
        // Keep unchecked alerts live, but stack them together on the lock screen.
        content.threadIdentifier = DoseAction.category
        content.categoryIdentifier = DoseAction.category
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, delay), repeats: false)
        let request = UNNotificationRequest(identifier: entry.requestID, content: content, trigger: trigger)
        do {
            try await center.add(request)
            guard isCurrent(entry.requestID) else {
                remove([entry.requestID])
                return false
            }
            return true
        } catch {
            errorMessage = "A reminder couldn’t be scheduled. Check Upcoming."
            return false
        }
    }
}
