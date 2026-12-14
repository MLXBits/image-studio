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

        init(parent: FolderComboField) {
            self.parent = parent
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let box = notification.object as? NSComboBox else { return }
            parent.text = box.stringValue
        }

        func comboBoxSelectionDidChange(_ notification: Notification) {
            // `stringValue` isn't updated yet here; the selected item is.
            guard let box = notification.object as? NSComboBox,
                  let item = box.objectValueOfSelectedItem as? String else { return }
            parent.text = item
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
        box.setAccessibilityLabel(String(localized: "Output folder"))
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
        if box.stringValue != text {
            box.stringValue = text
        }
        if box.placeholderString != placeholder {
            box.placeholderString = placeholder
        }
    }
}
