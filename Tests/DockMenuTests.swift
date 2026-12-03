import AppKit
@testable import MLXBits_Image_Studio
import Testing

/// The Dock menu: progress and Stop while a job runs, and always Show Queue (HIG-W2-04).
@MainActor
struct DockMenuTests {
    private func model(running: Bool, imagesLeft: Int, onStop: @escaping () -> Void = {}) -> DockMenuModel {
        let showQueue = {}
        return DockMenuModel(isRunning: { running }, imagesLeft: { imagesLeft }, stop: onStop, showQueue: showQueue)
    }

    @Test func idleShowsOnlyShowQueue() {
        let menu = DockMenu.menu(for: model(running: false, imagesLeft: 0))
        #expect(menu.items.map(\.title) == ["Show Queue"])
    }

    @Test func aRunShowsItsProgressThenStop() {
        let menu = DockMenu.menu(for: model(running: true, imagesLeft: 3))
        #expect(menu.items.first?.title == "Generating: 3 images left")
        #expect(menu.items.first?.isEnabled == false)
        #expect(menu.items.map(\.title).contains("Stop"))
        #expect(menu.items.last?.title == "Show Queue")
    }

    @Test func oneImageLeftIsSingular() {
        #expect(DockMenu.status(isRunning: true, imagesLeft: 1) == "Generating: 1 image left")
    }

    @Test func aFinishingRunHasNoCount() {
        #expect(DockMenu.status(isRunning: true, imagesLeft: 0) == "Generating")
        #expect(DockMenu.status(isRunning: false, imagesLeft: 4) == nil)
    }

    @Test func stopStopsTheRun() throws {
        var stopped = false
        let menu = DockMenu.menu(for: model(running: true, imagesLeft: 2) { stopped = true })
        let stop = try #require(menu.items.first { $0.title == "Stop" })
        try NSApp.sendAction(#require(stop.action), to: stop.target, from: stop)
        #expect(stopped)
    }
}

/// Generate ▸ Generate Batch offers the batch button's sizes.
struct BatchSizesTests {
    @Test func presetSizesAreTheThreeFixedOnes() {
        #expect(BatchSizes.counts(preset: 5, custom: 7) == [3, 5, 10])
    }

    @Test func aCustomSizeComesLast() {
        #expect(BatchSizes.counts(preset: 0, custom: 7) == [3, 5, 10, 7])
    }

    @Test func aCustomSizeEqualToAFixedOneIsNotRepeated() {
        #expect(BatchSizes.counts(preset: 0, custom: 5) == [3, 5, 10])
    }
}
