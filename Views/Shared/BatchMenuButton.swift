import AppKit
import SwiftUI

/// NSButton-backed drop-down menu button whose hit area matches its full visual frame.
/// SwiftUI's Menu hit-testing is AppKit-controlled and doesn't respect SwiftUI padding,
/// so this wrapper gives us reliable full-frame click targets.
struct BatchMenuButton: NSViewRepresentable {
    class Coordinator: NSObject {
        var parent: BatchMenuButton

        init(parent: BatchMenuButton) {
            self.parent = parent
        }

        @objc func clicked(_ sender: NSButton) {
            let menu = NSMenu()
            for count in parent.counts {
                let item = NSMenuItem(
                    title: "\(parent.action.verb) \(count)",
                    action: #selector(selected(_:)),
                    keyEquivalent: count == parent.shortcutCount ? "\r" : ""
                )
                if count == parent.shortcutCount {
                    item.keyEquivalentModifierMask = [.command, .option]
                }
                item.target = self
                item.tag = count
                menu.addItem(item)
            }
            menu.popUp(
                positioning: nil,
                at: NSPoint(x: 0, y: sender.bounds.height),
                in: sender
            )
        }

        @objc func selected(_ sender: NSMenuItem) {
            parent.onSelect(sender.tag)
        }
    }

    /// What a pick does: generate now, or queue (the Scenario Generator).
    enum Action {
        case generate, queue

        /// Leading word of each menu item — "Generate 5", "Queue 5".
        var verb: String {
            switch self {
            case .generate: "Generate"
            case .queue: "Queue"
            }
        }

        /// The button's tooltip and its name for VoiceOver.
        var help: LocalizedStringResource {
            switch self {
            case .generate: LocalizedStringResource("Generate a Batch", comment: "Tooltip: the chevron beside Generate")
            case .queue:
                LocalizedStringResource("Queue a Batch", comment: "Tooltip: the chevron beside Queue in the Scenario Generator")
            }
        }
    }

    let counts: [Int]
    let shortcutCount: Int
    let isDisabled: Bool
    var action: Action = .generate
    var onSelect: (Int) -> Void

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton()
        button.bezelStyle = .recessed
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleProportionallyDown
        button.contentTintColor = .white
        button.target = context.coordinator
        button.action = #selector(Coordinator.clicked(_:))
        // It opens a menu, so VoiceOver should say so.
        button.setAccessibilityRole(.menuButton)
        return button
    }

    func updateNSView(_ button: NSButton, context: Context) {
        button.isEnabled = !isDisabled
        context.coordinator.parent = self

        let config = NSImage.SymbolConfiguration(pointSize: 10, weight: .regular)
        let help = String(localized: action.help)
        button.image = NSImage(
            systemSymbolName: "chevron.down",
            accessibilityDescription: help
        )?.withSymbolConfiguration(config)
        button.toolTip = help
        button.setAccessibilityLabel(help)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }
}
