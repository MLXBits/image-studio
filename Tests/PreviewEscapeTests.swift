import AppKit
@testable import MLXBits_Image_Studio
import Testing

/// Escape clears the preview unless what has the keyboard uses it (HIG-W2-15).
@MainActor
struct PreviewEscapeTests {
    private func window(focusing responder: NSView?) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
            styleMask: [.titled],
            backing: .buffered,
            defer: true
        )
        window.isReleasedWhenClosed = false
        if let responder {
            window.contentView?.addSubview(responder)
            window.makeFirstResponder(responder)
        }
        return window
    }

    @Test func escapeClearsThePreviewFromTheGallery() {
        #expect(PreviewEscape.clearsPreview(keyWindow: window(focusing: nil)))
        #expect(PreviewEscape.clearsPreview(keyWindow: nil))
    }

    @Test func theLayoutCanvasKeepsEscapeToDeselectItsBox() {
        #expect(!PreviewEscape.clearsPreview(keyWindow: window(focusing: KeyView())))
    }

    @Test func aTextEditKeepsEscapeToCancel() {
        #expect(!PreviewEscape.clearsPreview(keyWindow: window(focusing: NSTextView())))
    }

    /// SwiftUI's `List` is a table: the queue inspector's selection is the preview.
    @Test func aListKeepsEscape() {
        #expect(!PreviewEscape.clearsPreview(keyWindow: window(focusing: FocusableTable())))
    }

    @Test func aPanelKeepsEscape() {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.titled], backing: .buffered, defer: true)
        panel.isReleasedWhenClosed = false
        #expect(!PreviewEscape.clearsPreview(keyWindow: panel))
    }
}

/// A bare table refuses first responder until it is set up; a list in the app takes it.
private final class FocusableTable: NSTableView {
    override var acceptsFirstResponder: Bool {
        true
    }
}
