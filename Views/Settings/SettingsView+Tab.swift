import Foundation

extension SettingsView {
    /// The raw values are on disk (`@AppStorage("settingsTab")`); the UI shows `title`.
    nonisolated enum SettingsTab: String, CaseIterable, Identifiable {
        case generation = "Generation"
        case models = "Models"
        case loras = "LoRAs"
        case downloads = "Downloads"
        case promptAssistant = "Prompt Assistant"
        case advanced = "Advanced"
        var id: String {
            rawValue
        }

        /// The tab's name in the tab bar and in every Settings path (``SettingsPath``).
        var title: String {
            switch self {
            case .generation: String(localized: "Generation", comment: "Settings tab")
            case .models: String(localized: "Models", comment: "Settings tab")
            case .loras: String(localized: "LoRAs", comment: "Settings tab")
            case .downloads: String(localized: "Downloads", comment: "Settings tab")
            case .promptAssistant: String(localized: "Prompt Assistant", comment: "Settings tab")
            case .advanced: String(localized: "Advanced", comment: "Settings tab")
            }
        }
    }
}
