import SwiftUI

/// The bbox canvas's create popover for a FLUX 3 layout box: a tag, a description,
/// optional text to render, and in Edit the box's action. Add (⌘↵) hands the new
/// element to `commit`.
struct Flux3CreateForm: View {
    let isEdit: Bool
    let bbox: [Int]
    /// The boxes the new one joins: its tag must not repeat theirs.
    let existing: [Flux3LayoutElement]
    let commit: (Flux3LayoutElement) -> Void
    let cancel: () -> Void

    @State private var tag = ""
    @State private var desc = ""
    @State private var text = ""
    @State private var action: Flux3EditAction = .new
    @FocusState private var isDescFocused: Bool

    private var isDescEmpty: Bool {
        desc.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("New Box").font(.headline)

            if isEdit {
                Flux3ActionPicker(action: $action)
                    .pickerStyle(.segmented)
            }

            TextField("Description", text: $desc, prompt: Text("describe the element…"))
                .textFieldStyle(.roundedBorder)
                .focused($isDescFocused)
            TextField("Text to render", text: $text, prompt: Text("Text to render (optional)"))
                .textFieldStyle(.roundedBorder)
            LabeledContent("Tag") {
                TextField("Tag", text: $tag, prompt: Text(Flux3Layout.nextTag(in: existing)))
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.body, design: .monospaced))
            }
            .help("The prompt cites this box as <tag>.")

            BBoxCreateFormButtons(canAdd: !isDescEmpty, add: add, cancel: cancel)
        }
        .padding()
        .frame(width: 280)
        .onAppear { isDescFocused = true }
    }

    private func add() {
        guard !isDescEmpty else {
            cancel()
            return
        }
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let others = existing.map(\.tag)
        let rawTag = tag.trimmingCharacters(in: .whitespaces)
        var element = Flux3LayoutElement(
            tag: Flux3Layout.normalizedTag(rawTag.isEmpty ? Flux3Layout.nextTag(in: existing) : rawTag, among: others),
            desc: desc,
            text: trimmedText.isEmpty ? nil : trimmedText,
            // A Move is drawn where the element is now: that box becomes its source.
            action: isEdit ? (action == .move ? .keep : action) : nil,
            bbox: bbox
        )
        if isEdit, action == .move {
            element = Flux3Layout.changingAction(of: element, to: .move)
        }
        commit(element)
    }
}

/// The edit action's segmented or menu picker; the caller sets the style.
struct Flux3ActionPicker: View {
    @Binding var action: Flux3EditAction

    var body: some View {
        Picker("Action", selection: $action) {
            ForEach(Flux3EditAction.allCases, id: \.self) { action in
                Text(action.title).tag(action)
            }
        }
        .labelsHidden()
        .help("New adds an element, Remove takes one out, Move shifts one, and Keep pins one in place.")
    }
}

nonisolated extension Flux3EditAction {
    var title: String {
        switch self {
        case .new: "New"
        case .remove: "Remove"
        case .move: "Move"
        case .keep: "Keep"
        }
    }
}
