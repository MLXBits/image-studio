import AppKit
import SwiftUI

extension View {
    /// Puts the window's keyboard focus back where it was when the popover bound
    /// to `isPresented` closes. Without it, SwiftUI moves focus to the window's
    /// first control (the toolbar's Hide Parameters button) as a popover goes.
    func restoresFocus(afterPopover isPresented: Bool) -> some View {
        modifier(PopoverFocusRestorer(isPresented: isPresented))
    }
}

private struct PopoverFocusRestorer: ViewModifier {
    let isPresented: Bool
    @State private var saved = SavedFocus()

    func body(content: Content) -> some View {
        content.onChange(of: isPresented) { _, presented in
            if presented {
                saved.capture()
            } else {
                saved.restore()
            }
        }
    }
}

/// The key window's first responder as a popover opens.
@MainActor
private final class SavedFocus {
    private static func refocus(_ window: NSWindow, to saved: NSResponder?) {
        // A click that closed the popover by landing in another text field keeps it.
        let current = typingView(of: window.firstResponder)
        if current is NSText || current is NSTextField, current !== saved {
            return
        }
        if let view = saved as? NSView, view.window === window {
            window.makeFirstResponder(view)
        } else {
            // Nothing had focus, or it has gone: the window itself, with no ring.
            window.makeFirstResponder(nil)
        }
    }

    /// The view that takes typing: a text field's editing goes through the shared
    /// field editor, which stands in for the field only while it edits, so read
    /// the field through it.
    private static func typingView(of responder: NSResponder?) -> NSResponder? {
        if let editor = responder as? NSTextView, editor.isFieldEditor {
            return editor.delegate as? NSResponder
        }
        return responder
    }

    private weak var window: NSWindow?
    private weak var responder: NSResponder?
    private var observer: NSObjectProtocol?

    /// Called as the popover is asked for, while its host window is still key.
    func capture() {
        removeObserver()
        window = NSApp.keyWindow
        // The field itself, not the field editor: the editor lets go of it
        // when editing ends, which can happen before the popover closes.
        responder = Self.typingView(of: window?.firstResponder)
    }

    /// Restores once the host window is key again: at once, or when a sheet
    /// the popover's close asked for (a template edit) has gone.
    func restore() {
        guard let window else { return }
        if window.isKeyWindow {
            refocusAfterUpdate(window)
            return
        }
        removeObserver()
        observer = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.removeObserver()
                self?.refocusAfterUpdate(window)
            }
        }
    }

    /// Waits a turn, so SwiftUI's own focus pass for the window has run first.
    private func refocusAfterUpdate(_ window: NSWindow) {
        let saved = responder
        _ = Task { Self.refocus(window, to: saved) }
    }

    private func removeObserver() {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
        observer = nil
    }

    isolated deinit {
        removeObserver()
    }
}
