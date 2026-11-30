import Foundation
import ImageIO
@testable import MLXBits_Image_Studio
import Testing

/// Answers uploads like `StubUploadProtocol` without writing its request log, which the FLUX.2 suite counts.
nonisolated private final class Flux3UploadProtocol: StubUploadProtocol {
    override func startLoading() {
        respondUploaded()
    }
}

/// ``FluxRunnerSpec/comfyGraph(job:settings:client:)`` for FLUX 3, against the bundled `flux3/` templates.
@Suite("FLUX 3 comfyGraph")
struct Flux3ComfyGraphTests {
    private static let loras = [
        LoraEntry(path: "/loras/a.safetensors", strength: 0.8, modelFamily: .flux),
        LoraEntry(path: "/loras/b.safetensors", strength: 0.5, modelFamily: .flux),
    ]

    private static func settings(
        _ variants: [FluxModelVariant] = [.flux3Klein, .flux3KleinBase],
        upsampler: Bool = false
    ) -> AppSettings {
        let settings = AppSettings()
        settings.suspendPersistence()
        settings.comfyUNet = [:]
        settings.comfyClip = [:]
        settings.comfyVae = [:]
        for variant in variants {
            settings.comfyUNet[variant.rawValue] = "unet-\(variant.rawValue).safetensors"
            settings.comfyClip[variant.rawValue] = "clip.safetensors"
            settings.comfyVae[variant.rawValue] = "vae.safetensors"
        }
        if upsampler {
            settings.comfyClip[FluxRunnerSpec.flux3UpsamplerClipKey] = "pup.safetensors"
        }
        return settings
    }

    private static func client() -> ComfyUIClient {
        let cfg = URLSessionConfiguration.default
        cfg.protocolClasses = [Flux3UploadProtocol.self]
        return ComfyUIClient(config: .init(baseURL: "http://127.0.0.1:1"), session: URLSession(configuration: cfg))
    }

    private static func graph(_ job: FluxJob, _ settings: AppSettings) async throws -> [String: [String: Any]] {
        let built = try #require(try await FluxRunnerSpec.comfyGraph(job: job, settings: settings, client: client()))
        let raw = try #require(built.build(42) as? [String: Any])
        return raw.compactMapValues { $0 as? [String: Any] }
    }

    private static func inputs(_ graph: [String: [String: Any]], _ id: String) -> [String: Any] {
        graph[id]?["inputs"] as? [String: Any] ?? [:]
    }

    private static func ids(ofClass cls: String, in graph: [String: [String: Any]]) -> [String] {
        graph.filter { $0.value["class_type"] as? String == cls }.map(\.key).sorted()
    }

    /// The inputs of the single node of `cls`.
    private static func only(_ cls: String, in graph: [String: [String: Any]]) throws -> [String: Any] {
        let found = ids(ofClass: cls, in: graph)
        try #require(found.count == 1, "\(cls): \(found)")
        return inputs(graph, found[0])
    }

    private static func refID(_ value: Any?) -> String? {
        (value as? [Any])?.first as? String
    }

    /// The positive encoder: the CLIPTextEncode the KSampler's positive traces to (directly, or through the
    /// edit's ReferenceMultiLatent).
    private static func encoder(_ graph: [String: [String: Any]]) throws -> [String: Any] {
        let sampler = try only("KSampler", in: graph)
        var id = try #require(refID(sampler["positive"]))
        if graph[id]?["class_type"] as? String == "ReferenceMultiLatent" {
            id = try #require(refID(inputs(graph, id)["positive"]))
        }
        return inputs(graph, id)
    }

    private static func expectNoDanglingRefs(_ graph: [String: [String: Any]]) {
        for id in graph.keys {
            for (name, value) in inputs(graph, id) {
                if let src = refID(value), (value as? [Any])?.count == 2 {
                    #expect(graph[src] != nil, "\(id).\(name) -> \(src)")
                }
            }
        }
    }

    private static func tempImage() throws -> String {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("flux3-test-\(UUID().uuidString).png")
        let context = try #require(CGContext(
            data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let image = try #require(context.makeImage())
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return url.path
    }

