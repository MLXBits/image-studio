import SwiftUI

// MARK: - Sections the family panels share

/// The Prompt section of a panel with plain prompts: the prompt, an optional
/// negative prompt, and the scenario and history buttons. Krea 2 and Z-Image
/// draw theirs with it.
struct PromptSection: View {
    /// The end of every family's prompt help.
    static let wildcardHelp = "Wildcards: {red|black|white} makes Generate run one job per option "
        + "(up to 10), in order. Smaller groups cycle; a batch count overrides."

    @Binding var prompt: String
    @Binding var negativePrompt: String
    /// The family's own help, before ``wildcardHelp``.
    let info: String
    let tokenSoftCap: Int?
    let showsNegativePrompt: Bool
    /// Whether the job sends the negative prompt, so a template's negative text is applied.
    let sendsNegativePrompt: Bool
    let negativePromptHint: String

    @Environment(AppSettings.self) private var settings

    var body: some View {
        SectionContainerView(title: "Prompt", info: info + "\n\n" + Self.wildcardHelp) {
            GrowingPromptField(
                text: $prompt,
                placeholder: "Describe your image…",
                label: "Prompt",
                hint: "Describe the image you want to generate",
                ghostSuffix: PromptStyling.positiveGhost(settings.activeTemplates, prompt: prompt),
                tokenSoftCap: tokenSoftCap
            )
            if showsNegativePrompt {
                GrowingPromptField(
                    text: $negativePrompt,
                    placeholder: "Negative prompt (optional)…",
                    label: "Negative prompt",
                    hint: negativePromptHint,
                    ghostSuffix: PromptStyling.negativeGhost(
                        settings.activeTemplates, negative: negativePrompt, sendsNegativePrompt: sendsNegativePrompt
                    )
                )
            }
        } accessory: {
            PromptAccessoryButtons(prompt: $prompt)
        }
    }
}

/// The scenario generator and prompt history buttons in a Prompt section's header.
/// The generator's Use and Queue go to the main window, which owns its panel.
struct PromptAccessoryButtons: View {
    @Binding var prompt: String

    @Environment(\.undoManager) private var undoManager

    var body: some View {
        // Explicit HStack: the accessory slot right-aligns its content as a
        // whole; a bare two-view tuple would spread across the row.
        HStack(spacing: 6) {
            ScenarioGeneratorButton()
            PromptHistoryButton {
                PromptReplacement.replace(
                    $prompt, with: $0,
                    name: String(localized: "Use Prompt from History", comment: "Undo action name"),
                    undoManager: undoManager
                )
            }
        }
    }
}

/// Puts text in a prompt field as one step Edit ▸ Undo takes back. The field's
/// own text undo can't: the text view doesn't record a change made through its
/// binding.
enum PromptReplacement {
    static func replace(_ prompt: Binding<String>, with text: String, name: String, undoManager: UndoManager?) {
        let old = prompt.wrappedValue
        guard text != old else { return }
        prompt.wrappedValue = text
        UndoRegistration.register(
            undoManager, name: name,
            undo: { prompt.wrappedValue = old },
            redo: { prompt.wrappedValue = text }
        )
    }
}

/// The Folder section: the board new images are saved in.
struct FolderSection: View {
    @Binding var board: String
    @Environment(GalleryStore.self) private var gallery

    var body: some View {
        SectionContainerView(
            title: "Folder",
            info: "Organizes generated images into named subfolders inside your output "
                + "directory. Leave as Default to keep everything in one place."
        ) {
            FolderComboBox(
                text: $board,
                options: gallery.boards.filter { $0 != "Default" },
                placeholder: "Default"
            )
            .accessibilityLabel("Output folder")
            .accessibilityHint("Subfolder name for organizing generated images")
        }
    }
}

/// The guidance slider, 1 to 15 in steps of 0.5, with its value beside it.
struct GuidanceSlider: View {
    @Binding var guidance: Double
    let hint: String

    var body: some View {
        HStack(spacing: 6) {
            Slider(value: $guidance, in: 1.0 ... 15.0, step: 0.5)
                .accessibilityLabel("Guidance")
                .accessibilityValue(DisplayNumber.text(guidance, fractionDigits: 1))
                .accessibilityHint(hint)
            SliderValueField(value: $guidance, range: 1.0 ... 15.0, step: 0.5, fractionDigits: 1, label: "Guidance value")
        }
    }
}
