import AppKit
import UserNotifications

/// The Settings toggle for the job-finish notification, and the system
/// permission behind it (HIG-W5-14). The app asks in front only: at the first
/// Generate press of a launch, or when the toggle is turned on, never from the
/// background when a job finishes.
enum NotificationPermission {
    /// The toggle's `UserDefaults` key. On unless turned off.
    static let enabledKey = "notifyWhenJobsFinish"

    /// Whether a Generate press already asked this launch.
    private static var askedAtGenerate = false

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    /// System Settings ▸ Notifications, at this app's page.
    static var systemSettingsURL: URL? {
        let id = Bundle.main.bundleIdentifier ?? ""
        return URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)")
    }

    /// The first job queued in front with the toggle on asks, if the app never
    /// has. A scenario batch can queue from the background once its prompts are
    /// written: that one waits for the next. A test run never asks.
    static func askAtGenerate() {
        guard isEnabled, !askedAtGenerate, !TestHost.isActive, NSApp?.isActive == true else { return }
        askedAtGenerate = true
        Task { await askIfUndecided() }
    }

    /// Shows the system prompt, unless the person has already answered it, or
    /// the app left the front while the answer was being read.
    static func askIfUndecided() async {
        let center = UNUserNotificationCenter.current()
        guard await center.notificationSettings().authorizationStatus == .notDetermined,
              NSApp?.isActive == true else { return }
        // No `.badge`: the Dock icon shows a progress bar, not a count (HIG-W5-16).
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
    }

    static func status() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    static func isAllowed() async -> Bool {
        switch await status() {
        case .authorized, .provisional, .ephemeral: true
        default: false
        }
    }
}

/// What a click on the notification opens, carried in its `userInfo`.
nonisolated enum NotificationTarget {
    private static let imageKey = "image"
    private static let queueKey = "queue"

    static func userInfo(for target: FinishNote.Target?) -> [AnyHashable: Any] {
        switch target {
        case let .image(path): [imageKey: path]
        case let .queue(family): [queueKey: family.rawValue]
        case nil: [:]
        }
    }

    static func request(from userInfo: [AnyHashable: Any]) -> MainWindowRequests.Request? {
        if let path = userInfo[imageKey] as? String {
            return .image(path)
        }
        return (userInfo[queueKey] as? String).flatMap { ModelFamily(rawValue: $0) }.map { .familyQueue($0) }
    }
}

/// Opens the main window when the notification is clicked: on the newest
/// image, or on the failed job's queue (HIG-W5-15). Its callbacks arrive
/// off the main actor.
nonisolated final class NotificationClicks: NSObject, UNUserNotificationCenterDelegate {
    private let open: @MainActor @Sendable (MainWindowRequests.Request) -> Void

    init(open: @escaping @MainActor @Sendable (MainWindowRequests.Request) -> Void) {
        self.open = open
    }

    func userNotificationCenter(_: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              let request = NotificationTarget.request(from: response.notification.request.content.userInfo)
        else { return }
        await open(request)
    }

    /// In front, the window already shows the finish: no banner.
    func userNotificationCenter(_: UNUserNotificationCenter, willPresent _: UNNotification) async -> UNNotificationPresentationOptions {
        []
    }
}