    private static func editJob(_ variant: FluxModelVariant, refs: Int, upsample: Bool = false) throws -> FluxJob {
        try FluxJob(
            model: variant, prompt: "make it red", width: 896, height: 1152, steps: 16, isEditMode: true,
            editImagePaths: (0 ..< refs).map { _ in try tempImage() }, upsamplePrompt: upsample
        )
    }

    // MARK: Flow keys and routing

    @Test func flowKeys() {
        #expect(FluxRunnerSpec.flux3FlowKey(variant: .flux3Klein, hasRefs: false) == "flux3/t2i-distilled")
        #expect(FluxRunnerSpec.flux3FlowKey(variant: .flux3KleinBase, hasRefs: true) == "flux3/i2e-base")
        #expect(FluxRunnerSpec.flux3FlowKey(variant: .flux2Klein4B, hasRefs: false) == nil)
        #expect(FluxRunnerSpec.comfyFlowKey(variant: .flux2Klein4B, hasRefs: true) == "flux2/4b-i2e-distilled")
        #expect(FluxRunnerSpec.comfyFlowKey(variant: .flux3KleinBase, hasRefs: false) == "flux3/t2i-base")
        #expect(FluxRunnerSpec.comfyFlowKey(variant: .krea2, hasRefs: false) == nil)
    }

    @Test func flux3WithoutFilesRunsLocally() async throws {
        let settings = Self.settings([.flux2Klein4B])
        let job = FluxJob(model: .flux3Klein, prompt: "a panda")
        #expect(try await FluxRunnerSpec.comfyGraph(job: job, settings: settings, client: Self.client()) == nil)
    }

    @Test func aCustomCheckpointFollowsItsBase() async throws {
        let job = FluxJob(model: .custom, customModelRepo: "me/tune", customBaseModel: .flux3KleinBase, prompt: "x")
        let graph = try await Self.graph(job, Self.settings([.flux3KleinBase]))
        #expect(try Self.only("UNETLoader", in: graph)["unet_name"] as? String == "unet-flux3-image-klein-base.safetensors")
    }

    // MARK: Params

    @Test func distilledCfgIsOne() async throws {
        let job = FluxJob(model: .flux3Klein, prompt: "a panda", guidance: 4.0)
        let graph = try await Self.graph(job, Self.settings())
        #expect(try Self.only("KSampler", in: graph)["cfg"] as? Double == 1.0)
    }

    @Test func baseCfgIsGuidance() async throws {
        let job = FluxJob(model: .flux3KleinBase, prompt: "a panda", guidance: 4.0)
        let graph = try await Self.graph(job, Self.settings())
        #expect(try Self.only("KSampler", in: graph)["cfg"] as? Double == 4.0)
    }

    @Test func t2iSizeStepsSeedAndPrefix() async throws {
        let job = FluxJob(model: .flux3Klein, prompt: "a panda", width: 1344, height: 768, steps: 20)
        let graph = try await Self.graph(job, Self.settings())
        let latent = try Self.only("EmptyFlux2LatentImage", in: graph)
        #expect(latent["width"] as? Int == 1344 && latent["height"] as? Int == 768)
        let sampler = try Self.only("KSampler", in: graph)
        #expect(sampler["steps"] as? Int == 20)
        #expect(sampler["seed"] as? Int == 42)
        #expect(try Self.only("SaveImage", in: graph)["filename_prefix"] as? String == "mlxbits/flux3")
        #expect(try Self.only("UNETLoader", in: graph)["unet_name"] as? String == "unet-flux3-image-klein.safetensors")
    }

    // MARK: Upsampler

    @Test func upsamplerOffPrunesItsBranch() async throws {
        let job = FluxJob(model: .flux3Klein, prompt: "a panda")
        let graph = try await Self.graph(job, Self.settings(upsampler: true))
        #expect(Self.ids(ofClass: "TextGenerateV2", in: graph).isEmpty)
        #expect(Self.ids(ofClass: "PrimitiveStringMultiline", in: graph).isEmpty)
        #expect(Self.ids(ofClass: "CLIPLoader", in: graph).count == 1, "only the text encoder")
        #expect(try Self.encoder(graph)["text"] as? String == "a panda")
        Self.expectNoDanglingRefs(graph)
    }

