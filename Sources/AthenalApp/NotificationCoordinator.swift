import AppKit
import UserNotifications

@MainActor
final class NotificationCoordinator: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationCoordinator()

    var onSelectSession: ((String) -> Void)? {
        didSet {
            guard let pendingSessionID else { return }
            self.pendingSessionID = nil
            onSelectSession?(pendingSessionID)
        }
    }

    private var pendingSessionID: String?
    private var configured = false
    private let center = UNUserNotificationCenter.current()

    private override init() {
        super.init()
    }

    func configure() {
        guard !configured else { return }
        configured = true
        center.delegate = self
    }

    func requestAuthorizationIfNeeded() {
        Task { [center] in
            let settings = await center.notificationSettings()
            guard settings.authorizationStatus == .notDetermined else { return }
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
        }
    }

    func openSystemNotificationSettings() {
        guard let bundleIdentifier = Bundle.main.bundleIdentifier,
              let url = URL(
                  string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(bundleIdentifier)",
              )
        else { return }
        NSWorkspace.shared.open(url)
    }

    func deliver(sessionID: String, title: String, subtitle: String?, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        if let subtitle, !subtitle.isEmpty {
            content.subtitle = subtitle
        }
        content.body = body
        content.sound = .default
        content.userInfo = ["sessionID": sessionID]
        content.threadIdentifier = "athenal.session.\(sessionID)"
        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil,
        )
        center.add(request) { _ in }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void,
    ) {
        completionHandler([.banner, .sound])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void,
    ) {
        let sessionID = response.notification.request.content.userInfo["sessionID"] as? String
        Task { @MainActor [weak self] in
            NSApp.activate(ignoringOtherApps: true)
            guard let self, let sessionID else { return }
            if let onSelectSession = self.onSelectSession {
                onSelectSession(sessionID)
            } else {
                self.pendingSessionID = sessionID
            }
        }
        completionHandler()
    }
}
