import SwiftUI

/// The main window's view of every app-state save that can fail: each family's
/// queue history, settings and the profile, and the LoRA library. They share
/// one alert, so a full disk doesn't stack one alert per store (HIG-W4-15),
/// and while any keeps failing after its alert is dismissed, a banner says so
/// (HIG-W5-11). Settings' own failure shows in the Settings window while it is open.
struct AppSaveFailures {
    let settings: AppSettings
    let loraLibrary: LoraLibraryStore
    let histories: [JobHistoryFile]

    /// The first failure to show. Setting nil dismisses it and every other with
    /// the same cause, which stay dismissed until their save works and fails
    /// again; one with another cause shows next.
    var alert: AppAlert? {
        get {
            histories.lazy.compactMap(\.saveFailure.alert).first
                ?? (settings.isSettingsWindowOpen ? nil : settings.saveAlert)
                ?? loraLibrary.saveFailure.alert
        }
        nonmutating set {
            guard newValue == nil, let shown = alert else { return }
            for history in histories {
                history.saveFailure.dismiss(shown)
            }
            if !settings.isSettingsWindowOpen {
                settings.dismissSaveAlerts(like: shown)
            }
            loraLibrary.saveFailure.dismiss(shown)
        }
    }

    var alertBinding: Binding<AppAlert?> {
        Binding(get: { alert }, set: { alert = $0 })
    }

    /// Whether any save is still failing.
    var isFailing: Bool {
        histories.contains { $0.saveFailure.isFailing }
            || settings.isSaveFailing
            || loraLibrary.saveFailure.isFailing
    }

    /// Shows every failing save's alert again, one per cause. Settings shows its
    /// own while it is open, so `openSettings` brings it to the front.
    func showDetails(openSettings: () -> Void) {
        for history in histories {
            history.saveFailure.reopen()
        }
        settings.reopenSaveAlerts()
        loraLibrary.saveFailure.reopen()
        if settings.isSettingsWindowOpen, settings.isSaveFailing {
            openSettings()
        }
    }
}

/// Shown under the top bar while a save keeps failing after its alert was
/// dismissed, so a failure that loses changes at quit stays in view (HIG-W5-11).
struct SaveFailureBanner: View {
    let failures: AppSaveFailures

    @Environment(\.openSettings) private var openSettings

    var body: some View {
        if failures.isFailing, failures.alert == nil {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.yellow)
                    .font(.caption)
                    .accessibilityHidden(true)
                Text("Changes aren't being saved, so they'll be lost when you quit.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer()
                Button("Details…") { failures.showDetails { openSettings() } }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            .background(.bar)
            .overlay(alignment: .bottom) { Divider() }
            .onAppear {
                AccessibilityNotification.Announcement(
                    String(localized: "Changes aren't being saved, so they'll be lost when you quit.")
                ).post()
            }
        }
    }
}
