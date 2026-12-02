import Foundation
@testable import MLXBits_Image_Studio
import Testing

/// The job carries the FLUX 3 layout; every send site uses ``FluxJob/encodedPrompt``.
@MainActor
@Suite("FLUX 3 layout on the job")
struct Flux3LayoutJobTests {
    private static let note = "Layout note for the log"

    private let ctx = JobRunContext(
        seed: 1, outputFile: "/tmp/out.png",
        stepwiseDir: FileManager.default.temporaryDirectory, promptFile: nil, python: nil, baseModelSupported: nil
    )
    private let box = Flux3LayoutElement(tag: "obj1", desc: "a red cup", bbox: [100, 100, 500, 500])

    private var expected: String {
        Flux3Layout.prompt(caption: "a panda", elements: [box], isEdit: false)
    }

    private func settings() -> AppSettings {
        let s = AppSettings()
        s.suspendPersistence()
        s.modelDefaults = [:]
        s.mfluxCacheDir = FakeRuntime.tempDirectory("layout-defaults").path
        return s
    }

    private func job(_ model: FluxModelVariant = .flux3Klein) -> FluxJob {
        FluxJob(model: model, prompt: "a panda", layout: [box])
    }

    @Test func encodedPromptAddsLayoutForFlux3() {
        let j = job()
        #expect(j.prompt == "a panda")
        #expect(j.encodedPrompt == expected)
        #expect(j.encodedPrompt != "a panda")
    }

    @Test func encodedPromptIgnoresLayoutOnFlux2() {
        let j = job(.flux2Klein9B)
        #expect(j.encodedPrompt == "a panda")
    }

    @Test func customFlux3GetsLayout() {
        let j = FluxJob(model: .custom, customBaseModel: .flux3Klein, prompt: "a panda", layout: [box])
        #expect(j.encodedPrompt == expected)
        let j2 = FluxJob(model: .custom, customBaseModel: .flux2Klein9B, prompt: "a panda", layout: [box])
        #expect(j2.encodedPrompt == "a panda")
    }

    @Test func buildArgsSendsEncodedPrompt() throws {
        let j = job()
        let args = FluxRunnerSpec.buildArgs(job: j, ctx: ctx, settings: settings())
        let i = try #require(args.firstIndex(of: "--prompt"))
        #expect(args[i + 1] == j.encodedPrompt)
        #expect(args[i + 1] != j.prompt)
    }

    @Test func driverRequestSendsEncodedPrompt() throws {
        let j = job()
        let request = try #require(FluxRunnerSpec.driverRequest(job: j, ctx: ctx, settings: settings()))
        #expect(request.prompt == j.encodedPrompt)
        #expect(request.prompt != j.prompt)
    }

