import SwiftUI

/// The Style section every prompt family's panel shows above its prompt: the
/// active templates as chips, and the picker popover. The pool is global, so a
/// template made in one panel is there in the others.
struct StyleSection: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.undoManager) private var undoManager

    @State private var showingPicker = false
    /// Waits for the template popover to close, then becomes `edit`.
    @State private var pendingEdit: TemplateEditRequest?
    @State private var edit: TemplateEditRequest?

    var body: some View {
        SectionContainerView(
            title: "Style",
            info: "Stacks preset style additions on your prompt — lighting, camera," +
                " detail level, shot type. Select multiple. Applied at generation time;" +
                " your prompt text stays clean."
        ) {
            row
        }
    }

    private var row: some View {
        HStack(alignment: .center, spacing: 6) {
            // StyleChips is a single stable view at this position so the popover
            // anchor survives the empty → active transition without dismissing.
            StyleChips(showingPicker: $showingPicker)
                .popover(isPresented: $showingPicker) { picker }
                .restoresFocus(afterPopover: showingPicker)
                // Generate ▸ Style Templates… (HIG-W2-05).
                .focusedSceneValue(\.promptTemplates, MenuBarAction { showingPicker = true })
        }
        // The edit sheet is asked for as the popover closes, never from inside
        // it (HIG-W4-04). Save replaces the template it edits, or adds a new one.
        .onChange(of: showingPicker) { _, showing in
            guard !showing, let request = pendingEdit else { return }
            pendingEdit = nil
            edit = request
        }
        .sheet(item: $edit) { request in
            TemplateEditSheet(template: request.template, libraryPath: settings.outputDir) { saved in
                if let index = settings.customTemplates.firstIndex(where: { $0.id == saved.id }) {
                    settings.customTemplates[index] = saved
                } else {
                    settings.customTemplates.append(saved)
                }
            }
        }
    }

    private var picker: some View {
        PromptTemplatePickerView(undoManager: undoManager) { template in
            pendingEdit = TemplateEditRequest(template: template)
            showingPicker = false
        }
        .environment(settings)
    }
}
