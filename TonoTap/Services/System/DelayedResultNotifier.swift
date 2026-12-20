import Foundation
import UserNotifications

protocol NotificationScheduling: Sendable {
    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool
    func add(_ request: UNNotificationRequest) async throws
}

struct SystemNotificationScheduler: NotificationScheduling {
    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool {
        try await UNUserNotificationCenter.current().requestAuthorization(options: options)
    }

    func add(_ request: UNNotificationRequest) async throws {
        try await UNUserNotificationCenter.current().add(request)
    }
}

@MainActor
enum DelayedResultNotifier {
    static var scheduler: NotificationScheduling = SystemNotificationScheduler()

    private static func makeContent() -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = L10n.t("Transcription ready", "النسخ جاهز")
        content.body = L10n.t("Transcription ready and copied to clipboard", "النسخ جاهز وتم نسخه إلى الحافظة")
        content.sound = .default
        return content
    }

    static func makeRequest() -> UNNotificationRequest {
        UNNotificationRequest(identifier: UUID().uuidString, content: makeContent(), trigger: nil)
    }

    @MainActor
    static func notifyDelayedSuccess(onLog: @escaping @MainActor @Sendable (String, LogEntry.Level) -> Void) async {
        let authorized: Bool
        do {
            authorized = try await scheduler.requestAuthorization(options: [.alert, .sound])
        } catch {
            onLog("Notification authorization failed: \(error.localizedDescription)", .warn)
            return
        }
        guard authorized else {
            onLog("Notifications are not authorized", .warn)
            return
        }
        do {
            let request = makeRequest()
            try await scheduler.add(request)
            onLog("Transcription ready and copied to clipboard", .ok)
        } catch {
            onLog("Failed to schedule notification: \(error.localizedDescription)", .warn)
        }
    }
}
