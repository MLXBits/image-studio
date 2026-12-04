import SwiftUI

/// The main window's Generate, on the toolbar (HIG-W3-02, HIG-W3-06): a system split
/// button with the batch sizes while the seed is random, a plain button while it's fixed.
/// The window's one prominent button (HIG-W3-10). Its shortcut shows in the tooltip and
/// the menu, never in the title.
struct GenerateToolbarButton: View {
    let title: GenerateTitle
    let isEnabled: Bool
    /// Why Generate can't run (`GenerateBlock.message`), or nil when it can.
    let blockMessage: String?
    /// The batch sizes to offer, or nil with a fixed seed: no menu then.
    let batchCounts: [Int]?
    /// The batch size ⌥⌘↵ makes.
    let shortcutCount: Int
    let generate: () -> Void
    let generateBatch: (Int) -> Void

    var body: some View {
        control
            // On the control itself: the toolbar's icon-only style overrides a style set on the label.
            .labelStyle(.titleAndIcon)
            .buttonStyle(.glassProminent)
            .disabled(!isEnabled)
            .help(blockMessage.map { Text($0) } ?? Text("Generate (\(KeyboardShortcutCatalog.generate.symbols))"))
            .accessibilityHint(blockMessage.map { Text($0) } ?? Text(""))
    }

    @ViewBuilder private var control: some View {
        if let batchCounts {
            Menu {
                ForEach(batchCounts, id: \.self) { count in
                    if count == shortcutCount {
                        Button("Generate \(count)") { generateBatch(count) }
                            .keyboardShortcut(KeyboardShortcutCatalog.generateBatch)
                    } else {
                        Button("Generate \(count)") { generateBatch(count) }
                    }
                }
            } label: {
                label
            } primaryAction: {
                generate()
            }
        } else {
            Button(action: generate) { label }
        }
    }

    private var label: some View {
        Label(title.title, systemImage: "wand.and.stars")
    }
}
