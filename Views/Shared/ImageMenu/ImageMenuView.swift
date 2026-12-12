import SwiftUI

/// The image menu as SwiftUI context-menu content, for the detail pane, the job
/// preview, the viewer and Compare. The grid draws the same model with
/// ``ImageMenuNSMenu``.
struct ImageMenuView: View {
    let sections: [[ImageMenuEntry]]
    /// What Share offers: the images the menu acts on.
    let shareItems: [OutgoingImage]
    /// The surface's command for each action. An entry whose action has none is
    /// shown disabled.
    let command: (ImageMenuAction) -> (() -> Void)?

    var body: some View {
        ForEach(sections.indices, id: \.self) { index in
            if index > 0 {
                Divider()
            }
            ForEach(sections[index]) { entry in
                if entry.children.isEmpty {
                    leaf(entry)
                } else {
                    Menu(entry.title) {
                        ForEach(entry.children) { child in
                            if child.isSeparator {
                                Divider()
                            } else {
                                leaf(child)
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func leaf(_ entry: ImageMenuEntry) -> some View {
        let run = entry.action.flatMap { command($0) }
        if entry.action == .share {
            ShareLink(items: shareItems, preview: { SharePreview($0.previewName) }, label: { label(entry) })
                .disabled(shareItems.isEmpty)
        } else if let checked = entry.isChecked {
            // A checkmark on the current flag or rating. Choosing it again changes
            // nothing: the viewer's and Compare's flag commands toggle, as their keys do.
            Toggle(isOn: choice(checked: checked, run: run)) { Text(entry.title) }
                .disabled(run == nil)
        } else {
            Button { run?() } label: { label(entry) }
                .disabled(run == nil)
        }
    }

    /// A choice's checkmark: on at the current value; turning one on runs it.
    private func choice(checked: Bool, run: (() -> Void)?) -> Binding<Bool> {
        Binding(
            get: { checked },
            set: { isOn in
                guard isOn else { return }
                run?()
            }
        )
    }

    @ViewBuilder
    private func label(_ entry: ImageMenuEntry) -> some View {
        if let symbol = entry.systemImage {
            Label(entry.title, systemImage: symbol)
        } else {
            Text(entry.title)
        }
    }
}
