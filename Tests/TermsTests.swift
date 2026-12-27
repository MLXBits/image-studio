@testable import MLXBits_Image_Studio
import Testing

/// The UI's vocabulary (GLOSSARY.md › Words in the UI): brand names and Settings
/// paths come from one place so they can't drift (HIG-W8-13).
struct TermsTests {
    @Test func settingsPathJoinsTabAndSections() {
        #expect(SettingsPath.text(.advanced) == "Settings ▸ Advanced")
        #expect(SettingsPath.text(.models, "Ideogram 4") == "Settings ▸ Models ▸ Ideogram 4")
    }

    /// `@AppStorage("settingsTab")` stores the raw value, so renaming one resets
    /// every user's last tab.
    @Test func settingsTabRawValuesAreOnDisk() {
        #expect(SettingsView.SettingsTab.allCases.map(\.rawValue) == [
            "Generation",
            "Models",
            "LoRAs",
            "Downloads",
            "Prompt Assistant",
            "Advanced",
        ])
    }

    @Test func brandTerms() {
        #expect(Terms.huggingFace == "Hugging Face")
        #expect(Terms.flux3 == "FLUX.3")
    }
}
