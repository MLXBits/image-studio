import AppKit
import SwiftUI

/// The arithmetic and the save rule behind ``SplitViewHook``.
nonisolated enum SplitWidth {
    /// The divider's position that leaves the gallery `galleryWidth` wide at the trailing end.
    static func dividerPosition(splitWidth: CGFloat, galleryWidth: CGFloat, dividerThickness: CGFloat) -> CGFloat {
        splitWidth - galleryWidth - dividerThickness
    }

    /// Whether a resize notification is VoiceOver or Switch Control moving the divider.
    /// The split view posts the same notification for layout: a window resize or a
    /// params toggle changes its width, then adjusts the panes at the new width while
    /// it settles; the queue's animation moves them in live resize; the hook moves the
    /// divider itself to restore. Any of those is `layoutUnderWay`. An assistive move
    /// is none of them, and keeps the split's width. A mouse drag is caught by its
    /// mouse-down instead, so without assistive tech running nothing here saves.
    static func isAssistiveMove(
        assistiveTechRunning: Bool,
        previousSplitWidth: CGFloat?,
        splitWidth: CGFloat,
        layoutUnderWay: Bool
    ) -> Bool {
        guard assistiveTechRunning, !layoutUnderWay, let previousSplitWidth else { return false }
        return abs(splitWidth - previousSplitWidth) < 0.5
    }

    /// A gallery width as stored: inside the gallery's range.
    static func savable(_ width: CGFloat) -> Double {
        Double(min(max(width, PaneLayout.galleryMin), PaneLayout.galleryMax))
    }
}

/// Reaches the `NSSplitView` behind the window's `HSplitView` from its gallery pane
/// (HIG-W1-01). It gives the panes their limits and holding priorities, so a window
/// resize goes to the preview, restores the gallery's saved width once, and saves the
/// width only when the user moves the divider, by mouse or assistive tech. AppKit keeps
/// the chosen width through a squeeze, so the width never needs restoring again.
/// If it can't find the split view, it does nothing and the split is plain SwiftUI.
struct SplitViewHook: NSViewRepresentable {
    static func dismantleNSView(_: HookView, coordinator: Coordinator) {
        coordinator.detach()
    }

    @Binding var savedGalleryWidth: Double
    /// The preview's minimum, which yields for the queue on a tight screen.
    let previewMinWidth: CGFloat

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> HookView {
        let view = HookView()
        view.coordinator = context.coordinator
        return view
    }

    func updateNSView(_: HookView, context: Context) {
        let coordinator = context.coordinator
        coordinator.savedWidth = savedGalleryWidth
        coordinator.save = { savedGalleryWidth = $0 }
        coordinator.setPreviewMinimum(previewMinWidth)
    }
}

extension SplitViewHook {
    final class HookView: NSView {
        weak var coordinator: Coordinator?

        private var enclosingSplitView: NSSplitView? {
            var view = superview
            while let current = view, !(current is NSSplitView) {
                view = current.superview
            }
            return view as? NSSplitView
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            // The split view adopts the pane in the same pass that adds it to the window.
            _ = Task { [weak self] in
                guard let self, let split = self.enclosingSplitView else { return }
                self.coordinator?.attach(to: split)
            }
        }

        /// Invisible plumbing: never take a click off the gallery.
        override func hitTest(_: NSPoint) -> NSView? {
            nil
        }
    }

    final class Coordinator {
        /// The gallery's stored width, restored once.
        var savedWidth: Double = 260
        var save: (Double) -> Void = { _ in }

        private weak var split: NSSplitView?
        private var observer: NSObjectProtocol?
        private var mouseMonitor: Any?
        private var previewMin: CGFloat = PaneLayout.previewMin
        private var restored = false
        private var previousSplitSize: CGSize?
        /// Layout notifications arrive for a moment after a width or minimum change.
        private var settleUntil = Date.distantPast
        /// The hook is moving the divider itself.
        private var adjusting = false
        /// A mouse drag of the divider, and the gallery's latest width during it.
        private var dragging = false
        private var dragWidth: CGFloat?

        private var galleryWidth: CGFloat? {
            split?.arrangedSubviews.last?.frame.width
        }

