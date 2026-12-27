import Foundation
#if !canImport(Combine)
protocol ObservableObject: AnyObject {}
@propertyWrapper struct Published<Value> {
    var wrappedValue: Value
}
#endif

// Compile in place of the iOS adapters. No credentials, disk access or real alerts.
enum Keychain {
    static var values: [String: String] = [:]
    static var failWrites = false
    static func get(_ key: String) -> String? { values[key] }
    static func set(_ value: String?, for key: String) {
        if !failWrites || value == nil { values[key] = value }
    }
}

@MainActor
final class ReminderNotifications {
    static var requests: [String: LocalAlert] = [:]
    static var deliveredIDs: Set<String> = []
    static var allowed = true
    static var prompts = 0
    static var failNext = false
    static var beforeAdd: (() -> Void)?
    static var beforePermission: (() -> Void)?

    func install() {}
    func requestCriticalAlerts() async {}
    func permission(prompt: Bool) async -> ReminderAccess {
        if prompt { Self.prompts += 1 }
        let run = Self.beforePermission
        Self.beforePermission = nil
        run?()
        return ReminderAccess(allowed: Self.allowed, timeSensitive: .off, critical: .off)
    }
    func pending() async -> Set<String> { Set(Self.requests.keys) }
    func delivered() async -> Set<String> { Self.deliveredIDs }
    func clearDelivered(_ ids: Set<String>) { Self.deliveredIDs.subtract(ids) }
    func remove(_ ids: Set<String>) {
        for id in ids { Self.requests[id] = nil }
        Self.deliveredIDs.subtract(ids)
    }
    func add(_ alert: LocalAlert) async throws {
        let run = Self.beforeAdd
        Self.beforeAdd = nil
        run?()
        if Self.failNext {
            Self.failNext = false
            throw CancellationError()
        }
        Self.requests[alert.id] = alert
    }
}
