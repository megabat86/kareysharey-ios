import Foundation
enum UNNotificationSetting { case enabled, disabled, notSupported }

// Only the surface used by ReminderNotifications. No OS requests or permissions.
let UNNotificationDefaultActionIdentifier = "default"
enum Presentation { case banner, sound }
typealias UNNotificationPresentationOptions = Set<Presentation>
struct UNNotificationAction: Hashable {
    enum Option { case foreground, authenticationRequired }
    let identifier: String
    let title: String
    let options: Set<Option>
}
struct UNNotificationCategory: Hashable {
    let identifier: String
    let actions: [UNNotificationAction]
    let intentIdentifiers: [String]
    let options: Set<String>
}
final class UNMutableNotificationContent {
    enum Sound { case `default`, defaultCritical }
    enum Level { case active, timeSensitive, critical }
    var interruptionLevel = Level.active
    var sound: Sound?
    var title = "", subtitle = "", body = "", categoryIdentifier = "", threadIdentifier = ""
    var userInfo: [AnyHashable: Any] = [:]
}
protocol UNNotificationTrigger {}
struct UNTimeIntervalNotificationTrigger: UNNotificationTrigger {
    let timeInterval: TimeInterval
    let repeats: Bool
}
struct UNCalendarNotificationTrigger: UNNotificationTrigger {
    let dateMatching: DateComponents
    let repeats: Bool
}
struct UNNotificationRequest {
    let identifier: String
    let content: UNMutableNotificationContent
    let trigger: UNNotificationTrigger
}
struct UNNotification {
    let request: UNNotificationRequest
    let date: Date
}
struct UNNotificationResponse {
    let notification: UNNotification
    let actionIdentifier: String
}
protocol UNUserNotificationCenterDelegate: AnyObject {
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void)
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void)
}
@MainActor
final class UNUserNotificationCenter {
    enum Status { case authorized, provisional, ephemeral, notDetermined, denied }
    enum Permission { case alert, sound, criticalAlert }
    var timeSensitiveSetting = UNNotificationSetting.disabled
    var criticalAlertSetting = UNNotificationSetting.disabled
    static let singleton = UNUserNotificationCenter()
    static func current() -> UNUserNotificationCenter { singleton }
    weak var delegate: UNUserNotificationCenterDelegate?
    var categories = Set<UNNotificationCategory>()
    var onRegistration: (() -> Void)?
    var pending: [String: UNNotificationRequest] = [:]
    var delivered: [String: UNNotification] = [:]
    var authorizationStatus = Status.authorized
    var prompts = 0
    func notificationSettings() async -> UNUserNotificationCenter { self }
    func requestAuthorization(options: Set<Permission>) async throws -> Bool { prompts += 1; return true }
    func notificationCategories() async -> Set<UNNotificationCategory> { categories }
    func setNotificationCategories(_ value: Set<UNNotificationCategory>) {
        categories = value
        onRegistration?()
        onRegistration = nil
    }
    func pendingNotificationRequests() async -> [UNNotificationRequest] { Array(pending.values) }
    func deliveredNotifications() async -> [UNNotification] { Array(delivered.values) }
    func removePendingNotificationRequests(withIdentifiers ids: [String]) { for id in ids { pending[id] = nil } }
    func removeDeliveredNotifications(withIdentifiers ids: [String]) { for id in ids { delivered[id] = nil } }
    func add(_ request: UNNotificationRequest) async throws { pending[request.identifier] = request }
}
