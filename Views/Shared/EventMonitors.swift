import AppKit

/// The local event monitors an image viewer installs while it is on screen:
/// its keys; pinch and ⌘-scroll turned into zoom; and scroll into pan, as in
/// Preview (HIG-W7-12). Hold one in `@State`, install in `onAppear` and call
/// ``removeAll()`` in `onDisappear`.
final class EventMonitors {
    /// What a scroll-wheel or pinch event over the image asks for.
    private enum Gesture {
        case zoom(CGFloat)
        case pan(CGSize)
    }

    /// A line-based mouse wheel's step, in points.
    private static let wheelLine: CGFloat = 16

    private static func gesture(of event: NSEvent) -> Gesture? {
        if event.type == .magnify {
            return .zoom(1 + event.magnification)
        }
        if event.modifierFlags.contains(.command) {
            guard event.scrollingDeltaY != 0 else { return nil }
            return .zoom(ScrollZoom.factor(deltaY: event.scrollingDeltaY, precise: event.hasPreciseScrollingDeltas))
        }
        let step: CGFloat = event.hasPreciseScrollingDeltas ? 1 : wheelLine
        return .pan(CGSize(width: event.scrollingDeltaX * step, height: event.scrollingDeltaY * step))
    }

    private var tokens: [Any] = []

    /// False until the first monitor is added, so a second `onAppear` adds none.
    var isInstalled: Bool {
        !tokens.isEmpty
    }

    /// Key-downs sent to `host`'s window. `handle` returns nil to consume one.
    func addKeys(host: WindowRef, _ handle: @escaping (NSEvent) -> NSEvent?) {
        add(matching: .keyDown) { event in
            host.owns(event) ? handle(event) : event
        }
    }

    /// Scroll-wheel and pinch events over `frame()` (in SwiftUI `.global` space)
    /// in `host`'s window: a pinch or ⌘-scroll as a zoom factor and the pointer's
    /// `.global` location, a plain scroll as a pan step. Those events are
    /// consumed, so the scroll views beneath do not also move.
    func addZoomAndPan(
        host: WindowRef,
        over frame: @escaping () -> CGRect,
        onZoom zoom: @escaping (CGFloat, CGPoint) -> Void,
        onPan pan: @escaping (CGSize) -> Void
    ) {
        add(matching: [.scrollWheel, .magnify]) { event in
            guard let pointer = EventLocationHitTest.globalPoint(of: event, in: host, inside: frame()) else { return event }
            switch Self.gesture(of: event) {
            case let .zoom(factor): zoom(factor, pointer)
            case let .pan(delta): pan(delta)
            case nil: break
            }
            return nil
        }
    }

    func removeAll() {
        tokens.forEach { NSEvent.removeMonitor($0) }
        tokens.removeAll()
    }

    private func add(matching mask: NSEvent.EventTypeMask, _ handler: @escaping (NSEvent) -> NSEvent?) {
        if let token = NSEvent.addLocalMonitorForEvents(matching: mask, handler: handler) {
            tokens.append(token)
        }
    }
}

/// Space and Return over an image overlay, when a focused button may be the
/// key's target instead of the overlay.
enum OverlayKeys {
    /// With Full Keyboard Access on, Space presses the focused button. The key is
    /// the overlay's when nothing else could own it: no first responder, the
    /// window, the gallery grid behind the overlay, or a text view (whose typing
    /// would land out of sight).
    static func focusedControlOwnsKey(in window: NSWindow?) -> Bool {
        guard NSApp.isFullKeyboardAccessEnabled, let window, let responder = window.firstResponder else { return false }
        return responder !== window && !(responder is NSCollectionView) && !(responder is NSTextView)
    }
}
