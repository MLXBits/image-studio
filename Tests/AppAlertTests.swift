import Foundation
@testable import MLXBits_Image_Studio
import Testing

/// Failure alerts say why in a sentence and alert once per run of failed saves.
struct AppAlertTests {
    private struct Opaque: Error {}

    private struct Described: LocalizedError {
        var errorDescription: String? {
            "The disk is full"
        }
    }

    @Test func aSystemReasonIsKeptAsASentence() {
        let error = CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: "/tmp/a.png"])
        let reason = AppAlert.reason(error)
        #expect(reason?.isEmpty == false)
        #expect(reason?.hasSuffix(".") == true)
    }

    @Test func aDescribedErrorGetsAFullStop() {
        #expect(AppAlert.reason(Described()) == "The disk is full.")
    }

    @Test func anErrorWithNothingToSayGivesNoReason() {
        #expect(AppAlert.reason(Opaque()) == nil)
    }

    @Test func sentencesSkipMissingParts() {
        #expect(AppAlert.sentences("One.", nil, "  ", "Two.") == "One. Two.")
    }

    @Test func aSaveThatKeepsFailingAlertsOnce() {
        var save = SaveFailure()
        let alert = AppAlert(title: "Couldn't Save", message: "No space.")
        save.failed(alert)
        #expect(save.alert == alert)

        save.alert = nil
        save.failed(alert)
        #expect(save.alert == nil)
        #expect(save.isFailing)

        save.succeeded()
        #expect(!save.isFailing)
        save.failed(alert)
        #expect(save.alert == alert)
    }

    @Test func detailsShowTheLatestFailureOnlyWhileSavesFail() {
        var save = SaveFailure()
        save.failed(AppAlert(title: "Couldn't Save", message: "First."))
        save.alert = nil
        let latest = AppAlert(title: "Couldn't Save", message: "Second.")
        save.failed(latest)
        save.reopen()
        #expect(save.alert == latest)

        save.succeeded()
        save.reopen()
        #expect(save.alert == nil)
    }

    @Test func anotherFileAlertsOnItsFirstFailure() {
        var save = SaveFailure()
        let first = AppAlert(title: "Couldn't Save", message: "Old profile.")
        save.failed(first)
        save.alert = nil
        save.retargeted()
        #expect(!save.isFailing)

        let next = AppAlert(title: "Couldn't Save", message: "New profile.")
        save.failed(next)
        #expect(save.alert == next)
    }

    @Test func dismissingAnAlertKeepsOneWithAnotherCause() throws {
        let full = CocoaError(.fileWriteOutOfSpace)
        let locked = CocoaError(.fileWriteNoPermission)
        var settings = SaveFailure()
        var profile = SaveFailure()
        var library = SaveFailure()
        settings.failed(.saveFailed("Couldn't Save Settings", error: full))
        library.failed(.saveFailed("Couldn't Save the LoRA Library", error: full))
        profile.failed(.saveFailed("Couldn't Save the Profile", error: locked, kept: AppAlert.keptUntilSwitch))

        let shown = try #require(settings.alert)
        settings.dismiss(shown)
        library.dismiss(shown)
        profile.dismiss(shown)
        #expect(settings.alert == nil)
        #expect(library.alert == nil)
        #expect(profile.alert?.message.hasSuffix(AppAlert.keptUntilSwitch) == true)
    }

    @Test func aSaveThatWorksTakesTheAlertAway() {
        var save = SaveFailure()
        save.failed(AppAlert(title: "Couldn't Save", message: "No space."))
        save.succeeded()
        #expect(save.alert == nil)
    }
}
