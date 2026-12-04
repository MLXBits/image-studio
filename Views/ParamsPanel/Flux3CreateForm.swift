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
    /// Add or Cancel ran: the form has handed back what it holds.
    @State private var isFinished = false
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

            BBoxCreateFormButtons(canAdd: !isDescEmpty, add: add) {
                isFinished = true
                cancel()
            }
        }
        .padding()
        .frame(width: 280)
        .onAppear { isDescFocused = true }
        // A click outside closed the popover: keep what was typed (HIG-W4-22).
        .onDisappear {
            if !isFinished, !isDescEmpty {
                add()
            }
        }
    }

    private func add() {
        isFinished = true
        guard !isDescEmpty else {
            cancel()
            return
        }
        let draft = Flux3Layout.Draft(desc: desc, text: text, tag: tag, action: isEdit ? action : nil)
        commit(Flux3Layout.newElement(from: draft, bbox: bbox, existing: existing))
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
