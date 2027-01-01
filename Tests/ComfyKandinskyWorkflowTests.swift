@testable import MLXBits_Image_Studio
import Testing

/// Tiles are 1024 px, or the side itself rounded down to the VAE's 16 px step.
@Suite("kandinskyGeometry")
struct ComfyKandinskyGeometryTests {
    @Test(arguments: [(500, 496), (1023, 1008), (1024, 1024), (4096, 1024), (64, 64)])
    func aTileSideFitsTheImageAndTheVAE(side: Int, tile: Int) {
        let geometry = ComfyUIClient.kandinskyGeometry(sourceWidth: side, sourceHeight: 2048, scale: 1)
        #expect(geometry == .init(width: side, height: 2048, tileWidth: tile, tileHeight: 1024))
    }

    @Test func theOutputIsTheSourceTimesTheScale() {
        let geometry = ComfyUIClient.kandinskyGeometry(sourceWidth: 333, sourceHeight: 127, scale: 4)
        #expect(geometry == .init(width: 1332, height: 508, tileWidth: 1024, tileHeight: 496))
    }

    @Test func aSideUnderTheNodesMinimumHasNone() {
        #expect(ComfyUIClient.kandinskyGeometry(sourceWidth: 63, sourceHeight: 500, scale: 1) == nil)
        #expect(ComfyUIClient.kandinskyGeometry(sourceWidth: 32, sourceHeight: 500, scale: 2) != nil)
        #expect(ComfyUIClient.kandinskyGeometry(sourceWidth: 8192, sourceHeight: 500, scale: 4) != nil)
        #expect(ComfyUIClient.kandinskyGeometry(sourceWidth: 8193, sourceHeight: 500, scale: 4) == nil)
    }
}

@Suite("Kandinsky server files")
struct ComfyKandinskyFilePickTests {
    private static let vaes = [
        "full_encoder_small_decoder.safetensors", "flux2-vae.safetensors", "ae.safetensors",
        "kandinsky-sr/kandinsky_kvae_3d_2.0_t4s16_bf16.safetensors", "seedvr2_ema_vae_fp16.safetensors",
    ]
    /// The ComfyUI-KandinskySR custom node's files. ComfyUI's own loader can't read its image model's.
    private static let customNode = [
        "kandinsky-sr/kandinsky6_vsr_2.0_distilled2steps_bf16.safetensors",
        "kandinsky-sr/kandinsky6_vsr_2.0_distilled2steps_int8_convrot.safetensors",
        "kandinsky-sr/kandinsky_image_sr_2.0_bf16.safetensors",
        "kandinsky-sr/kandinsky_image_sr_2.0_int8_convrot.safetensors",
    ]

    private func pick(_ unets: [String], vaes: [String] = Self.vaes) -> [String]? {
        guard let unet = ComfyUIClient.pickKandinskyUNet(from: unets), let vae = ComfyUIClient.pickKandinskyVAE(from: vaes)
        else { return nil }
        return [unet, vae]
    }

    @Test func prefersInt8AndTheFlux1VAE() {
        let unets = Self.customNode + [
            "Kandinsky-ImageSR-2.0-BF16-x1x2x4-single.safetensors", "Kandinsky-ImageSR-2.0-INT8-ConvRot.safetensors",
        ]
        #expect(pick(unets) == ["Kandinsky-ImageSR-2.0-INT8-ConvRot.safetensors", "ae.safetensors"])
    }

    @Test func otherSpellingsAndWindowsPathsMatch() {
        for file in ["kandinsky-imagesr-2.0-w4a8.safetensors", #"sr\kandinsky_imagesr_2.0.safetensors"#] {
            #expect(pick([file])?.first == file)
        }
    }

    @Test func filesTheServerCantRunAsThe4BNeverMatch() {
        #expect(pick(Self.customNode) == nil)
        #expect(pick(["Kandinsky-ImageSR-2.0-Flash-INT8.safetensors", "Kandinsky-ImageSR-2.0-Prune-2.7B.safetensors"]) == nil)
    }

