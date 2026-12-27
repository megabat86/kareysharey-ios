import Foundation
import UserNotifications

/// Keep the original identifiers so alerts issued before an upgrade still work.
private enum Action {
    static let dose = "com.kareysharey.dose.review"
    static let meal = "com.kareysharey.meal.review"
    static let later = "com.kareysharey.meal.later"
    static let snooze = "com.kareysharey.dose.later"
    static let review = "com.kareysharey.dose.open"
    static let categories = [dose, meal, later]
}

private final class ReminderDelegate: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let request = response.notification.request
        let action = response.actionIdentifier
        guard Action.categories.contains(request.content.categoryIdentifier),
              [Action.snooze, Action.review, UNNotificationDefaultActionIdentifier].contains(action) else {
            completionHandler()
            return
        }
        let id = request.identifier
        let date = response.notification.date
        Task { @MainActor in
            defer { completionHandler() }
            await DoseReminders.shared.handle(requestID: id, delivered: date, snooze: action == Action.snooze)
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let request = notification.request
        guard Action.categories.contains(request.content.categoryIdentifier) else {
            completionHandler([])
            return
        }
        let id = request.identifier
        Task { @MainActor in
            completionHandler(DoseReminders.shared.isCurrent(id) ? [.banner, .sound] : [])
        }
    }
}

@MainActor
final class ReminderNotifications {
    private let center = UNUserNotificationCenter.current()
    private let delegate = ReminderDelegate()

    func install() {
        center.delegate = delegate
        Task {
            var categories = await center.notificationCategories()
            categories = categories.filter { !Action.categories.contains($0.identifier) }
            for category in Action.categories {
                let review = UNNotificationAction(identifier: Action.review,
                    title: category == Action.dose ? "Review doses" : "Log meal",
                    options: [.foreground, .authenticationRequired])
                let snooze = UNNotificationAction(identifier: Action.snooze,
                    title: category == Action.dose ? "Remind in 25 min" : "Snooze meal",
                    options: [.authenticationRequired])
                categories.insert(UNNotificationCategory(identifier: category,
                    actions: category == Action.later ? [review] : [review, snooze],
                    intentIdentifiers: [], options: []))
            }
            center.setNotificationCategories(categories)
        }
    }

    func requestCriticalAlerts() async {
        #if KS_CRITICAL_ALERTS
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .criticalAlert])
        #endif
    }

    func permission(prompt: Bool) async -> ReminderAccess {
        var settings = await center.notificationSettings()
        if prompt && settings.authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
            settings = await center.notificationSettings()
        }
        func state(_ value: UNNotificationSetting) -> ReminderAccess.Setting {
            switch value {
            case .enabled: return .on
            case .disabled: return .off
            default: return .unavailable
            }
        }
        let allowed = [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus)
        #if KS_CRITICAL_ALERTS
        let critical = state(settings.criticalAlertSetting)
        #else
        let critical = ReminderAccess.Setting.unavailable
        #endif
        #if KS_TIME_SENSITIVE
        let timeSensitive = state(settings.timeSensitiveSetting)
        #else
        let timeSensitive = ReminderAccess.Setting.unavailable
        #endif
        return ReminderAccess(allowed: allowed, timeSensitive: timeSensitive, critical: critical)
    }

    func pending() async -> Set<String> {
        Set(await center.pendingNotificationRequests().map(\.identifier))
    }

    func delivered() async -> Set<String> {
        Set(await center.deliveredNotifications().map { $0.request.identifier })
    }

    func remove(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        center.removePendingNotificationRequests(withIdentifiers: Array(ids))
        center.removeDeliveredNotifications(withIdentifiers: Array(ids))
    }

    func clearDelivered(_ ids: Set<String>) {
        center.removeDeliveredNotifications(withIdentifiers: Array(ids))
    }

    /// Routing never depends on the visible text.
    func add(_ alert: LocalAlert) async throws {
        let content = UNMutableNotificationContent()
        if let notice = alert.notice {
            content.title = notice.title
            content.body = notice.body
        } else {
            // Keep a pre-upgrade dose active until this pet's next sync supplies names.
            guard !alert.isMeal else { throw CancellationError() }
            content.title = "Dose reminder"
            content.body = "Tap to review this dose."
        }
        content.threadIdentifier = alert.isMeal ? Action.meal : Action.dose
        content.sound = .default
        switch alert.priority {
        case .critical:
            content.interruptionLevel = .critical
            content.sound = .defaultCritical
        case .timeSensitive: content.interruptionLevel = .timeSensitive
        case .standard: content.interruptionLevel = .active
        }
        let trigger: UNNotificationTrigger
        switch alert.time {
        case .once(let fire):
            guard fire.timeIntervalSinceNow > 0 else { throw CancellationError() }
            content.categoryIdentifier = alert.isMeal ? (alert.notice?.followUp == true ? Action.later : Action.meal) : Action.dose
            trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, fire.timeIntervalSinceNow), repeats: false)
        case .daily(let minute):
            // One local wall-clock occurrence per meal per day. No nagging timer.
            content.categoryIdentifier = Action.meal
            let parts = DateComponents(hour: minute / 60, minute: minute % 60)
            trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: true)
        }
        try await center.add(UNNotificationRequest(identifier: alert.id, content: content, trigger: trigger))
    }
}
