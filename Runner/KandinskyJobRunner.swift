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
    static let launchLabel = encodingLabel

    static func preview(_ job: KandinskyJob) -> PreviewState {
        .activeKandinskyJob(job)
    }

    static func tool(job _: KandinskyJob) -> PythonTool {
        .kandinsky
    }

    static func accessPaths(job: KandinskyJob) -> [String] {
        [job.sourcePath].filter(FileAccessPath.isLocal)
    }

    /// None: the tool draws its one-step bar only once every tile is done, and leaves it at 0/1.
    static func acceptsProgressTotal(_: Int, job _: KandinskyJob) -> Bool {
        false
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
            throw ComfyUIError.decodeFailed(String(
                localized: "could not read the source image at \(job.sourcePath)", comment: "Why a Kandinsky upscale on ComfyUI failed"
            ))
        }
        guard let geometry = ComfyUIClient.kandinskyGeometry(
            sourceWidth: Int(size.width), sourceHeight: Int(size.height), scale: job.scale
        ) else {
            throw ComfyUIError.executionFailed(String(
                localized: "ComfyUI needs each side of the result between 64 and 32,768 pixels",
                comment: "Why a Kandinsky upscale on ComfyUI failed"
            ))
        }
        guard try await client.hasNode(ComfyUIClient.kandinskySchedulerNode) else {
            throw ComfyUIError.executionFailed(String(
                localized: "the server has no \(Terms.kandinsky) nodes — update ComfyUI to 0.50 or later",
                comment: "Why a Kandinsky upscale on ComfyUI failed"
            ))
        }
        let unets = try await client.loaderOptions(nodeClass: "UNETLoader", input: "unet_name")
        let vaes = try await client.loaderOptions(nodeClass: "VAELoader", input: "vae_name")
        guard let unet = ComfyUIClient.pickKandinskyUNet(from: unets) else {
            throw ComfyUIError.executionFailed(
                String(localized: """
                no \(Terms.kandinsky) 2.0 model on the server — expected Kandinsky-ImageSR-2.0-INT8-ConvRot.safetensors in \
                models/diffusion_models
                """, comment: "Why a Kandinsky upscale on ComfyUI failed")
            )
        }
        guard let vae = ComfyUIClient.pickKandinskyVAE(from: vaes) else {
            throw ComfyUIError.executionFailed(String(
                localized: "no FLUX.1 VAE on the server — expected ae.safetensors in models/vae",
                comment: "Why a Kandinsky upscale on ComfyUI failed"
            ))
        }
        // The sidecar records what ran: the server's 4B, at its file's precision.
        job.isFlash = false
        job.quantize = unet.lowercased().contains("int8") ? 8 : 0

        job.statusLine = "Uploading source to ComfyUI…"
        let imageName = try await client.uploadImage(localPath: job.sourcePath)
        job.log += "ComfyUI: \(unet) · \(geometry.width)×\(geometry.height)\n"

        let graph = client.buildKandinskyWorkflow(ComfyUIClient.KandinskyWorkflowInput(
            imageName: imageName, geometry: geometry, scale: job.scale, creativity: job.creativity,
            unetName: unet, vaeName: vae, saveSubfolder: family.id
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
