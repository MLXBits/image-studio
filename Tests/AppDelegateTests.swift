import AppKit
@testable import MLXBits_Image_Studio
import Testing

/// Closing the main window must not quit the app: queued jobs and downloads keep
/// running, and Window ▸ MLXBits Image Studio reopens it (App Review, guideline 4).
struct AppDelegateTests {
    @Test func closingTheLastWindowKeepsTheAppRunning() {
        #expect(!AppDelegate().applicationShouldTerminateAfterLastWindowClosed(NSApplication.shared))
    }

    @Test func quitsWithoutAskingWhenNothingRuns() {
        let delegate = AppDelegate()
        delegate.workInProgress = { QuitPrompt.Work(generating: false, downloads: 0) }
        #expect(delegate.applicationShouldTerminate(NSApplication.shared) == .terminateNow)
    }

    @Test func aNotificationClickedBeforeTheWindowAppearsWaitsForIt() {
        let delegate = AppDelegate()
        var opened: [MainWindowRequests.Request] = []
        delegate.openFromNotification(.image("/lib/a.png"))
        delegate.openMainWindow = { opened.append($0) }
        #expect(opened == [.image("/lib/a.png")])
        // Once the window has appeared, a click opens it at once, and the old one isn't repeated.
        delegate.openFromNotification(.queue)
        #expect(opened == [.image("/lib/a.png"), .queue])
    }
}

/// ⌘Q asks while quitting would stop a generation or a download (HIG-W1-08).
struct QuitPromptTests {
    @Test func nothingRunningAsksNothing() {
        #expect(QuitPrompt.text(for: .init(generating: false, downloads: 0)) == nil)
    }

    @Test func aGenerationAlone() {
        let text = QuitPrompt.text(for: .init(generating: true, downloads: 0))
        #expect(text?.message == "Quit while an image is generating?")
        #expect(text?.info == "Quitting stops the current generation.")
    }

    @Test func downloadsAloneSayTheyStartOver() {
        let one = QuitPrompt.text(for: .init(generating: false, downloads: 1))
        #expect(one?.message == "Quit while a download is running?")
        #expect(one?.info == "Quitting stops the download. The file it was writing starts over the next time.")
        let two = QuitPrompt.text(for: .init(generating: false, downloads: 2))
        #expect(two?.message == "Quit while 2 downloads are running?")
        #expect(two?.info == "Quitting stops 2 downloads. The files they were writing start over the next time.")
    }

    @Test func bothNameEverythingQuittingStops() {
        let text = QuitPrompt.text(for: .init(generating: true, downloads: 2))
        #expect(text?.message == "Quit while work is in progress?")
        let two = "Quitting stops the current generation and 2 downloads. The files they were writing start over the next time."
        #expect(text?.info == two)
        let one = QuitPrompt.text(for: .init(generating: true, downloads: 1))
        let single = "Quitting stops the current generation and 1 download. The file it was writing starts over the next time."
        #expect(one?.info == single)
    }
}