    @Test func aFlux2VAEIsNotEnough() {
        let unets = ["Kandinsky-ImageSR-2.0-INT8-ConvRot.safetensors"]
        #expect(pick(unets, vaes: ["flux2-vae.safetensors", "qwen_image_vae.safetensors"]) == nil)
        #expect(pick(unets, vaes: ["flux2-vae.safetensors", "FLUX1/flux1-vae.safetensors"])?.last == "FLUX1/flux1-vae.safetensors")
    }
}

/// The wiring the server validates, and the tiling the exported workflow leaves off.
@Suite("buildKandinskyWorkflow topology")
struct ComfyKandinskyWorkflowTopologyTests {
    private func build(scale: Int, creativity: Int = 4) throws -> [String: [String: Any]] {
        let geometry = try #require(ComfyUIClient.kandinskyGeometry(sourceWidth: 1000, sourceHeight: 600, scale: scale))
        let input = ComfyUIClient.KandinskyWorkflowInput(
            imageName: "mlxbits/source.png", geometry: geometry, scale: scale, creativity: creativity,
            unetName: "k.safetensors", vaeName: "ae.safetensors", saveSubfolder: "kandinskyimagesr"
        )
        let graph = ComfyUIClient(config: .init(baseURL: "http://test")).buildKandinskyWorkflow(input)
        return try #require(graph as? [String: [String: Any]])
    }

    private func inputs(_ graph: [String: [String: Any]], _ id: String) -> [String: Any] {
        (graph[id]?["inputs"] as? [String: Any]) ?? [:]
    }

    private func links(_ graph: [String: [String: Any]], _ id: String) -> [String: String] {
        inputs(graph, id).compactMapValues { ($0 as? [Any])?.first as? String }
    }

    @Test(arguments: [(1, 992, 592), (2, 1024, 1024), (4, 1024, 1024)])
    func everyScaleIsTiled(scale: Int, tileWidth: Int, tileHeight: Int) throws {
        let graph = try build(scale: scale, creativity: 7)
        #expect(inputs(graph, "RESIZE")["scale_by"] as? Double == Double(scale))
        #expect(inputs(graph, "SIGMAS")["scale"] as? Double == Double(scale))
        #expect(inputs(graph, "SIGMAS")["creativity"] as? Double == 7)
        #expect(inputs(graph, "SPLIT")["tile_width"] as? Int == tileWidth)
        #expect(inputs(graph, "SPLIT")["tile_height"] as? Int == tileHeight)
        #expect(inputs(graph, "MERGE")["final_width"] as? Int == 1000 * scale)
        #expect(inputs(graph, "MERGE")["final_height"] as? Int == 600 * scale)
        // The merge works the tiles' places out again, so it needs the split's overlap.
        #expect(inputs(graph, "SPLIT")["overlap"] as? Int == 256)
        #expect(inputs(graph, "MERGE")["overlap"] as? Int == 256)
    }

    @Test func theNodesAreWired() throws {
        let graph = try build(scale: 2)
        #expect(links(graph, "RESIZE") == ["image": "LOAD"])
        #expect(links(graph, "SPLIT") == ["image": "RESIZE"])
        #expect(links(graph, "ENCODE") == ["pixels": "SPLIT", "vae": "VAEL"])
        #expect(links(graph, "GUIDER") == ["model": "UNET", "conditioning": "COND"])
        #expect(links(graph, "KSAMPLER") == [
            "noise": "NOISE", "guider": "GUIDER", "sampler": "SAMPLER", "sigmas": "SIGMAS", "latent_image": "ENCODE",
        ])
        #expect(links(graph, "DECODE") == ["samples": "KSAMPLER", "vae": "VAEL"])
        #expect(links(graph, "MERGE") == ["image_list": "DECODE"])
        #expect(links(graph, "POST") == ["image_target": "MERGE", "image_ref": "LOAD"])
        #expect(inputs(graph, "POST")["method"] as? String == "wavelet")
        #expect(links(graph, "SAVE") == ["images": "POST"])
        #expect(inputs(graph, "SAVE")["filename_prefix"] as? String == "mlxbits/kandinskyimagesr")
        #expect(graph["SIGMAS"]?["class_type"] as? String == "KandinskyImageSRScheduler")
    }
}
