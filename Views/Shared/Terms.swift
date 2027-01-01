import Foundation

/// Brand names the UI writes one way everywhere (GLOSSARY.md › Words in the UI).
/// They are never translated: interpolate them into a localized literal,
/// `Text("Set your \(Terms.huggingFace) token")`. The `drifting_term` lint rule
/// rejects their variants in string literals (HIG-W8-13).
nonisolated enum Terms {
    static let huggingFace = "Hugging Face"
    static let flux3 = "FLUX.3"
    static let kandinsky = "Kandinsky ImageSR"
}

/// A pointer into Settings, written "Settings ▸ Advanced ▸ Python". The tab's name
/// comes from the tab itself, so renaming a tab renames every pointer to it; the
/// separator lives only here.
nonisolated enum SettingsPath {
    /// `sections` are already localized: `SettingsPath.text(.advanced, String(localized: "Python"))`.
    static func text(_ tab: SettingsView.SettingsTab, _ sections: String...) -> String {
        let settings = String(localized: "Settings", comment: "First step of a Settings path, as in Settings ▸ Advanced")
        return ([settings, tab.title] + sections).joined(separator: " ▸ ")
    }
}