        func attach(to split: NSSplitView) {
            guard split !== self.split else { return }
            detach()
            self.split = split
            applyItemLimits()
            observer = NotificationCenter.default.addObserver(
                forName: NSSplitView.didResizeSubviewsNotification, object: split, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.subviewsResized() }
            }
            mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                MainActor.assumeIsolated { self?.mouseDown(event) }
                return event
            }
            restoreOnce()
        }

        func detach() {
            if let observer {
                NotificationCenter.default.removeObserver(observer)
            }
            if let mouseMonitor {
                NSEvent.removeMonitor(mouseMonitor)
            }
            observer = nil
            mouseMonitor = nil
            split = nil
        }

        func setPreviewMinimum(_ width: CGFloat) {
            guard abs(width - previewMin) >= 0.5 else { return }
            previewMin = width
            settle()
            applyItemLimits()
        }

        /// On the controller's items: a split view managed by one throws on
        /// `setHoldingPriority(_:forSubviewAt:)`. The item limits hold for drags,
        /// assistive moves and window resizes, where SwiftUI's frame limits don't.
        private func applyItemLimits() {
            guard let items = (split?.delegate as? NSSplitViewController)?.splitViewItems,
                  items.count == 2 else { return }
            // The gallery holds its width; the preview takes a window resize.
            items[0].holdingPriority = .init(250)
            items[1].holdingPriority = .init(260)
            items[0].minimumThickness = previewMin
            items[1].minimumThickness = PaneLayout.galleryMin
            items[1].maximumThickness = PaneLayout.galleryMax
        }

        private func restoreOnce() {
            guard !restored, let split, split.bounds.width > 0 else { return }
            restored = true
            let position = SplitWidth.dividerPosition(
                splitWidth: split.bounds.width,
                galleryWidth: CGFloat(savedWidth),
                dividerThickness: split.dividerThickness
            )
            adjusting = true
            split.setPosition(position, ofDividerAt: 0)
            adjusting = false
        }

        private func subviewsResized() {
            guard let split else { return }
            restoreOnce()
            let size = split.bounds.size
            // Any size change is layout: a height change too (a banner, the toolbar).
            if let previousSplitSize,
               abs(size.width - previousSplitSize.width) >= 0.5 || abs(size.height - previousSplitSize.height) >= 0.5 {
                settle()
            }
            let width = size.width
            let windowResizing = split.window?.inLiveResize == true
            if dragging {
                // Only the divider's own drag: a window resize is layout.
                if !windowResizing {
                    dragWidth = galleryWidth
                }
            } else if SplitWidth.isAssistiveMove(
                assistiveTechRunning: NSWorkspace.shared.isVoiceOverEnabled
                    || NSWorkspace.shared.isSwitchControlEnabled,
                previousSplitWidth: previousSplitSize?.width,
                splitWidth: width,
                layoutUnderWay: adjusting || Date.now < settleUntil || split.inLiveResize || windowResizing
            ), let galleryWidth {
                commit(galleryWidth)
            }
            previousSplitSize = size
        }

        /// A press on the divider itself starts a drag: the split view answers the
        /// hit test there, where each pane answers inside itself.
        private func mouseDown(_ event: NSEvent) {
            // A new press ends a drag the release check hasn't seen end yet: save it.
            if dragging, let dragWidth {
                commit(dragWidth)
            }
            dragging = false
            dragWidth = nil
            guard let split, event.window === split.window,
                  let hit = split.window?.contentView?.hitTest(event.locationInWindow),
                  hit === split || (hit.superview === split && !split.arrangedSubviews.contains(hit))
            else { return }
            dragging = true
            dragWidth = nil
            commitWhenReleased()
        }

        /// The split view tracks the drag in its own loop, which swallows the mouse-up,
        /// so the drag ends when the button is no longer down.
        private func commitWhenReleased() {
            _ = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(150))
                guard let self else { return }
                if NSEvent.pressedMouseButtons & 1 != 0 {
                    commitWhenReleased()
                    return
                }
                dragging = false
                if let dragWidth {
                    commit(dragWidth)
                }
                dragWidth = nil
            }
        }

        private func commit(_ width: CGFloat) {
            let value = SplitWidth.savable(width)
            guard abs(value - savedWidth) >= 0.5 else { return }
            savedWidth = value
            save(value)
        }

        private func settle() {
            settleUntil = Date.now.addingTimeInterval(0.5)
        }

        isolated deinit {
            detach()
        }
    }
}
