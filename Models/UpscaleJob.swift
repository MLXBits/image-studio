import Foundation

/// What every upscale job holds: one source image, its output size, and the runtime
/// state the shared ``JobRunner`` engine updates while it runs. Each upscaler's job
/// adds its own settings. Single-output only (`seeds` is always empty).
///
/// `width`/`height` carry the *output* dimensions (source × ``scale``) so the
/// preview, metadata sidecar, and learned-timing model all read sensibly.
@Observable
class UpscaleJob: Identifiable {
    /// The history keys of the parameters below.
    enum SharedKeys: String, CodingKey {
        case id, sourcePath, scale, quantize, board, width, height, createdAt
    }

    let id: UUID
    /// Absolute path to the source image being upscaled.
    var sourcePath: String
    /// Integer scale factor. 1 adds detail at the same size, where the upscaler has it.
    var scale: Int
    /// 0 is unquantized.
    var quantize: Int
    /// Output subfolder within the global output directory (the source's board).
    var board: String

    /// Output dimensions (source dims × ``scale``). Populated at job creation.
    var width: Int
    var height: Int

    var status: JobStatus = .pending
    var log: String = ""
    var outputPath: String?
    var outputPaths: [String] = [] // unused (single-output) — GeneratedJob conformance
    var outputThumbnails: [Data] = [] // unused (single-output)
    var completedSeedsInBatch: Int = 0
    var resolvedSeed: Int?
    var thumbnailData: Data?
    var currentStep: Int = 0
    var totalSteps: Int = 0
    var latestStepwisePath: String?
    var statusLine: String = ""
    var stepTiming: String?
    var isDenoising: Bool = false
    let createdAt: Date
    var startedAt: Date?
    var completedAt: Date?

    /// Single-output upscale: never a multi-seed batch.
    var seeds: [Int] {
        get { [] }
        set {} // swiftlint:disable:this unused_setter_value
    }

    /// The generation the source image came from. A finished job's is in its own sidecar,
    /// which still has it once the source image is moved or deleted.
    var source: UpscaleSource {
        if let outputPath, let saved = AnySidecar.read(forImageAt: outputPath) {
            return UpscaleSource(saved)
        }
        return UpscaleSource(forImageAt: sourcePath)
    }

    var progressFraction: Double {
        guard totalSteps > 0 else { return 0 }
        return Double(currentStep) / Double(totalSteps)
    }

    init(
        id: UUID, sourcePath: String, scale: Int, quantize: Int, board: String,
        width: Int, height: Int, createdAt: Date
    ) {
        self.id = id
        self.sourcePath = sourcePath
        self.scale = scale
        self.quantize = quantize
        self.board = board
        self.width = width
        self.height = height
        self.createdAt = createdAt
    }

    /// Restores a history record's shared fields, leniently: only `id` is required.
    init(sharedFrom decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: SharedKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        sourcePath = c.lenient(.sourcePath) ?? ""
        scale = c.lenient(.scale) ?? 2
        quantize = c.lenient(.quantize) ?? 8
        board = c.lenient(.board) ?? "Default"
        width = c.lenient(.width) ?? 0
        height = c.lenient(.height) ?? 0
        createdAt = c.lenient(.createdAt) ?? Date()
    }

    /// Writes the shared fields into the same JSON object as the upscaler's own.
    func encodeShared(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: SharedKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(sourcePath, forKey: .sourcePath)
        try c.encode(scale, forKey: .scale)
        try c.encode(quantize, forKey: .quantize)
        try c.encode(board, forKey: .board)
        try c.encode(width, forKey: .width)
        try c.encode(height, forKey: .height)
        try c.encode(createdAt, forKey: .createdAt)
    }
}
