@testable import MLXBits_Image_Studio
import Testing

@Suite("Background signals")
struct BackgroundSignalsTests {
    private func completed(_ family: ModelFamily = .flux, images: Int, newest: String? = nil) -> JobFinish {
        JobFinish(family: family, outcome: .completed(images: images, newestImage: newest))
    }

    private func failed(_ family: ModelFamily = .flux, _ summary: String = "Out of memory.", images: Int = 0) -> JobFinish {
        JobFinish(family: family, outcome: .failed(summary: summary, images: images))
    }

    /// The note after recording `finishes` in order, as the notifier does.
    private func note(after finishes: [JobFinish], imagesQueued: Int = 0) -> FinishNote {
        var tally = FinishTally()
        for finish in finishes {
            tally.record(finish)
        }
        return BackgroundSignals.note(for: finishes[finishes.count - 1], tally: tally, imagesQueued: imagesQueued)
    }

    @Test func aCompletedJobCountsItsImages() {
        let one = note(after: [completed(.krea2, images: 1)])
        #expect(one.title == "Krea 2 finished")
        #expect(one.body == "1 image saved.")
        #expect(note(after: [completed(images: 4)]).body == "4 images saved.")
        #expect(note(after: [completed(images: 0)]).body == "The job finished.")
    }

    @Test func aFailedJobShowsItsSummary() {
        let text = note(after: [failed(.qwen21, "ValueError: bad size")])
        #expect(text.title == "Qwen Image 2.1 failed")
        #expect(text.body == "ValueError: bad size")
        #expect(text.isAlerting)
        #expect(text.target == .queue(.qwen21))
    }

    @Test func aRunOfFailuresSoundsOnce() {
        #expect(note(after: [failed()], imagesQueued: 3).isAlerting)
        #expect(!note(after: [failed(), failed()], imagesQueued: 2).isAlerting)
        // The last one, with the queue empty, sums the queue up with a sound.
        let last = note(after: [failed(), failed(), failed()])
        #expect(last.isAlerting)
        #expect(last.body == "Out of memory. 3 jobs failed.")
    }

    @Test func aLoneFailedBatchStillSaysWhatItSaved() {
        let text = note(after: [failed(.krea2, "Disk full.", images: 3)])
        #expect(text.body == "Disk full. 3 images saved. 1 job failed.")
        #expect(note(after: [failed(.krea2, "Disk full.")]).body == "Disk full.")
    }

    @Test func aFailedBatchCountsTheImagesItSaved() {
        let text = note(after: [completed(images: 2), failed(.krea2, "Disk full.", images: 3)])
        #expect(text.title == "Krea 2 failed")
        #expect(text.body == "Disk full. 5 images saved. 1 job failed.")
    }

    @Test func whileTheQueueRunsTheUpdateIsQuietAndSaysWhatIsLeft() {
        let text = note(after: [completed(images: 2), completed(.zimage, images: 2)], imagesQueued: 6)
        #expect(text.title == "Z-Image finished")
        #expect(text.body == "4 images saved. 6 images to go.")
        #expect(!text.isAlerting)
    }

    @Test func anEmptyQueueSumsUpWithASound() {
        let text = note(after: [completed(images: 4), failed(), completed(images: 6, newest: "/lib/b.png")])
        #expect(text.title == "Queue finished")
        #expect(text.body == "10 images saved. 1 job failed.")
        #expect(text.isAlerting)
    }

    @Test func oneJobAloneKeepsItsFamilyInTheTitle() {
        let text = note(after: [completed(.krea2, images: 3)])
        #expect(text.title == "Krea 2 finished")
        #expect(text.isAlerting)
    }

    @Test func aClickShowsTheNewestImage() {
        let text = note(after: [completed(images: 1, newest: "/lib/a.png"), completed(images: 1, newest: "/lib/b.png")])
        #expect(text.target == .image("/lib/b.png"))
        // A job with no path keeps the last one a job saved.
        #expect(note(after: [completed(images: 1, newest: "/lib/a.png"), completed(images: 0)]).target == .image("/lib/a.png"))
        #expect(note(after: [completed(images: 0)]).target == nil)
    }

    @Test func aClickAfterAnyFailureShowsThatFamilysQueue() {
        let text = note(after: [failed(.zimage), completed(images: 2, newest: "/lib/a.png")], imagesQueued: 1)
        #expect(text.target == .queue(.zimage))
        #expect(text.body == "2 images saved. 1 job failed. 1 image to go.")
    }

