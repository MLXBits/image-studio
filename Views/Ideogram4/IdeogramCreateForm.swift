import SwiftUI

/// The bbox canvas's create popover for an Ideogram 4 element: a type, the
/// visible text for a text element, and a description. Add (⌘↵) hands the new
/// element to `commit`.
struct IdeogramCreateForm: View {
    let bbox: [Int]
    let commit: (IdeogramCaptionElement) -> Void
    let cancel: () -> Void

    @State private var type: IdeogramElementType = .obj
    @State private var text: String = ""
    @State private var desc: String = ""
    /// Add or Cancel ran: the form has handed back what it holds.
    @State private var isFinished = false
    @FocusState private var isTextFocused: Bool

    private var isDescEmpty: Bool {
        desc.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("New Element").font(.headline)

            Picker("Type", selection: $type) {
                Text("Object").tag(IdeogramElementType.obj)
                Text("Text").tag(IdeogramElementType.text)
            }
            .pickerStyle(.segmented)

            if type == .text {
                LabeledContent("Text") {
                    TextField("visible text...", text: $text)
                        .textFieldStyle(.roundedBorder)
                        .frame(minWidth: 200)
                        .focused($isTextFocused)
                }
            }

            LabeledContent("Description") {
                TextField("describe the element...", text: $desc)
                    .textFieldStyle(.roundedBorder)
                    .frame(minWidth: 200)
            }

            BBoxCreateFormButtons(canAdd: !isDescEmpty, add: add) {
                isFinished = true
                cancel()
            }
        }
        .padding()
        .frame(width: 280)
        .onAppear { isTextFocused = type == .text }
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
        var el = IdeogramCaptionElement(type: type, bbox: bbox, desc: desc)
        if type == .text && !text.isEmpty {
            el.text = text
        }
        commit(el)
    }
}
