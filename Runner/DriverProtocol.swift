import Foundation

// MARK: - Warm-driver protocol types
//
// NDJSON messages exchanged with Resources/mflux_driver.py over stdio.
// Requests encode to snake_case; events decode from snake_case. The driver
// ignores keys it doesn't know, so requests may carry app-only fields
// (modelVariantRaw, modelLabel) used to render the header chip.

/// Text-encoder residency policy sent with each generate request. `auto`
/// resolves to keep/evict app-side from measured peak memory vs physical RAM.
enum WarmTextEncoderPolicy: String, Codable, CaseIterable {
    case auto, keep, evict

    var displayName: String {
        switch self {
        case .auto: "Automatic"
        case .keep: "Always keep"
        case .evict: "Always evict"
        }
    }
}

struct DriverOutput: Codable {
    let seed: Int
    let path: String
}

struct DriverGenerateRequest: Codable {
    var cmd: String = "generate"
    var id: String
    /// Model family adapter in the driver: "flux2", "flux3", "krea2", "ideogram4",
    /// "z_image" (Turbo vs base resolved from `modelVariantRaw`), or "qwen21".
    var family: String
    /// Warm-instance identity: family + resolved model + quantize + LoRA
    /// stack. A mismatch makes the driver unload before loading (never two
    /// resident).
    var fingerprint: String
    /// Resolved model argument (repo ID or local path), mirroring the CLI
    /// resolution in the family spec's `buildArgs`.
    var model: String
    /// Present only when falling back to in-memory quantization (BF16 base).
    var quantize: Int?
    /// Qwen-Image 2.1 and FLUX 3 only: the registry entry whose config the repo loads as (`--base-model`).
    var baseModel: String?
    var loraPaths: [String]
    var loraScales: [Double]
    var prompt: String
    /// Krea 2 only; nil elsewhere (FLUX.2 rejects it, Ideogram has none).
    var negativePrompt: String?
    /// Nil only for a Qwen-Image 2.1 edit that takes its size from the last reference.
    var width: Int?
    var height: Int?
    var steps: Int
    var guidance: Double
    var imagePath: String?
    var imageStrength: Double?
    /// Qwen-Image 2.1 and FLUX 3 edit references, in prompt order.
    var imagePaths: [String]?
    /// Qwen-Image 2.1 edits only: rewrite the instruction with the resident Qwen3-VL first. Encoded as `enhance_prompt`.
    var enhancePrompt: Bool?
    /// Ideogram 4 only: sampler preset name, strict caption validation, and
    /// CFG truncation point.
    var preset: String?
    var strictCaptionValidation: Bool?
    var cfgEnd: Double?
    /// Decode with PiD's pixel-diffusion decoder instead of the VAE; the saved
    /// image is 4x `width`x`height`. Encoded as `pid_decode`.
    var pidDecode = false
    /// Latent degradation for PiD (0.0-0.8). Encoded as `pid_degrade_sigma`.
    var pidDegradeSigma = 0.0
    /// Explicit per-seed output paths — the driver saves exactly here and
    /// emits an `image` event per path, so no filesystem reconciliation.
    var outputs: [DriverOutput]
    var stepwiseDir: String
    var tePolicy: String
    var cacheLimitGb: Double
    /// `FluxModelVariant.rawValue`. The driver reads it for Z-Image (Turbo vs base).
    var modelVariantRaw: String
    /// App-only: ``ModelSelection/key`` of the job's model, which the model button's
    /// halo and switch eviction compare with the main window's selection.
    var selectionKey: String
}

/// One decoded driver event. `event` discriminates; the optional fields are
/// populated per event type (see mflux_driver.py's emit calls).
struct DriverEvent: Codable {
    let event: String
    var component: String?
    /// `phase` events only: "denoise" while the denoise loop runs, "decode"
    /// once it ends. Marks the window where a cooperative cancel can land.
    var phase: String?
    var seed: Int?
    var path: String?
    var step: Int?
    var total: Int?
    var seconds: Double?
    var memoryGb: Double?
    var peakGb: Double?
    var reason: String?
    var message: String?
    var cancelled: Bool?
    var fingerprint: String?
    var mfluxVersion: String?
    var loaded: Bool?
    var id: String?

    init(event: String, message: String? = nil) {
        self.event = event
        self.message = message
    }
}

enum DriverRunResult {
    case completed
    case cancelled
    case failed(String)
}
