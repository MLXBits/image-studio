import Foundation

/// A single SeedVR2 upscale request managed by ``SeedVR2JobStore``.
///
/// SeedVR2 is a diffusion super-resolution model applied to an *existing* image
/// (a just-generated result or a browsed gallery item) — it has no prompt and no
/// model-picker slot. ``scale`` is 2, 3 or 4, passed to the CLI as `--resolution Nx`.
@Observable
final class SeedVR2Job: UpscaleJob, Codable {
    enum CodingKeys: String, CodingKey {
        case softness, is7B, seed
    }

    /// Detail-restoration strength, 0.0 (off) … 1.0 (max). CLI `--softness`.
    var softness: Double
    /// false = seedvr2-3b (fast, default), true = seedvr2-7b (quality).
    var is7B: Bool
    /// Requested seed. `-1` lets the runner pick a random seed at execution time.
    var seed: Int

    var modelLabel: String {
        is7B ? "SeedVR2 7B" : "SeedVR2 3B"
    }

    var displayName: String {
        "\(modelLabel) · \(scale)× · softness \(DisplayNumber.text(softness, fractionDigits: 2))"
    }

    init(
        id: UUID = UUID(),
        sourcePath: String,
        scale: Int = 2,
        softness: Double = 0.0,
        is7B: Bool = false,
        quantize: Int = 8,
        seed: Int = -1,
        board: String = "Default",
        width: Int = 0,
        height: Int = 0,
        createdAt: Date = Date()
    ) {
        self.softness = softness
        self.is7B = is7B
        self.seed = seed
        super.init(
            id: id, sourcePath: sourcePath, scale: scale, quantize: quantize, board: board,
            width: width, height: height, createdAt: createdAt
        )
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        softness = c.lenient(.softness) ?? 0.0
        is7B = c.lenient(.is7B) ?? false
        seed = c.lenient(.seed) ?? -1
        try super.init(sharedFrom: decoder)
        try decodeRunState(from: decoder, defaultTotalSteps: 0)
    }

    func encode(to encoder: Encoder) throws {
        try encodeShared(to: encoder)
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(softness, forKey: .softness)
        try c.encode(is7B, forKey: .is7B)
        try c.encode(seed, forKey: .seed)
        try encodeRunState(to: encoder)
    }
}
