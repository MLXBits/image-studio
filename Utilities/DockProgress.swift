import AppKit

/// How far the queue has got, for the bar on the Dock icon (HIG-W5-16). The
/// HIG keeps a badge for unread notifications, so the remaining work shows as
/// a bar instead; the Dock menu says the count.
///
/// The bar fills with the images landed out of everything queued since every
/// queue was last empty. Jobs added mid-run grow the total, so the bar can
/// step back, as a Downloads stack's does.
struct DockProgress: Equatable {
    /// The landings counted when work began, or nil while every queue is empty.
    private var baseline: Int?
    /// The share done, from 0 to 1, or nil when there is nothing to show.
    private(set) var fraction: Double?

    /// `imagesLeft` is every queue's images still to make; `landed` counts
    /// every image any runner has landed this launch, and only grows.
    /// `isRunning` is false while jobs only wait: left from the last launch, or
    /// between two jobs. The bar hides then, and keeps its start.
    mutating func update(imagesLeft: Int, landed: Int, isRunning: Bool) {
        guard imagesLeft > 0 else {
            baseline = nil
            fraction = nil
            return
        }
        guard isRunning else {
            fraction = nil
            return
        }
        let start = baseline ?? landed
        baseline = start
        let done = max(landed - start, 0)
        fraction = Double(done) / Double(done + imagesLeft)
    }
}

/// Keeps the Dock icon's progress bar on the queue. Owned by the app, not a
/// window: jobs keep running with the main window closed.
final class DockProgressTile {
    /// What the bar reads from the queues; see ``DockProgress/update(imagesLeft:landed:isRunning:)``.
    struct Reading {
        let imagesLeft: Int
        let landed: Int
        let isRunning: Bool
    }

    private let read: () -> Reading
    private var progress = DockProgress()
    private var view: DockProgressView?

    /// `read` reads observable queue state; the bar follows its changes.
    /// Built in `App.init`, before `NSApp` exists, so the first update waits
    /// for the app to run.
    init(read: @escaping () -> Reading) {
        self.read = read
        Task { @MainActor [weak self] in self?.update() }
    }

    private func update() {
        // Not up yet: the dock tile belongs to `NSApp`. Try again next turn.
        guard NSApp != nil else {
            Task { @MainActor [weak self] in self?.update() }
            return
        }
        let state = withObservationTracking {
            read()
        } onChange: { [weak self] in
            // Fires once, before the change lands: read it on the next turn, then track again.
            Task { @MainActor in self?.update() }
        }
        let before = progress
        progress.update(imagesLeft: state.imagesLeft, landed: state.landed, isRunning: state.isRunning)
        guard progress != before else { return }
        show(progress.fraction)
    }

    private func show(_ fraction: Double?) {
        let tile = NSApp.dockTile
        if let fraction {
            let view = view ?? DockProgressView(frame: NSRect(origin: .zero, size: tile.size))
            self.view = view
            view.fraction = fraction
            if tile.contentView !== view {
                tile.contentView = view
            }
        } else {
            tile.contentView = nil
        }
        tile.display()
    }
}

/// The app icon with a progress bar across its foot.
final class DockProgressView: NSView {
    var fraction: Double = 0 {
        didSet { needsDisplay = true }
    }

    override func draw(_: NSRect) {
        NSApp.applicationIconImage?.draw(in: bounds)
        let height = max(bounds.height * 0.09, 6)
        let width = bounds.width * 0.62
        let track = NSRect(x: (bounds.width - width) / 2, y: bounds.height * 0.18, width: width, height: height)
        let trackPath = NSBezierPath(roundedRect: track, xRadius: height / 2, yRadius: height / 2)
        NSColor.black.withAlphaComponent(0.55).setFill()
        trackPath.fill()

        let inset = max(height * 0.18, 1)
        let inner = track.insetBy(dx: inset, dy: inset)
        if fraction > 0 {
            // At least a round dot, so the first image shows.
            let filled = max(inner.width * min(fraction, 1), inner.height)
            let bar = NSRect(x: inner.minX, y: inner.minY, width: filled, height: inner.height)
            NSColor.controlAccentColor.setFill()
            NSBezierPath(roundedRect: bar, xRadius: inner.height / 2, yRadius: inner.height / 2).fill()
        }
        NSColor.white.withAlphaComponent(0.85).setStroke()
        trackPath.lineWidth = max(height * 0.08, 1)
        trackPath.stroke()
    }
}