    @Test func theTargetSurvivesTheNotificationsUserInfo() {
        for target in [FinishNote.Target.image("/lib/a b.png"), .queue(.krea2)] {
            let request = NotificationTarget.request(from: NotificationTarget.userInfo(for: target))
            switch target {
            case let .image(path): #expect(request == .image(path))
            case let .queue(family): #expect(request == .familyQueue(family))
            }
        }
        #expect(NotificationTarget.request(from: NotificationTarget.userInfo(for: nil)) == nil)
    }

    @Test func aBatchCountsDownItsImages() {
        #expect(BackgroundSignals.imagesLeft(seedCount: 10, landed: 0) == 10)
        #expect(BackgroundSignals.imagesLeft(seedCount: 10, landed: 4) == 6)
        #expect(BackgroundSignals.imagesLeft(seedCount: 10, landed: 10) == 0)
    }

    @Test func aSingleSeedJobIsOneImage() {
        #expect(BackgroundSignals.imagesLeft(seedCount: 0, landed: 0) == 1)
        #expect(BackgroundSignals.imagesLeft(seedCount: 1, landed: 0) == 1)
        #expect(BackgroundSignals.imagesLeft(seedCount: 1, landed: 1) == 0)
    }
}

@Suite("Dock progress")
struct DockProgressTests {
    @Test func anEmptyQueueShowsNoBar() {
        var progress = DockProgress()
        progress.update(imagesLeft: 0, landed: 7, isRunning: true)
        #expect(progress.fraction == nil)
    }

    @Test func theBarFillsWithTheImagesLandedSinceWorkBegan() {
        var progress = DockProgress()
        // Seven images landed in an earlier run; they don't count.
        progress.update(imagesLeft: 4, landed: 7, isRunning: true)
        #expect(progress.fraction == 0)
        progress.update(imagesLeft: 3, landed: 8, isRunning: true)
        #expect(progress.fraction == 0.25)
        progress.update(imagesLeft: 1, landed: 10, isRunning: true)
        #expect(progress.fraction == 0.75)
        progress.update(imagesLeft: 0, landed: 11, isRunning: true)
        #expect(progress.fraction == nil)
    }

    @Test func jobsAddedMidRunGrowTheTotal() {
        var progress = DockProgress()
        progress.update(imagesLeft: 2, landed: 0, isRunning: true)
        progress.update(imagesLeft: 1, landed: 1, isRunning: true)
        #expect(progress.fraction == 0.5)
        progress.update(imagesLeft: 7, landed: 1, isRunning: true)
        #expect(progress.fraction == 0.125)
    }

    @Test func theNextRunStartsFromEmpty() {
        var progress = DockProgress()
        progress.update(imagesLeft: 2, landed: 0, isRunning: true)
        progress.update(imagesLeft: 0, landed: 2, isRunning: true)
        progress.update(imagesLeft: 3, landed: 2, isRunning: true)
        #expect(progress.fraction == 0)
    }

    @Test func jobsLeftWaitingFromTheLastLaunchShowNoBar() {
        var progress = DockProgress()
        progress.update(imagesLeft: 3, landed: 0, isRunning: false)
        #expect(progress.fraction == nil)
        // Started later, the bar counts from then.
        progress.update(imagesLeft: 3, landed: 0, isRunning: true)
        #expect(progress.fraction == 0)
    }

    @Test func theGapBetweenJobsKeepsTheStart() {
        var progress = DockProgress()
        progress.update(imagesLeft: 2, landed: 4, isRunning: true)
        progress.update(imagesLeft: 1, landed: 5, isRunning: false)
        #expect(progress.fraction == nil)
        progress.update(imagesLeft: 1, landed: 5, isRunning: true)
        #expect(progress.fraction == 0.5)
    }

    @Test func aFailedJobShrinksTheTotal() {
        var progress = DockProgress()
        progress.update(imagesLeft: 4, landed: 0, isRunning: true)
        progress.update(imagesLeft: 3, landed: 1, isRunning: true)
        // The next job, two images, failed without landing any.
        progress.update(imagesLeft: 1, landed: 1, isRunning: true)
        #expect(progress.fraction == 0.5)
    }
}
