import Foundation

/// The fields Krea 2's and Z-Image's forms share: the prompts, size, steps,
/// guidance, precision, LoRAs, img2img source, board and PiD decode. The panel
/// state and the saved form both conform, so one implementation saves,
/// restores, decodes and replays them for both families.
protocol PromptImageForm {
    var prompt: String { get set }
    var negativePrompt: String { get set }
    var width: Int { get set }
    var height: Int { get set }
    var steps: Int { get set }
    var guidance: Double { get set }
    var quantize: Int { get set }
    var loras: [LoraEntry] { get set }
    var imagePath: String { get set }
    var imageStrength: Double { get set }
    var board: String { get set }
    /// Decode with PiD instead of the VAE (output is 4x these dimensions).
    var pidDecode: Bool { get set }
    /// Latent degradation for PiD (0.0-0.8); ignored unless `pidDecode`.
    var pidDegradeSigma: Double { get set }
}

extension PromptImageForm {
    /// Takes every shared field from `other`.
    mutating func copySharedFields(from other: some PromptImageForm) {
        prompt = other.prompt
        negativePrompt = other.negativePrompt
        width = other.width
        height = other.height
        steps = other.steps
        guidance = other.guidance
        quantize = other.quantize
        loras = other.loras
        imagePath = other.imagePath
        imageStrength = other.imageStrength
        board = other.board
        pidDecode = other.pidDecode
        pidDegradeSigma = other.pidDegradeSigma
    }

    /// Reads the shared fields of a saved form. A missing or malformed field
    /// keeps the value this form already holds, its family's default.
    mutating func decodeSharedFields(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: PromptImageFormKey.self)
        func read<T: Decodable>(_ key: PromptImageFormKey, into field: inout T) {
            if let value = try? c.decode(T.self, forKey: key) {
                field = value
            }
        }
        read(.prompt, into: &prompt)
        read(.negativePrompt, into: &negativePrompt)
        read(.width, into: &width)
        read(.height, into: &height)
        read(.steps, into: &steps)
        read(.guidance, into: &guidance)
        read(.quantize, into: &quantize)
        read(.loras, into: &loras)
        read(.imagePath, into: &imagePath)
        read(.imageStrength, into: &imageStrength)
        read(.board, into: &board)
        read(.pidDecode, into: &pidDecode)
        read(.pidDegradeSigma, into: &pidDegradeSigma)
    }
}

/// The saved form's keys for the shared fields. They are on disk: never rename one.
private enum PromptImageFormKey: String, CodingKey {
    case prompt, negativePrompt, width, height, steps, guidance, quantize, loras
    case imagePath, imageStrength, board, pidDecode, pidDegradeSigma
}

/// What a Krea 2 or Z-Image sidecar records of the shared fields, for replay.
/// Fields added after the first sidecars are optional; the board comes from
/// ``SidecarMetadata``.
nonisolated protocol PromptImageSidecar: SidecarMetadata {
    var prompt: String { get }
    var negativePrompt: String? { get }
    var seed: Int { get }
    var steps: Int { get }
    var guidance: Double { get }
    var width: Int { get }
    var height: Int { get }
    var quantize: Int { get }
    var loras: [LoraEntry]? { get }
    var imagePath: String? { get }
    var imageStrength: Double? { get }
    var pidDecode: Bool? { get }
    var pidDegradeSigma: Double? { get }
}

/// A Krea 2 or Z-Image panel state: the shared fields plus the seed, and the
/// sidecar type it replays.
protocol PromptImagePanelState: AnyObject, PromptImageForm {
    associatedtype Sidecar: PromptImageSidecar
    var seed: Int { get set }
    var batchSeeds: [Int] { get set }
}

extension PromptImagePanelState {
    /// Takes every shared field from `other`.
    func takeSharedFields(from other: some PromptImageForm) {
        changeFields { $0.copySharedFields(from: other) }
    }

    /// The one adoption path for a new img2img source (drop, paste, "Use in img2img"):
    /// routes `path` through `settings.adoptSourceImage(_:)`, then adopts its resolved prompt.
    func adoptImg2ImgSource(_ path: String, settings: AppSettings) {
        changeFields { $0.imagePath = settings.adoptSourceImage(path) }
        adoptResolvedPromptForImg2Img(at: path)
    }

    /// Adopts a generated candidate's resolved prompt when it becomes the
    /// img2img reference and the prompt box still holds wildcards, so
    /// refinement varies the exact base instead of re-sampling.
    func adoptResolvedPromptForImg2Img(at path: String) {
        guard WildcardExpander.containsWildcards(prompt),
              let meta = MetadataSidecar.read(Sidecar.self, for: path) else { return }
        let resolved = (prompt: meta.prompt, negative: meta.negativePrompt ?? "")
        changeFields {
            $0.prompt = resolved.prompt
            $0.negativePrompt = resolved.negative
        }
    }

    /// Replays a completed generation's shared settings back into the form.
    /// `newSeed == true` (Remix) resets the seed to random; otherwise the original
    /// seed is restored. LoRAs are restored when present in the sidecar.
    func applySharedFields(of meta: Sidecar, newSeed: Bool) {
        changeFields { form in
            form.prompt = meta.prompt
            form.negativePrompt = meta.negativePrompt ?? ""
            form.width = meta.width
            form.height = meta.height
            form.steps = meta.steps
            form.guidance = meta.guidance
            form.quantize = meta.quantize
            if let savedLoras = meta.loras {
                form.loras = savedLoras
            }
            form.imagePath = meta.imagePath ?? ""
            form.imageStrength = meta.imageStrength ?? 0.75
            form.board = meta.board ?? ""
            form.pidDecode = meta.pidDecode ?? false
            form.pidDegradeSigma = meta.pidDegradeSigma ?? 0.0
        }
        batchSeeds = []
        seed = newSeed ? -1 : meta.seed
    }

    /// Runs `change` on this object's shared fields. ``PromptImageForm`` is for
    /// value types too, so its setters are `mutating` and a class can't call
    /// them on `self`; through a reference the change still lands on this object.
    private func changeFields(_ change: (inout Self) -> Void) {
        var form = self
        change(&form)
    }
}

nonisolated extension Krea2Metadata: PromptImageSidecar {}

nonisolated extension ZImageMetadata: PromptImageSidecar {}
