import SwiftUI

/// A folder setting with Browse…. In the App Store build it's picker-only: a
/// typed path carries no sandbox grant (spec §4), so the path shows read-only,
/// with an × that resets it to the default. `title` names the field for
/// VoiceOver and Voice Control; the caller shows it (HIG-W9-04).
struct PathField: View {
    let title: LocalizedStringKey
    let placeholder: String
    @Binding var path: String
    let browse: () -> Void
    var onReset: (() -> Void)?

    var body: some View {
        HStack(spacing: 6) {
            if BuildFlavor.isAppStore {
                PathControlView(path: path, placeholder: placeholder)
                    .accessibilityLabel(title)
                if let onReset, !path.isEmpty {
                    Button(action: onReset) {
                        Image(systemName: Symbol.clear).foregroundStyle(.secondary)
                    }
                    .buttonStyle(.iconButtonCompact)
                    .help("Use the default")
                    .accessibilityLabel("Use the default")
                }
            } else {
                TextField(placeholder, text: $path)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel(title)
            }
            Button("Browse…", action: browse)
        }
    }
}

/// Under a field that takes either a Hugging Face repo ID or a local folder:
/// says when the folder typed there can't be opened. Only the App Store build
/// can fail this way: a typed path has no grant until it's chosen with the
/// field's button. The DMG's FileAccess reaches everything, so it never shows.
struct GrantHint: View {
    @Environment(AppSettings.self) private var settings
    let path: String
    var remedy = "Choose it with Browse… to give access."

    var body: some View {
        let trimmed = path.trimmingCharacters(in: .whitespaces)
        if FileAccessPath.isLocal(trimmed), !settings.fileAccess.canReach(trimmed) {
            StatusLabel("The app can't open this folder. \(remedy)", role: .warning, systemImage: "lock.fill")
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
