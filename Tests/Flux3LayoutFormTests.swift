import Foundation
@testable import MLXBits_Image_Studio
import Testing

/// The FLUX panel's layout boxes: one list for Generate and one for Edit, copied onto the job, with the upsampler
/// off while boxes exist and a note when the job's aspect differs from the one the boxes were drawn for.
struct Flux3LayoutFormTests {
    private static let generateBox = Flux3LayoutElement(tag: "cat", desc: "a cat", bbox: [100, 100, 500, 500])
    private static let editBox = Flux3LayoutElement(
        tag: "dog", desc: "a dog", action: .new, bbox: [200, 200, 600, 600]
    )

    private static func form(_ model: FluxModelVariant = .flux3Klein) -> ParamsPanelState {
        let form = ParamsPanelState()
        form.model = model
        form.prompt = "a panda"
        form.layout = [generateBox]
        form.editLayout = [editBox]
        return form
    }

    private static func settings() throws -> AppSettings {
        let stored = try JSONDecoder().decode(AppSettings.Stored.self, from: Data("{}".utf8))
        let settings = AppSettings(stored: stored)
        settings.suspendPersistence()
        return settings
    }

    @Test func makeJobCopiesModeList() {
        let form = Self.form()
        #expect(form.makeJob().layout == [Self.generateBox])
        form.isEditMode = true
        form.editImagePaths = ["/tmp/a.png"]
        #expect(form.makeJob().layout == [Self.editBox])
        #expect(form.activeLayout == [Self.editBox])
        form.activeLayout = []
        #expect(form.editLayout.isEmpty)
        #expect(form.layout == [Self.generateBox])
    }

    @Test func makeJobSendsNoLayoutForFlux2() {
        let form = Self.form(.flux2Klein4B)
        #expect(!form.showsLayout)
        #expect(form.makeJob().layout.isEmpty)
        #expect(!form.layoutBlocksUpsample)
    }

    @Test func customCheckpointFollowsItsBase() {
        let form = Self.form(.custom)
        form.customModelRepo = "me/tune"
        form.customBaseModel = .flux3KleinBase
        #expect(form.showsLayout)
        #expect(form.makeJob().layout == [Self.generateBox])
        form.customBaseModel = .flux2Klein4B
        #expect(!form.showsLayout)
        #expect(form.makeJob().layout.isEmpty)
    }

    @Test func layoutTurnsUpsampleOff() {
        let form = Self.form()
        form.upsamplePrompt = true
        form.routesToComfy = true
        #expect(form.layoutBlocksUpsample)
        #expect(!form.makeJob().upsamplePrompt)
        #expect(form.upsamplePrompt)
        form.layout = []
        #expect(form.makeJob().upsamplePrompt)
    }

    @Test func aspectChangeAddsNote() {
        let form = Self.form()
        #expect(
            form.makeJob(size: (1344, 768)).layoutNote
                == "Layout boxes were drawn for 1024×1024; this job is 1344×768, so they stretch to fit."
        )
        #expect(form.makeJob(size: (2048, 2048)).layoutNote == nil)
        #expect(form.makeJob().layoutNote == nil)
        form.isEditMode = true
        form.editImagePaths = ["/tmp/a.png"]
        #expect(form.makeJob(size: (1344, 768)).layoutNote == nil)
    }

    @Test func scenarioSizedJobCarriesLayoutAndNote() throws {
        let form = Self.form()
        let extracted = AspectDirective.extract(from: "a scene\n@aspect 16:9")
        let size = try #require(AspectDirective.size(
            ratio: extracted.ratio, width: form.width, height: form.height, constraints: .flux2
        ))
        let job = form.makeJob(resolvedPrompt: (extracted.prompt, ""), size: size)
        #expect(job.layout == [Self.generateBox])
        #expect(job.layoutNote?.hasPrefix("Layout boxes were drawn for 1024×1024; this job is") == true)
    }

    @Test func snapshotAndDefaultsRoundTripBothLists() throws {
        let settings = try Self.settings()
        let form = Self.form()
        settings.lastForms.flux = form.snapshot()
        #expect(settings.lastForms.flux.layout == [Self.generateBox])
        let restored = ParamsPanelState()
        restored.applyDefaults(settings: settings, library: LoraLibraryStore())
        #expect(restored.layout == [Self.generateBox])
        #expect(restored.editLayout == [Self.editBox])
    }

    @Test func defaultsDropBoxesTheSerializerWouldDrop() throws {
        let settings = try Self.settings()
        let invalid = Flux3LayoutElement(tag: "bad", desc: "x", bbox: [500, 100, 200, 400])
        let move = Flux3LayoutElement(
            tag: "cup", desc: "x", action: .move, bbox: [100, 100, 300, 300], sourceBBox: [500, 500, 700, 700]
        )
        var badSource = move
        badSource.tag = "lost"
        badSource.sourceBBox = [0, 0, 10]
        settings.lastForms.flux = FluxFormState(
            layout: [Self.generateBox, invalid], editLayout: [Self.editBox, invalid, move, badSource]
        )
        let restored = ParamsPanelState()
        restored.applyDefaults(settings: settings, library: LoraLibraryStore())
        #expect(restored.layout == [Self.generateBox])
        #expect(restored.editLayout == [Self.editBox, move])
    }

    @Test func emptyListsSnapshotAsNil() {
        let form = ParamsPanelState()
        #expect(form.snapshot().layout == nil)
        #expect(form.snapshot().editLayout == nil)
    }

    @Test func oldFormStateDecodes() throws {
        let state = try JSONDecoder().decode(FluxFormState.self, from: Data(#"{"prompt": "p"}"#.utf8))
        #expect(state.layout == nil)
        #expect(state.editLayout == nil)
        let settings = try Self.settings()
        settings.lastForms.flux = state
        let form = Self.form()
        form.applyDefaults(settings: settings, library: LoraLibraryStore())
        #expect(form.layout.isEmpty)
        #expect(form.editLayout.isEmpty)
    }
}
