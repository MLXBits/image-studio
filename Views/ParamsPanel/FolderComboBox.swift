import AppKit
import SwiftUI

/// The output-folder field: a native combo box listing the existing folders,
/// with a clear button beside it and the name's problem under it.
struct FolderComboBox: View {
    @Binding var text: String
    let options: [String]
    var placeholder: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                FolderComboField(text: $text, options: options, placeholder: placeholder)
                    .frame(maxWidth: .infinity)

                if !text.isEmpty {
                    Button {
                        text = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.iconButton)
                    .iconLabel("Clear Folder")
                }
            }
            if let problem = BoardName.problem(text) {
                Text(problem)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct FolderComboField: NSViewRepresentable {
    final class Coordinator: NSObject, NSComboBoxDelegate {
        var parent: FolderComboField
        var items: [String] = []
        /// The last text this coordinator wrote to the binding, to tell the
        /// typing's own echo from a change made elsewhere (the clear button).
        var lastSent = ""

        init(parent: FolderComboField) {
            self.parent = parent
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let box = notification.object as? NSComboBox else { return }
            // The field editor holds what the user typed; inline completion is
            // applied to it after this fires, so this is the typed prefix.
            let typed = (notification.userInfo?["NSFieldEditor"] as? NSText)?.string ?? box.stringValue
            send(typed)
            // NSComboBox applies the inline completion after this fires. Once
            // it has, the binding follows what the field shows, so a Generate
            // pressed mid-completion files in "Portraits", not "Por". Deleting
            // the completion fires this again, and the read returns the prefix.
            DispatchQueue.main.async { [weak box] in
                guard let shown = box?.currentEditor()?.string else { return }
                self.send(shown)
            }
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            // Return or Tab accepts an inline completion: commit the full text.
            guard let box = notification.object as? NSComboBox else { return }
            send(box.stringValue)
        }

        func comboBoxSelectionDidChange(_ notification: Notification) {
            // `stringValue` isn't updated yet here; the selected item is.
            guard let box = notification.object as? NSComboBox,
                  let item = box.objectValueOfSelectedItem as? String else { return }
            send(item)
        }

        private func send(_ value: String) {
            lastSent = value
            if parent.text != value {
                parent.text = value
            }
        }
    }

    @Binding var text: String
    let options: [String]
    let placeholder: String

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSComboBox {
        let box = NSComboBox()
        box.completes = true
        box.usesDataSource = false
        box.numberOfVisibleItems = 10
        box.placeholderString = placeholder
        box.setAccessibilityLabel(String(localized: "Output folder", comment: "Accessibility name of the output folder combo box"))
        box.delegate = context.coordinator
        box.setContentHuggingPriority(.defaultLow, for: .horizontal)
        box.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return box
    }

    func updateNSView(_ box: NSComboBox, context: Context) {
        context.coordinator.parent = self
        let sorted = options.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        if context.coordinator.items != sorted {
            context.coordinator.items = sorted
            box.removeAllItems()
            box.addItems(withObjectValues: sorted)
        }
        // While the user types, the box is ahead of the binding (inline
        // completion), so writing back would cancel it. A binding change that
        // isn't our own echo (clear, replay) still applies.
        let editing = box.currentEditor() != nil
        if box.stringValue != text, !editing || text != context.coordinator.lastSent {
            box.stringValue = text
            context.coordinator.lastSent = text
        }
        if box.placeholderString != placeholder {
            box.placeholderString = placeholder
        }
    }
}
