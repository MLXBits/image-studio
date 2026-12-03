import Foundation
@testable import MLXBits_Image_Studio
import SwiftUI
import Testing

/// Undo of a replay (Remix, Apply Settings) puts the picker and the replayed
/// family's form back, and Redo puts the replay back. Each family's saved form
/// and seed are compared too, so a field `apply(metadata:)` gains without a
/// matching `ReplayFields` entry fails here.
@MainActor
struct ReplayUndoTests {
    private final class Armed {
        var observers: Set<ModelChangeObserver> = []
    }

    private let forms = FamilyForms()
    private let armed = Armed()

    private var replay: ReplayAction {
        let armed = armed
        return ReplayAction(
            forms: forms,
            suppressedModelObservers: Binding(get: { armed.observers }, set: { armed.observers = $0 })
        )
    }

    /// The family's whole visible state: its saved form, seed and the picker.
    private func state(_ saved: some Encodable, seed: Int) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data = (try? encoder.encode(saved)) ?? Data()
        let picker = forms.flux
        return "\(String(bytes: data, encoding: .utf8) ?? "") seed=\(seed) "
            + "model=\(picker.model) repo=\(picker.customModelRepo) base=\(picker.customBaseModel)"
    }

    private func undoAndRedo(_ sidecar: AnySidecar, state current: () -> String) throws {
        let start = current()
        let before = try #require(replay.capture(for: sidecar))
        replay(sidecar, mode: .applySettings)
        let replayed = current()
        let after = try #require(replay.capture(for: sidecar))
        #expect(replayed != start)
        #expect(!before.matches(after))

        armed.observers = []
        before.restore()
        #expect(current() == start)
        #expect(try #require(replay.capture(for: sidecar)).matches(before))

        after.restore()
        #expect(current() == replayed)
    }

    @Test func flux() throws {
        forms.flux.prompt = "before"
        forms.flux.seed = 7
        var meta = GenerationMetadata.from(job: FluxJob(model: .flux2Klein4B, prompt: "a cat"))
        meta.seed = 42
        try undoAndRedo(.flux(meta)) { state(forms.flux.snapshot(), seed: forms.flux.seed) }
    }

    @Test func ideogram4() throws {
        forms.ideogram4.plainPrompt = "before"
        var meta = Ideogram4Metadata.from(job: Ideogram4Job())
        meta.plainPrompt = "a sign"
        meta.seed = 42
        try undoAndRedo(.ideogram4(meta)) { state(forms.ideogram4.snapshot(), seed: forms.ideogram4.seed) }
    }

    @Test func krea2() throws {
        forms.krea2.prompt = "before"
        var meta = Krea2Metadata.from(job: Krea2Job(prompt: "a fox"))
        meta.seed = 42
        try undoAndRedo(.krea2(meta)) { state(forms.krea2.snapshot(), seed: forms.krea2.seed) }
    }

    @Test func zimage() throws {
        forms.zimage.prompt = "before"
        var meta = ZImageMetadata.from(job: ZImageJob(modelVariant: .zimage, prompt: "a hill"))
        meta.seed = 42
        try undoAndRedo(.zimage(meta)) { state(forms.zimage.snapshot(), seed: forms.zimage.seed) }
    }

    @Test func qwen21() throws {
        forms.qwen21.prompt = "before"
        var meta = Qwen21Metadata.from(job: Qwen21Job(prompt: "a bird"))
        meta.seed = 42
        try undoAndRedo(.qwen21(meta)) { state(forms.qwen21.snapshot(), seed: forms.qwen21.seed) }
    }

    /// Replaying an image onto a form that already holds its settings changes
    /// nothing, so there's no undo step to register.
    @Test func aReplayThatChangesNothingMatches() throws {
        let sidecar = AnySidecar.krea2(Krea2Metadata.from(job: Krea2Job(prompt: "a fox")))
        replay(sidecar, mode: .applySettings)
        let before = try #require(replay.capture(for: sidecar))
        replay(sidecar, mode: .applySettings)
        #expect(try #require(replay.capture(for: sidecar)).matches(before))
    }
}
