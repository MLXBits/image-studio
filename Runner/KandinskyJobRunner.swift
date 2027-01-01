import Foundation

/// Executes Kandinsky ImageSR 2.0 upscales through the `mflux-upscale-kandinsky-imagesr`
/// CLI, or on a ComfyUI server. Prompt-free, so like SeedVR2 it never uses the warm driver.
typealias KandinskyJobRunner = JobRunner<KandinskyRunnerSpec>

extension KandinskyJob: @MainActor GeneratedJob {}

enum KandinskyRunnerSpec: @MainActor JobRunnerSpec {
    typealias Job = KandinskyJob
    typealias Store = KandinskyJobStore

    static let family: ModelFamily = .kandinsky
    static let stepwiseSubdir = "stepwise-kandinsky"
    static let outputPrefix = "kandinsky"
    static let encodingLabel = "Upscaling"

    static func preview(_ job: KandinskyJob) -> PreviewState {
        .activeKandinskyJob(job)
    }

    static func tool(job _: KandinskyJob) -> PythonTool {
        .kandinsky
    }

    static func accessPaths(job: KandinskyJob) -> [String] {
        [job.sourcePath].filter(FileAccessPath.isLocal)
    }

    /// Accept the tool's own bar whatever its step count (one step).
    static func acceptsProgressTotal(_: Int, job _: KandinskyJob) -> Bool {
        true
    }

    static func timingModelKey(job: KandinskyJob) -> String {
        job.model.rawValue
    }

    static func timingLowRam(job _: KandinskyJob) -> Bool {
        false
    }

    static func writeMetadata(job: KandinskyJob, seed _: Int, startedAt: Date?, generatedAt: Date, path: String) {
        var meta = KandinskyMetadata.from(job: job)
        meta.startedAt = startedAt
        meta.generatedAt = generatedAt
        MetadataSidecar.write(meta, for: path)
    }

    /// The upscale on ComfyUI's core Kandinsky nodes (0.50 or later), always with the 4B. The server file's own
    /// precision stands in for the job's. A missing file or node fails the job: remote was asked for, so it
    /// never runs locally instead.
    static func comfyGraph(job: KandinskyJob, settings _: AppSettings, client: ComfyUIClient) async throws -> ComfyGraph? {
        guard let size = orientedPixelSize(ofImageAt: job.sourcePath) else {
            throw ComfyUIError.decodeFailed("could not read the source image at \(job.sourcePath)")
        }
        guard let geometry = ComfyUIClient.kandinskyGeometry(
            sourceWidth: Int(size.width), sourceHeight: Int(size.height), scale: job.scale
        ) else {
            throw ComfyUIError.executionFailed("the image is too small for ComfyUI: each side needs 64 pixels after scaling")
        }
        guard try await client.hasNode(ComfyUIClient.kandinskySchedulerNode) else {
            throw ComfyUIError.executionFailed("the server has no Kandinsky ImageSR nodes — update ComfyUI to 0.50 or later")
        }
        let unets = try await client.loaderOptions(nodeClass: "UNETLoader", input: "unet_name")
        let vaes = try await client.loaderOptions(nodeClass: "VAELoader", input: "vae_name")
        guard let files = ComfyUIClient.pickKandinskyFiles(unets: unets, vaes: vaes) else {
            throw ComfyUIError.executionFailed(
                "no Kandinsky ImageSR 2.0 model on the server — expected Kandinsky-ImageSR-2.0-INT8-ConvRot.safetensors in "
                    + "models/diffusion_models and the FLUX.1 VAE (ae.safetensors) in models/vae"
            )
        }
        // The server has no Flash or local precision, so the sidecar records what ran.
        job.isFlash = false

        job.statusLine = "Uploading source to ComfyUI…"
        let imageName = try await client.uploadImage(localPath: job.sourcePath)
        job.log += "ComfyUI: \(files.unet) · \(geometry.width)×\(geometry.height)\n"

        let graph = client.buildKandinskyWorkflow(ComfyUIClient.KandinskyWorkflowInput(
            imageName: imageName, geometry: geometry, scale: job.scale, creativity: job.creativity,
            unetName: files.unet, vaeName: files.vae, saveSubfolder: family.id
        ))
        return ComfyGraph(totalNodes: graph.count, totalSteps: 1) { _ in graph }
    }

    static func buildArgs(job: KandinskyJob, ctx: JobRunContext, settings: AppSettings) -> [String] {
        var args = [
            "--model", job.model.publishedRepoID(quantize: job.quantize),
            "--base-model", job.model.rawValue,
            "--image-path", job.sourcePath,
            "--upscale-factor", "\(job.scale)",
            "--creativity", "\(job.creativity)",
            "--output", ctx.outputFile,
        ]
        // No --quantize (the repo is already at its precision), --seed or
        // --stepwise-image-output-dir: the tool runs one deterministic step over tiles.
        if settings.mlxCacheLimitGB > 0 {
            args += ["--mlx-cache-limit-gb", String(format: "%.1f", settings.mlxCacheLimitGB)]
        }
        return args
    }
}
