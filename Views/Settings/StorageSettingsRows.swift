import SwiftUI

/// Settings ▸ Downloads ▸ Hugging Face: where models and mflux's converted
/// weights live. Picker-only in the App Store build, where empty means inside
/// the app's container (spec §4).
struct StorageSettingsRows: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var s = settings
        VStack(alignment: .leading, spacing: 4) {
            Text("Models folder")
            PathField(
                title: "Models folder",
                placeholder: placeholder(dmgDefault: "~/.cache/huggingface"), path: $s.hfHome,
                browse: { Task { await chooseFolder(for: \.hfHome, title: "Choose Models Folder", start: modelsStart) } },
                onReset: { s.hfHome = "" }
            )
            Text(BuildFlavor.isAppStore
                ? String(localized: """
                Where models are downloaded. Choose your \(Terms.huggingFace) cache (~/.cache/huggingface) \
                to share models with other tools.
                """, comment: "Settings: the models folder's description (App Store build)")
                : String(
                    localized: "Where \(Terms.huggingFace) caches downloaded model files. Default: ~/.cache/huggingface",
                    comment: "Settings: the models folder's description"
                ))
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)

        VStack(alignment: .leading, spacing: 4) {
            Text("Converted weights folder")
            PathField(
                title: "Converted weights folder",
                placeholder: placeholder(dmgDefault: "~/Library/Caches/mflux"), path: $s.mfluxCacheDir,
                browse: {
                    Task { await chooseFolder(for: \.mfluxCacheDir, title: "Choose mflux Cache Directory", start: nil) }
                },
                onReset: { s.mfluxCacheDir = "" }
            )
            Text(BuildFlavor.isAppStore
                ? "Where mflux stores converted weight files."
                : "Where mflux stores converted weight files. Default: ~/Library/Caches/mflux")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    /// The current models folder, or the person's Hugging Face cache when there is one.
    private var modelsStart: URL? {
        settings.hfHome.isEmpty
            ? FileAccessPath.existingHuggingFaceCache()
            : URL(fileURLWithPath: settings.hfHome, isDirectory: true)
    }

    /// The DMG's field shows the default it falls back to when empty.
    private func placeholder(dmgDefault: String) -> String {
        BuildFlavor.isAppStore ? String(localized: "Inside the app (default)") : dmgDefault
    }

    private func chooseFolder(
        for field: ReferenceWritableKeyPath<AppSettings, String>, title: String, start: URL?
    ) async {
        if let path = await GrantingPanel.chooseFolder(
            title: title, startingAt: start, showsHiddenFiles: start != nil, access: settings.fileAccess
        ) {
            settings[keyPath: field] = path
        }
    }
}