    @Test func comfyEncoderPromptIsEncoded() async throws {
        let j = job()
        let built = try #require(try await FluxRunnerSpec.comfyGraph(
            job: j, settings: comfySettings(configured: true), client: comfyClient()
        ))
        let raw = try #require(built.build(42) as? [String: Any])
        let texts = raw.values.compactMap { ($0 as? [String: Any])?["inputs"] as? [String: Any] }
            .compactMap { $0["text"] as? String }
        #expect(texts.contains(j.encodedPrompt))
    }

    @Test func copyKeepsLayoutAndNote() {
        let j = job()
        j.layoutNote = "note"
        let c = j.copy(seed: 7)
        #expect(c.layout == [box])
        #expect(c.layoutNote == "note")
    }

    @Test func oldJobJSONDecodesEmptyLayout() throws {
        let data = try JSONEncoder().encode(job())
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object.removeValue(forKey: "layout") != nil)
        let old = try JSONSerialization.data(withJSONObject: object)
        #expect(try JSONDecoder().decode(FluxJob.self, from: old).layout.isEmpty)
    }

    @Test func layoutRoundTripsThroughJobCodable() throws {
        let j = job()
        j.layoutNote = "transient"
        let back = try JSONDecoder().decode(FluxJob.self, from: JSONEncoder().encode(j))
        // Element ids are not coded, so compare the content.
        #expect(back.layout.map(\.tag) == ["obj1"])
        #expect(back.layout.first?.desc == "a red cup")
        #expect(back.layout.first?.bbox == [100, 100, 500, 500])
        #expect(back.layoutNote == nil)
    }

    private func occurrences(in log: String) -> Int {
        log.components(separatedBy: Self.note + "\n").count - 1
    }

    private func comfySettings(configured: Bool) -> AppSettings {
        let s = AppSettings()
        s.suspendPersistence()
        s.comfyUNet = [:]
        s.comfyClip = [:]
        s.comfyVae = [:]
        if configured {
            s.comfyUNet[FluxModelVariant.flux3Klein.rawValue] = "unet.safetensors"
            s.comfyClip[FluxModelVariant.flux3Klein.rawValue] = "clip.safetensors"
            s.comfyVae[FluxModelVariant.flux3Klein.rawValue] = "vae.safetensors"
        }
        return s
    }

    private func comfyClient() -> ComfyUIClient {
        ComfyUIClient(config: .init(baseURL: "http://127.0.0.1:1"))
    }

    @Test func willRunLocallyNotesTheLayoutOnce() {
        let j = job()
        j.layoutNote = Self.note
        FluxRunnerSpec.willRunLocally(job: j)
        #expect(occurrences(in: j.log) == 1)
    }

    @Test func comfyGraphNotesTheLayoutOnce() async throws {
        let j = job()
        j.layoutNote = Self.note
        _ = try #require(try await FluxRunnerSpec.flux3ComfyGraph(
            job: j, settings: comfySettings(configured: true), client: comfyClient()
        ))
        #expect(occurrences(in: j.log) == 1)
    }

    @Test func fallbackToLocalNotesTheLayoutOnceOverall() async throws {
        let j = job()
        j.layoutNote = Self.note
        let graph = try await FluxRunnerSpec.flux3ComfyGraph(
            job: j, settings: comfySettings(configured: false), client: comfyClient()
        )
        #expect(graph == nil)
        #expect(occurrences(in: j.log) == 0)
        FluxRunnerSpec.willRunLocally(job: j)
        #expect(occurrences(in: j.log) == 1)
    }

    @Test func comfyGraphSkipsUpsampleWhenLayoutIsOn() async throws {
        let j = job()
        j.upsamplePrompt = true
        let settings = comfySettings(configured: true)
        settings.comfyClip[FluxRunnerSpec.flux3UpsamplerClipKey] = "upsampler.safetensors"
        let built = try #require(try await FluxRunnerSpec.flux3ComfyGraph(
            job: j, settings: settings, client: comfyClient()
        ))
        #expect(!j.upsamplePrompt)
        #expect(j.log.contains("Upsample prompt skipped: layout boxes are on.\n"))
        let raw = try #require(built.build(42) as? [String: Any])
        let inputs = raw.values.compactMap { ($0 as? [String: Any])?["inputs"] as? [String: Any] }
        #expect(inputs.compactMap { $0["text"] as? String }.contains(j.encodedPrompt))
        #expect(!inputs.contains { ($0["clip_name"] as? String) == "upsampler.safetensors" })
    }

    @Test func comfyGraphSkipsUpsampleWithoutItsClipWhenLayoutIsOn() async throws {
        let j = job()
        j.upsamplePrompt = true
        // No upsampler file is set: the layout turns the upsampler off before that check fails the job.
        _ = try #require(try await FluxRunnerSpec.flux3ComfyGraph(
            job: j, settings: comfySettings(configured: true), client: comfyClient()
        ))
        #expect(!j.upsamplePrompt)
    }

    @Test func comfyGraphKeepsUpsampleWithoutLayout() async throws {
        let j = FluxJob(model: .flux3Klein, prompt: "a panda")
        j.upsamplePrompt = true
        let settings = comfySettings(configured: true)
        settings.comfyClip[FluxRunnerSpec.flux3UpsamplerClipKey] = "upsampler.safetensors"
        _ = try #require(try await FluxRunnerSpec.flux3ComfyGraph(
            job: j, settings: settings, client: comfyClient()
        ))
        #expect(j.upsamplePrompt)
        #expect(!j.log.contains("Upsample prompt skipped"))
    }

    @Test func editJobEncodesReferenceAndRemove() {
        let removed = Flux3LayoutElement(tag: "obj1", desc: "a cup", action: .remove, bbox: [100, 100, 500, 500])
        let j = FluxJob(
            model: .flux3Klein, prompt: "tidy", isEditMode: true, editImagePaths: ["/tmp/a.png"], layout: [removed]
        )
        #expect(j.encodedPrompt.contains("\"from\": \"ref_image_0\""))
        #expect(j.encodedPrompt.contains("\"tgt_bbox\": null"))
    }
}
