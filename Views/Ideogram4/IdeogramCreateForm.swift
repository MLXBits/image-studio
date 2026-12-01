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

            HStack {
                Button("Cancel") { cancel() }
                Spacer()
                Button("Add") { add() }
                    .disabled(isDescEmpty)
                    .keyboardShortcut(KeyboardShortcutCatalog.addBox)
            }
        }
        .padding()
        .frame(width: 280)
        .onAppear { isTextFocused = type == .text }
    }

    private func add() {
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
