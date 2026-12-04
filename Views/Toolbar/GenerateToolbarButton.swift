import SwiftUI

/// The main window's Generate, on the toolbar (HIG-W3-02, HIG-W3-06): the window's one
/// prominent button (HIG-W3-10), in the system accent. A plain `Button`, because only a
/// button takes the toolbar's prominent style; a split `Menu` draws untinted. The batch
/// sizes are ``GenerateBatchMenu``, beside it in the same toolbar item. Its shortcut shows in the
/// tooltip and the menu bar, never in the title.
struct GenerateToolbarButton: View {
    let title: GenerateTitle
    let isEnabled: Bool
    /// Why Generate can't run (`GenerateBlock.message`), or nil when it can.
    let blockMessage: LocalizedStringResource?
    let generate: () -> Void

    var body: some View {
        Button(action: generate) {
            Label(title.title, systemImage: "wand.and.stars")
        }
        // On the button itself: the toolbar's icon-only style overrides a style set on the label.
        .labelStyle(.titleAndIcon)
        .buttonStyle(.glassProminent)
        // A toolbar draws its items monochrome unless one opts in: the primary
        // action carries the system accent.
        .tint(.accentColor)
        .disabled(!isEnabled)
        .help(blockMessage.map { Text($0) } ?? Text("Generate (\(KeyboardShortcutCatalog.generate.symbols))"))
        .accessibilityHint(blockMessage.map { Text($0) } ?? Text(""))
    }
}

/// The chevron after Generate, in the same toolbar item: each size queues a batch of that
/// many random seeds, as Generate ▸ Generate Batch does. Disabled, not hidden, while a
/// seed is fixed, so the item keeps its width.
struct GenerateBatchMenu: View {
    let counts: [Int]
    /// The batch size ⌥⌘↵ makes.
    let shortcutCount: Int
    let isEnabled: Bool
    /// False while a seed is fixed: a batch needs random seeds.
    let seedIsRandom: Bool
    let generateBatch: (Int) -> Void

    var body: some View {
        Menu {
            // The size Settings picks shows ⌥⌘↵, as in Generate ▸ Generate Batch. Bound here
            // too, the window may take the key first: the menu is disabled whenever the
            // menu bar's item would be (`canGenerate`, and Compare via the toolbar item).
            ForEach(counts, id: \.self) { count in
                if count == shortcutCount {
                    Button("Generate \(count)") { generateBatch(count) }
                        .keyboardShortcut(KeyboardShortcutCatalog.generateBatch)
                } else {
                    Button("Generate \(count)") { generateBatch(count) }
                }
            }
        } label: {
            Label("Generate Batch", systemImage: "chevron.down")
        }
        // Its own glass beside Generate's: the toolbar item shares no capsule.
        .labelStyle(.iconOnly)
        .menuStyle(.button)
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .menuIndicator(.hidden)
        .disabled(!isEnabled || !seedIsRandom)
        .iconLabel(
            "Generate Batch",
            help: seedIsRandom ? "Generate a Batch" : "Batches use random seeds: clear the fixed seed first"
        )
    }
}