    @Test func upsamplerOnFeedsTheEncoder() async throws {
        let job = FluxJob(model: .flux3KleinBase, prompt: "a panda", upsamplePrompt: true)
        let graph = try await Self.graph(job, Self.settings(upsampler: true))
        let upsamplerID = try #require(Self.ids(ofClass: "TextGenerateV2", in: graph).first)
        let upsampler = Self.inputs(graph, upsamplerID)
        #expect(upsampler["prompt"] as? String == "a panda")
        let clipID = try #require(Self.refID(upsampler["clip"]))
        #expect(Self.inputs(graph, clipID)["clip_name"] as? String == "pup.safetensors")
        #expect(try Self.refID(Self.encoder(graph)["text"]) == upsamplerID)
        Self.expectNoDanglingRefs(graph)
    }

    /// The panel disables its toggle by the same check the builder fails on.
    @Test func upsamplerIsReadyOnlyWithItsFile() {
        #expect(!FluxRunnerSpec.flux3UpsamplerReady(settings: Self.settings()))
        #expect(FluxRunnerSpec.flux3UpsamplerReady(settings: Self.settings(upsampler: true)))
    }

    @Test func upsamplerOnWithoutFileThrows() async throws {
        let job = FluxJob(model: .flux3Klein, prompt: "a panda", upsamplePrompt: true)
        await #expect(throws: FluxComfyGraphError.noUpsamplerClip) {
            _ = try await FluxRunnerSpec.comfyGraph(job: job, settings: Self.settings(), client: Self.client())
        }
    }

    // MARK: Edits

    @Test func editFollowsTheFirstReferencesSize() async throws {
        let graph = try await Self.graph(Self.editJob(.flux3Klein, refs: 1), Self.settings())
        #expect(Self.ids(ofClass: "EmptyFlux2LatentImage", in: graph).isEmpty, "the job's 896x1152 is not used")
        let refLatentID = try #require(Self.ids(ofClass: "ReferenceMultiLatent", in: graph).first)
        let latent = try Self.only("KSampler", in: graph)["latent_image"] as? [Any]
        #expect(latent?.first as? String == refLatentID && latent?.last as? Int == 2)
        #expect(try Self.only("LoadImage", in: graph)["image"] as? String == StubUploadProtocol.uploadedName)
        Self.expectNoDanglingRefs(graph)
    }

    @Test func upsamplerSeesEveryReferenceSeparately() async throws {
        let graph = try await Self.graph(
            Self.editJob(.flux3KleinBase, refs: 3, upsample: true), Self.settings(upsampler: true)
        )
        let loads = Set(Self.ids(ofClass: "LoadImage", in: graph))
        #expect(loads.count == 3)
        let refLatent = try Self.only("ReferenceMultiLatent", in: graph)
        let upsampler = try Self.only("TextGenerateV2", in: graph)
        #expect(Set((0 ... 2).compactMap { Self.refID(refLatent["images.image\($0)"]) }) == loads)
        #expect(Self.ids(ofClass: "BatchImagesNode", in: graph).isEmpty)
        // Order matters: the edit prompt and the upsampler's system prompt name images by ordinal. Reference k
        // is the template's LoadImage for k = 0, then ref_<k + 1>, in the encoder (from 0) and the upsampler
        // (from 1) alike.
        let template = try #require(ComfyParamMap.load(familyFlowKey: "flux3/i2e-base").params["source_image"]?.node)
        for (k, load) in [template, "ref_2", "ref_3"].enumerated() {
            #expect(Self.refID(refLatent["images.image\(k)"]) == load, "encoder image\(k)")
            #expect(Self.refID(upsampler["images.image\(k + 1)"]) == load, "upsampler image\(k + 1)")
        }
        Self.expectNoDanglingRefs(graph)
    }

    @Test func aMultiReferenceEditWithTheUpsamplerOffPrunesIt() async throws {
        let graph = try await Self.graph(Self.editJob(.flux3Klein, refs: 3), Self.settings(upsampler: true))
        #expect(Self.ids(ofClass: "LoadImage", in: graph).count == 3)
        #expect(Self.ids(ofClass: "TextGenerateV2", in: graph).isEmpty)
        #expect(Self.ids(ofClass: "CLIPLoader", in: graph).count == 1, "only the text encoder")
        #expect(try Self.encoder(graph)["text"] as? String == "make it red")
        Self.expectNoDanglingRefs(graph)
    }

    @Test func elevenReferencesThrow() async throws {
        let job = try Self.editJob(.flux3Klein, refs: 11)
        await #expect(throws: FluxComfyGraphError.tooManyReferences(
            model: FluxModelVariant.flux3Klein.displayName, got: 11, max: 10
        )) {
            _ = try await FluxRunnerSpec.comfyGraph(job: job, settings: Self.settings(), client: Self.client())
        }
    }

    // MARK: LoRAs

    /// Every template chains the LoRAs model-only between the UNETLoader and the KSampler, as mflux applies
    /// FLUX 3 LoRAs to the transformer only.
    @Test(arguments: [FluxModelVariant.flux3Klein, .flux3KleinBase], [false, true])
    func lorasChainIntoEveryTemplate(variant: FluxModelVariant, isEdit: Bool) async throws {
        let job = try isEdit ? Self.editJob(variant, refs: 1) : FluxJob(model: variant, prompt: "a panda")
        job.loras = Self.loras
        let graph = try await Self.graph(job, Self.settings())
        let unet = try #require(Self.ids(ofClass: "UNETLoader", in: graph).first)
        #expect(Self.ids(ofClass: "LoraLoaderModelOnly", in: graph) == ["lora_ins_0", "lora_ins_1"])
        #expect(Self.ids(ofClass: "LoraLoader", in: graph).isEmpty)
        let first = Self.inputs(graph, "lora_ins_0")
        let second = Self.inputs(graph, "lora_ins_1")
        #expect(first["lora_name"] as? String == "a.safetensors" && first["strength_model"] as? Double == 0.8)
        #expect(second["lora_name"] as? String == "b.safetensors" && second["strength_model"] as? Double == 0.5)
        #expect(Self.refID(first["model"]) == unet)
        #expect(Self.refID(second["model"]) == "lora_ins_0")
        #expect(try Self.refID(Self.only("KSampler", in: graph)["model"]) == "lora_ins_1")
        Self.expectNoDanglingRefs(graph)
    }

    /// With the upsampler on, the chain touches only the model: both CLIPLoaders stay as they were.
    @Test func editWithUpsamplerChainsOnlyTheModel() async throws {
        let job = try Self.editJob(.flux3KleinBase, refs: 1, upsample: true)
        let plain = try await Self.graph(job, Self.settings(upsampler: true))
        job.loras = [Self.loras[0]]
        let graph = try await Self.graph(job, Self.settings(upsampler: true))
        #expect(Self.ids(ofClass: "CLIPLoader", in: graph) == Self.ids(ofClass: "CLIPLoader", in: plain))
        #expect(Self.ids(ofClass: "CLIPLoader", in: graph).count == 2)
        // The encoder and the upsampler still read the same CLIPLoaders.
        #expect(try Self.refID(Self.encoder(graph)["clip"]) == Self.refID(Self.encoder(plain)["clip"]))
        #expect(try Self.refID(Self.only("TextGenerateV2", in: graph)["clip"])
            == Self.refID(Self.only("TextGenerateV2", in: plain)["clip"]))
        #expect(Self.ids(ofClass: "LoraLoaderModelOnly", in: graph) == ["lora_ins_0"])
        #expect(Self.inputs(graph, "lora_ins_0")["clip"] == nil)
        #expect(try Self.refID(Self.only("KSampler", in: graph)["model"]) == "lora_ins_0")
    }

    /// A job whose LoRAs are all unusable renders exactly the graph of a job with none, on every template.
    @Test(arguments: [FluxModelVariant.flux3Klein, .flux3KleinBase], [false, true])
    func noLorasLeavesTheGraphAlone(variant: FluxModelVariant, isEdit: Bool) async throws {
        let off = LoraEntry(path: "/loras/off.safetensors", strength: 0.8, enabled: false, modelFamily: .flux)
        let job = try isEdit ? Self.editJob(variant, refs: 1) : FluxJob(model: variant, prompt: "a panda")
        let plain = try await Self.graph(job, Self.settings())
        job.loras = [off]
        let graph = try await Self.graph(job, Self.settings())
        #expect(Set(graph.keys) == Set(plain.keys))
        let unet = try #require(Self.ids(ofClass: "UNETLoader", in: graph).first)
        #expect(try Self.refID(Self.only("KSampler", in: graph)["model"]) == unet)
    }
}
