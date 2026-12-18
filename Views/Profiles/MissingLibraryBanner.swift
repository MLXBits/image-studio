import SwiftUI

/// Shown above the panes while the active profile's library folder is
/// missing — usually an unplugged drive. Generations fail until it's back.
struct MissingLibraryBanner: View {
    @Environment(ProfileStore.self) private var profiles
    @Environment(AppSettings.self) private var settings
    @State private var error: String?

    var body: some View {
        if profiles.isLibraryMissing {
            HStack(spacing: 8) {
                Image(systemName: "externaldrive.badge.exclamationmark")
                    .foregroundStyle(StatusRole.warning.color)
                    .font(.caption)
                    .accessibilityHidden(true)
                Text(error ?? message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .help("\(error ?? message)\n\nReconnect the drive it's on, or choose the folder again for this profile.")
                Spacer()
                Button("Retry") { profiles.refreshLibraryAvailability() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Button("Change Folder…") { Task { await changeFolder() } }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(profiles.switchBlockReason != nil)
            }
            .bannerRow()
            // Generations fail until it's fixed, so VoiceOver says so as it appears.
            .onAppear { AccessibilityNotification.Announcement(error ?? message).post() }
            .onChange(of: error ?? message) { _, text in AccessibilityNotification.Announcement(text).post() }
        }
    }

    private var message: String {
        profiles.libraryStatus == .noAccess
            ? "Choose the library folder again to give the app access: \(settings.outputDir)"
            : "Library folder not found: \(settings.outputDir)"
    }

    private func changeFolder() async {
        // The picker leaves other windows usable, so a profile switch can land
        // while it is up: the folder was chosen for this profile only.
        let profileID = profiles.activeProfileID
        guard let path = await LibraryFolderPanel.choose(
            title: "Choose Library Folder",
            message: "Images for “\(profiles.activeProfile?.name ?? "")” will be saved here.",
            near: settings.outputDir,
            access: profiles.fileAccess
        ), profiles.activeProfileID == profileID else { return }
        error = profiles.changeActiveLibrary(to: path)?.message
    }
}
