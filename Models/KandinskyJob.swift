import Foundation

/// One Kandinsky ImageSR 2.0 upscale of an existing image, queued in the
/// ``KandinskyJobStore``. Prompt-free, one step over tiles, and deterministic: the
/// same image and settings always give the same result, so the seed is fixed.
/// ``scale`` is 1, 2 or 4, the CLI's `--upscale-factor`; quantize 0 is BF16.
@Observable
final class KandinskyJob: UpscaleJob, Codable {
    enum CodingKeys: String, CodingKey {
        case creativity, isFlash
    }

    /// How much new detail it invents, 0 … 8. CLI `--creativity`.
    var creativity: Int
    /// The Flash 2B model instead of the 4B. ComfyUI runs the 4B only.
    var isFlash: Bool

    /// The model has no seed. Zero, not -1, or the runner would roll one.
    var seed: Int {
        get { 0 }
        set {} // swiftlint:disable:this unused_setter_value
    }

    var model: KandinskyModel {
        KandinskyModel(isFlash: isFlash)
    }

    var modelLabel: String {
        "\(Terms.kandinsky) \(model.sizeLabel)"
    }

    var displayName: String {
        "\(modelLabel) · \(scale)× · \(Self.creativityLabel(creativity))"
    }

    init(
        id: UUID = UUID(),
        sourcePath: String,
        scale: Int = 2,
        creativity: Int = KandinskyModel.defaultCreativity,
        isFlash: Bool = false,
        quantize: Int = 8,
        board: String = "Default",
        width: Int = 0,
        height: Int = 0,
        createdAt: Date = Date()
    ) {
        self.creativity = creativity
        self.isFlash = isFlash
        super.init(
            id: id, sourcePath: sourcePath, scale: scale, quantize: quantize, board: board,
            width: width, height: height, createdAt: createdAt
        )
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        creativity = c.lenient(.creativity) ?? KandinskyModel.defaultCreativity
        isFlash = c.lenient(.isFlash) ?? false
        try super.init(sharedFrom: decoder)
        try decodeRunState(from: decoder, defaultTotalSteps: 0)
    }

    func encode(to encoder: Encoder) throws {
        try encodeShared(to: encoder)
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(creativity, forKey: .creativity)
        try c.encode(isFlash, forKey: .isFlash)
        try encodeRunState(to: encoder)
    }
}

extension KandinskyJob {
    /// "creativity 4", as the queue and the metadata panel list it beside the scale.
    nonisolated static func creativityLabel(_ creativity: Int) -> String {
        String(localized: "creativity \(creativity)", comment: "An upscale's Creativity setting, 0 to 8, in a list of its settings")
    }
}
