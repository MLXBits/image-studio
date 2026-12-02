import AppKit
import SwiftUI

extension KeyboardShortcutCatalog {
    static let showHelp = Binding(key: "?", modifiers: .command)
}

/// The whole Help menu (HIG-W2-02, HIG-W2-13, HIG-W9-08). It replaces SwiftUI's
/// default "MLXBits Image Studio Help" item, which shows "Help isn't available"
/// without a Help Book. The system search field stays at the top.
struct HelpCommands: Commands {
    let settings: AppSettings

    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some Commands {
        CommandGroup(replacing: .help) {
            Button("MLXBits Image Studio Help") { NSWorkspace.shared.open(AppLinks.help) }
                .keyboardShortcut(KeyboardShortcutCatalog.showHelp)
            Button("Keyboard Shortcuts") {
                if KeyboardShortcutsView.isOpen {
                    dismissWindow(id: KeyboardShortcutsView.windowID)
                } else {
                    openWindow(id: KeyboardShortcutsView.windowID)
                }
            }
            .keyboardShortcut(KeyboardShortcutCatalog.showShortcuts)

            Divider()

            Button("Send Feedback…") { NSWorkspace.shared.open(AppLinks.feedback) }
            Button("Privacy Policy") { NSWorkspace.shared.open(AppLinks.privacyPolicy) }
            // The bundled runtime's third-party notices (spec §2).
            Button("Acknowledgements") {
                if let url = settings.toolchain.acknowledgementsURL {
                    NSWorkspace.shared.open(url)
                }
            }
            .disabled(settings.toolchain.acknowledgementsURL == nil)
        }
    }
}
