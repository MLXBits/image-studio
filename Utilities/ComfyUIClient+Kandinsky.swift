import Foundation

// MARK: - Workflow building (Kandinsky ImageSR 2.0 upscale)
//
// ComfyUI's Kandinsky ImageSR graph, with its tiling always on. The gallery workflow ships with tiling off, so the
// 4B sees the whole image at once, which leaves a wave pattern on large outputs (ComfyUI #18566). The model's authors
// tile at 1024 px with 256 px of overlap, and so does mflux, so a remote upscale matches a local one.

extension ComfyUIClient {
    struct KandinskyWorkflowInput {
        /// `LoadImage` value for the uploaded source, as returned by ``uploadImage(localPath:subfolder:)``.
        var imageName: String
        var geometry: KandinskyGeometry
        var scale: Int
        var creativity: Int
        /// Server-side file in `models/diffusion_models`.
        var unetName: String
        /// Server-side file in `models/vae`.
        var vaeName: String
        /// Extra path segment after `mlxbits/` in the SaveImage `filename_prefix`.
        var saveSubfolder: String
    }

    /// The output size, and the size of the tiles it is made in.
    struct KandinskyGeometry: Equatable {
        var width: Int
        var height: Int
        var tileWidth: Int
        var tileHeight: Int
    }

    static let kandinskySchedulerNode = "KandinskyImageSRScheduler"
    static let kandinskyTileSize = 1024
    static let kandinskyTileOverlap = 256
    /// The sides the tile nodes accept.
    private static let kandinskySides = 64 ... 32768

    /// A tile side is a multiple of 16, whatever the image's: the VAE drops the remainder of any other size, and the
    /// merge would then put the smaller tile in the wrong place. Nil when the nodes don't accept a side.
    static func kandinskyGeometry(sourceWidth: Int, sourceHeight: Int, scale: Int) -> KandinskyGeometry? {
        let width = sourceWidth * scale
        let height = sourceHeight * scale
        guard kandinskySides.contains(width), kandinskySides.contains(height) else { return nil }
        func tile(_ side: Int) -> Int {
            min(kandinskyTileSize, side / 16 * 16)
        }
        return KandinskyGeometry(width: width, height: height, tileWidth: tile(width), tileHeight: tile(height))
    }

    /// Picks the 4B and its VAE from the server's loader options. A file ComfyUI's own loader reads spells "ImageSR" as
    /// one word; the ComfyUI-KandinskySR custom node's `kandinsky_image_sr_…` files are another format, and its video
    /// ones another model. Prefers int8; skips Flash and the pruned model, which aren't the 4B. The VAE is FLUX.1's,
    /// never FLUX.2's. Nil when either is missing.
    static func pickKandinskyFiles(unets: [String], vaes: [String]) -> (unet: String, vae: String)? {
        let candidates = unets.filter {
            let name = fileStem($0)
            return name.contains("kandinsky") && name.contains("imagesr") && !name.contains("flash") && !name.contains("prune")
        }
        guard let unet = candidates.first(where: { fileStem($0).contains("int8") }) ?? candidates.first,
              let vae = vaes.first(where: { fileStem($0) == "ae" })
              ?? vaes.first(where: { fileStem($0).contains("flux1") || fileStem($0).contains("flux.1") })
        else { return nil }
        return (unet, vae)
    }

    /// The file's name without its folder or extension, lowercased. Windows servers list paths with backslashes.
    private static func fileStem(_ path: String) -> String {
        let file = path.split { $0 == "/" || $0 == "\\" }.last.map(String.init) ?? path
        return (file as NSString).deletingPathExtension.lowercased()
    }

    func buildKandinskyWorkflow(_ input: KandinskyWorkflowInput) -> [String: Any] {
        func node(_ type: String, _ inputs: [String: Any]) -> [String: Any] {
            ["class_type": type, "inputs": inputs]
        }
        let geometry = input.geometry
        let overlap = Self.kandinskyTileOverlap
        return [
            "LOAD": node("LoadImage", ["image": input.imageName]),
            "UNET": node("UNETLoader", ["unet_name": input.unetName, "weight_dtype": "default"]),
            "VAEL": node("VAELoader", ["vae_name": input.vaeName]),
            "RESIZE": node("ImageScaleBy", ["image": ["LOAD", 0], "upscale_method": "bicubic", "scale_by": Double(input.scale)]),
            "SPLIT": node("SplitImageToTileList", [
                "image": ["RESIZE", 0], "tile_width": geometry.tileWidth, "tile_height": geometry.tileHeight, "overlap": overlap,
            ]),
            "ENCODE": node("VAEEncode", ["pixels": ["SPLIT", 0], "vae": ["VAEL", 0]]),
            "COND": node("ConditioningEmpty", [:]),
            "GUIDER": node("BasicGuider", ["model": ["UNET", 0], "conditioning": ["COND", 0]]),
            "NOISE": node("DisableNoise", [:]),
            "SAMPLER": node("KSamplerSelect", ["sampler_name": "euler"]),
            "SIGMAS": node(Self.kandinskySchedulerNode, [
                "scale": Double(input.scale), "creativity": Double(input.creativity),
            ]),
            "KSAMPLER": node("SamplerCustomAdvanced", [
                "noise": ["NOISE", 0], "guider": ["GUIDER", 0], "sampler": ["SAMPLER", 0], "sigmas": ["SIGMAS", 0],
                "latent_image": ["ENCODE", 0],
            ]),
            "DECODE": node("VAEDecode", ["samples": ["KSAMPLER", 0], "vae": ["VAEL", 0]]),
            "MERGE": node("ImageMergeTileList", [
                "image_list": ["DECODE", 0], "final_width": geometry.width, "final_height": geometry.height, "overlap": overlap,
            ]),
            "POST": node("ColorTransfer", [
                "image_target": ["MERGE", 0], "image_ref": ["LOAD", 0], "method": "wavelet", "source_stats": "per_frame",
                "strength": 1.0,
            ]),
            "SAVE": node("SaveImage", ["images": ["POST", 0], "filename_prefix": "mlxbits/\(input.saveSubfolder)"]),
        ]
    }

    /// The server has the node class `name`. An unknown class answers `{}`.
    func hasNode(_ name: String) async throws -> Bool {
        let data = try await getData("/object_info/\(name)")
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        return json?[name] != nil
    }
}
