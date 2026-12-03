import SwiftUI

/// Shown under the top bar when Python can't run: a build without its runtime,
/// or a Custom Python that no longer exists. Generation fails until it's fixed.
struct ToolchainBanner: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openURL) private var openURL

    @ViewBuilder private var content: some View {
        if let problem = settings.toolchain.problem {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .font(.caption)
                    .accessibilityHidden(true)
                Text(problem.localizedDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    // The whole message, when one line cuts it short (HIG-W5-20).
                    .help(problem.localizedDescription)
                Spacer()
                switch problem {
                case .customPythonMissing:
                    Button("Open Settings") {
                        openSettings()
                        DispatchQueue.main.async {
                            NotificationCenter.default.post(name: .openSettingsAdvancedTab, object: nil)
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                case .runtimeMissing:
                    // Reinstalling is the fix, so offer where a fresh copy comes from.
                    Button(BuildFlavor.isAppStore ? "Open App Store" : "Download Latest Version") {
                        openURL(BuildFlavor.isAppStore ? AppLinks.appStore : AppLinks.latestRelease)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            .background(.bar)
            .overlay(alignment: .bottom) { Divider() }
            // Generations fail until it's fixed, so VoiceOver says so as it appears.
            .onAppear { AccessibilityNotification.Announcement(problem.localizedDescription).post() }
            .onChange(of: problem.localizedDescription) { _, text in AccessibilityNotification.Announcement(text).post() }
        }
    }

    var body: some View {
        content
            // A Custom Python can vanish while the app is in the background.
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                settings.refreshToolchain()
            }
    }
}
