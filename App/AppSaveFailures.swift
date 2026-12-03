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

    /// The first failure to show. Setting nil dismisses every one: they stay
    /// dismissed until their save works and fails again.
    var alert: AppAlert? {
        get {
            histories.lazy.compactMap(\.saveFailure.alert).first
                ?? (settings.isSettingsWindowOpen ? nil : settings.saveAlert)
                ?? loraLibrary.saveFailure.alert
        }
        nonmutating set {
            guard newValue == nil else { return }
            for history in histories {
                history.saveFailure.alert = nil
            }
            if !settings.isSettingsWindowOpen {
                settings.saveAlert = nil
            }
            loraLibrary.saveFailure.alert = nil
        }
    }

    var alertBinding: Binding<AppAlert?> {
        Binding(get: { alert }, set: { alert = $0 })
    }

    /// Whether any save is still failing.
    var isFailing: Bool {
        histories.contains { $0.saveFailure.isFailing }
            || settings.profileSaveFailure.isFailing
            || settings.settingsSaveFailure.isFailing
            || loraLibrary.saveFailure.isFailing
    }

    /// Shows the first failing save's alert again.
    func showDetails() {
        if let history = histories.first(where: { $0.saveFailure.isFailing }) {
            history.saveFailure.reopen()
        } else if settings.profileSaveFailure.isFailing {
            settings.profileSaveFailure.reopen()
        } else if settings.settingsSaveFailure.isFailing {
            settings.settingsSaveFailure.reopen()
        } else {
            loraLibrary.saveFailure.reopen()
        }
    }
}

/// Shown under the top bar while a save keeps failing after its alert was
/// dismissed, so a failure that loses changes at quit stays in view (HIG-W5-11).
struct SaveFailureBanner: View {
    let failures: AppSaveFailures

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
                Button("Details…") { failures.showDetails() }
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
