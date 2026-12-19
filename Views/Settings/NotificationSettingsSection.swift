import SwiftUI
import UserNotifications

/// Settings ▸ Generation ▸ Notifications: the job-finish notification's toggle,
/// and the way to System Settings, where macOS keeps the permission (HIG-W5-14).
struct NotificationSettingsSection: View {
    @AppStorage(NotificationPermission.enabledKey) private var isEnabled = true
    /// The system's answer, read when the section appears and whenever the app
    /// comes back to the front (the person may have changed it in System Settings).
    @State private var status: UNAuthorizationStatus?

    var body: some View {
        Section {
            Toggle("Notify when jobs finish in the background", isOn: $isEnabled)
                .onChange(of: isEnabled) { _, enabled in
                    guard enabled else { return }
                    Task {
                        await NotificationPermission.askIfUndecided()
                        status = await NotificationPermission.status()
                    }
                }
            if isEnabled, status == .denied {
                Label("Notifications for this app are off in System Settings.", systemImage: "bell.slash")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Notification Settings…") {
                    if let url = NotificationPermission.systemSettingsURL {
                        NSWorkspace.shared.open(url)
                    }
                }
                .help("Open this app's page in System Settings ▸ Notifications")
            }
        } header: {
            Text("Notifications")
        } footer: {
            Text(
                """
                One notification follows the queue while the app is in the background. \
                It plays a sound when every job has finished, and at the first failure. \
                The Dock icon shows the queue's progress either way.
                """
            )
            .font(.caption).foregroundStyle(.secondary)
        }
        .task { status = await NotificationPermission.status() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { status = await NotificationPermission.status() }
        }
    }
}
