import AppKit

/// The target of an `NSMenuItem` that runs a closure.
private final class MenuAction: NSObject {
    private let block: () -> Void

    init(_ block: @escaping () -> Void) {
        self.block = block
    }

    @objc func run() {
        block()
    }
}

extension NSMenuItem {
    /// An item that runs `perform` when chosen. The item holds the closure's
    /// target, so the closure lives as long as the menu does.
    convenience init(title: String, perform: @escaping () -> Void) {
        let wrapper = MenuAction(perform)
        self.init(title: title, action: #selector(MenuAction.run), keyEquivalent: "")
        target = wrapper
        representedObject = wrapper
    }
}
