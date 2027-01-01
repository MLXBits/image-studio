import ImageIO
import SwiftUI

struct ImageMetadataInfo {
    var prompt: String
    var negativePrompt: String
    var modelName: String
    var seed: Int?
    var width: Int
    var height: Int
    var steps: Int
    var guidance: Double
    var loras: [LoraEntry]
    var filePath: String?
    var log: String?
    var generationTime: String?
    /// Optional qualifier appended to the resolution field, e.g. "from 1024×1024"
    /// for a SeedVR2 upscale so the original (pre-upscale) size stays visible.
    var resolutionNote: String?
    /// FLUX 3 layout boxes the image was generated with; nil when there were none.
    var layoutBoxCount: Int?

    /// Pixel count in megapixels, e.g. "1.3 MP". Sub-megapixel sizes get a second
    /// decimal so 512×512 reads "0.26 MP" rather than rounding to "0.3 MP".
    var megapixelText: String {
        let mp = Double(width * height) / 1_000_000
        return "\(DisplayNumber.text(mp, fractionDigits: mp < 1 ? 2 : 1)) MP"
    }

    /// "1 box" or "N boxes"; nil when there is no layout.
    var layoutText: String? {
        layoutBoxCount.map { $0 == 1 ? "1 box" : "\($0) boxes" }
    }

    /// What VoiceOver says for the image: the start of its prompt, the model, and
    /// the size. Spoken for every result, so the prompt is cut short.
    var imageDescription: String {
        var parts: [String] = []
        let prompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !prompt.isEmpty {
            parts.append(Self.shortened(prompt, to: Self.describedPromptLength))
        }
        if !modelName.isEmpty, modelName != Self.unknownModel {
            parts.append(modelName)
        }
        if width > 0, height > 0 {
            parts.append(String(localized: "\(width) by \(height) pixels", comment: "Image size, spoken by VoiceOver"))
        }
        return parts.isEmpty ? String(localized: "Image") : parts.joined(separator: ", ")
    }

    /// Resolution string shown in the grid, with the optional source-size note.
    var resolutionText: String {
        // `init(path:)` has no metadata to read, so leave the 0×0 placeholder bare.
        let base = width > 0 && height > 0
            ? "\(width)×\(height) · \(megapixelText)"
            : "\(width)×\(height)"
        if let note = resolutionNote {
            return "\(base) (\(note))"
        }
        return base
    }

    init(job: FluxJob) {
        prompt = job.prompt
        negativePrompt = job.negativePrompt
        modelName = job.model == .custom ? "Custom" : job.model.displayName
        seed = job.resolvedSeed
        width = job.width
        height = job.height
        steps = job.steps
        guidance = job.guidance
        loras = job.loras
        filePath = job.outputPath
        applyPidUpscale(job.pidDecode, degradeSigma: job.pidDegradeSigma)
        // A FLUX 3 edit took its first reference's size: the form size isn't the output size.
        if job.followsReferenceSize, let path = job.outputPath, let size = imagePixelSize(at: path) {
            (width, height) = size
        }
        log = job.log.isEmpty ? nil : job.log
        if job.seeds.isEmpty {
            generationTime = Self.elapsed(from: job.startedAt, to: job.completedAt)
        }
    }

    init(flux meta: GenerationMetadata, path: String) {
        prompt = meta.prompt
        negativePrompt = meta.negativePrompt
        modelName = meta.model == .custom ? "Custom" : meta.model.displayName
        seed = meta.seed
        width = meta.width
        height = meta.height
        steps = meta.steps
        guidance = meta.guidance
        loras = meta.loras
        filePath = path
        layoutBoxCount = meta.layout.flatMap { $0.isEmpty ? nil : $0.count }
        applyPidUpscale(meta.pidDecode ?? false, degradeSigma: meta.pidDegradeSigma)
        // A FLUX 3 edit took its first reference's size: the form size isn't the output size.
        let loadsAs = meta.model == .custom ? meta.customBaseModel : meta.model
        if loadsAs.isFlux3, meta.editImagePaths?.isEmpty == false, let size = imagePixelSize(at: path) {
            (width, height) = size
        }
        log = meta.log
        generationTime = Self.elapsed(from: meta.startedAt, to: meta.generatedAt)
    }

    init(ideogram4Job job: Ideogram4Job) {
        prompt = job.usePlainPrompt ? job.plainPrompt : job.caption.highLevelDescription
        negativePrompt = ""
        modelName = "Ideogram 4"
        seed = job.resolvedSeed ?? job.seed
        width = job.width
        height = job.height
        steps = job.preset.stepCount
        guidance = 1.0
        loras = job.loras
        filePath = job.outputPath
        applyPidUpscale(job.pidDecode, degradeSigma: job.pidDegradeSigma)
        log = job.log.isEmpty ? nil : job.log
        generationTime = Self.elapsed(from: job.startedAt, to: job.completedAt)
    }

    init(ideogram4 meta: Ideogram4Metadata, path: String) {
        prompt = meta.usePlainPrompt ? meta.plainPrompt : meta.caption.highLevelDescription
        negativePrompt = ""
        modelName = "Ideogram 4"
        seed = meta.seed
        width = meta.width
        height = meta.height
        steps = meta.preset.stepCount
        guidance = 1.0
        loras = meta.loras ?? []
        filePath = path
        applyPidUpscale(meta.pidDecode ?? false, degradeSigma: meta.pidDegradeSigma)
        log = meta.log
        generationTime = Self.elapsed(from: meta.startedAt, to: meta.generatedAt)
    }

    init(krea2Job job: Krea2Job) {
        prompt = job.prompt
        negativePrompt = job.guidance != 1.0 ? job.negativePrompt : ""
        modelName = "Krea 2 Turbo"
        seed = job.resolvedSeed ?? job.seed
        width = job.width
        height = job.height
        steps = job.steps
        guidance = job.guidance
        loras = job.loras
        filePath = job.outputPath
        applyPidUpscale(job.pidDecode, degradeSigma: job.pidDegradeSigma)
        log = job.log.isEmpty ? nil : job.log
        if job.seeds.isEmpty {
            generationTime = Self.elapsed(from: job.startedAt, to: job.completedAt)
        }
    }

    init(krea2 meta: Krea2Metadata, path: String) {
        prompt = meta.prompt
        negativePrompt = meta.negativePrompt ?? ""
        modelName = "Krea 2 Turbo"
        seed = meta.seed
        width = meta.width
        height = meta.height
        steps = meta.steps
        guidance = meta.guidance
        loras = meta.loras ?? []
        filePath = path
        applyPidUpscale(meta.pidDecode ?? false, degradeSigma: meta.pidDegradeSigma)
        log = meta.log
        generationTime = Self.elapsed(from: meta.startedAt, to: meta.generatedAt)
    }

    init(zimageJob job: ZImageJob) {
        prompt = job.prompt
        negativePrompt = job.isTurbo ? "" : job.negativePrompt
        modelName = job.modelVariant.displayName
        seed = job.resolvedSeed ?? job.seed
        width = job.width
        height = job.height
        steps = job.steps
        guidance = job.guidance
        loras = job.loras
        filePath = job.outputPath
        applyPidUpscale(job.pidDecode, degradeSigma: job.pidDegradeSigma)
        log = job.log.isEmpty ? nil : job.log
        if job.seeds.isEmpty {
            generationTime = Self.elapsed(from: job.startedAt, to: job.completedAt)
        }
    }

    init(zimage meta: ZImageMetadata, path: String) {
        prompt = meta.prompt
        negativePrompt = meta.negativePrompt ?? ""
        modelName = meta.resolvedVariant.displayName
        seed = meta.seed
        width = meta.width
        height = meta.height
        steps = meta.steps
        guidance = meta.guidance
        loras = meta.loras ?? []
        filePath = path
        applyPidUpscale(meta.pidDecode ?? false, degradeSigma: meta.pidDegradeSigma)
        log = meta.log
        generationTime = Self.elapsed(from: meta.startedAt, to: meta.generatedAt)
    }

    init(seedVR2 meta: SeedVR2Metadata, path: String) {
        self.init(
            upscaleModel: meta.model == "seedvr2-7b" ? "SeedVR2 7B" : "SeedVR2 3B", scale: meta.scale,
            settings: Self.softnessText(meta.softness), seed: meta.seed, source: meta.source, width: meta.width, height: meta.height
        )
        filePath = path
        log = meta.log
        generationTime = Self.elapsed(from: meta.startedAt, to: meta.generatedAt)
    }

    init(seedVR2Job job: SeedVR2Job) {
        self.init(
            upscaleModel: job.modelLabel, scale: job.scale, settings: Self.softnessText(job.softness),
            seed: job.resolvedSeed ?? job.seed, source: job.source,
            width: job.width, height: job.height
        )
        filePath = job.outputPath
        log = job.log.isEmpty ? nil : job.log
        generationTime = Self.elapsed(from: job.startedAt, to: job.completedAt)
    }

    init(kandinsky meta: KandinskyMetadata, path: String) {
        let model = KandinskyModel(rawValue: meta.model) ?? .full
        self.init(
            upscaleModel: "\(Terms.kandinsky) \(model.sizeLabel)", scale: meta.scale,
            settings: KandinskyJob.creativityLabel(meta.creativity),
            seed: nil, source: meta.source, width: meta.width, height: meta.height
        )
        filePath = path
        log = meta.log
        generationTime = Self.elapsed(from: meta.startedAt, to: meta.generatedAt)
    }

    @MainActor init(kandinskyJob job: KandinskyJob) {
        self.init(
            upscaleModel: job.modelLabel, scale: job.scale, settings: KandinskyJob.creativityLabel(job.creativity),
            seed: nil, source: job.source, width: job.width, height: job.height
        )
        filePath = job.outputPath
        log = job.log.isEmpty ? nil : job.log
        generationTime = Self.elapsed(from: job.startedAt, to: job.completedAt)
    }

    /// An upscale, source-forward: the original prompt, LoRAs and recipe (it's the same
    /// image, just larger), with the upscale noted in the model line. A source that
    /// carried no sidecar shows the upscale's own `settings` instead.
    private init(
        upscaleModel: String, scale: Int, settings: String, seed upscaleSeed: Int?, source: UpscaleSource, width: Int, height: Int
    ) {
        self.width = width
        self.height = height
        if let src = UpscaleDisplayFields(source: source) {
            prompt = src.prompt
            negativePrompt = src.negativePrompt
            modelName = "\(upscaleModel) · \(scale)× ← \(src.sourceModel)"
            seed = src.seed
            steps = src.steps
            guidance = src.guidance
            loras = src.loras
            resolutionNote = "from \(src.width)×\(src.height)"
        } else {
            prompt = "Upscale \(scale)× · \(settings)"
            negativePrompt = ""
            modelName = upscaleModel
            seed = upscaleSeed
            steps = 0
            guidance = 1.0
            loras = []
        }
    }

    @MainActor init(qwen21Job job: Qwen21Job) {
        var meta = Qwen21Metadata.from(job: job)
        meta.seed = job.resolvedSeed ?? job.seed
        self.init(qwen21: meta, path: job.outputPath)
        if !job.seeds.isEmpty {
            generationTime = nil // a batch's start/end span every seed
        }
    }

    init(qwen21 meta: Qwen21Metadata, path: String?) {
        prompt = meta.prompt
        negativePrompt = ""
        let refs = meta.editImagePaths?.count ?? 0
        modelName = FluxModelVariant.qwen21Turbo.displayName + (meta.isEditMode ? " · Edit, \(refs) ref" : "")
        seed = meta.seed
        width = meta.width
        height = meta.height
        steps = meta.steps
        guidance = 1.0
        loras = meta.loras ?? []
        filePath = path
        log = meta.log
        // An edit that followed its references: the form size isn't the output size.
        if meta.matchReferenceSize == true, let path, let size = imagePixelSize(at: path) {
            (width, height) = size
        }
        generationTime = Self.elapsed(from: meta.startedAt, to: meta.generatedAt)
    }

    init(path: String) {
        prompt = ""; negativePrompt = ""; modelName = Self.unknownModel
        seed = nil; width = 0; height = 0; steps = 0; guidance = 1.0; loras = []
        filePath = path; log = nil; generationTime = nil
    }

    /// Re-points the resolution fields at the file actually on disk when PiD
    /// decoded it. The recorded width/height are the *generation* size — PiD emits
    /// 4x that — so show the real dimensions with the source size noted, which is
    /// how a SeedVR2 upscale already reads.
    private mutating func applyPidUpscale(_ pidDecode: Bool, degradeSigma: Double? = nil) {
        guard pidDecode, width > 0, height > 0 else { return }
        var note = "PiD \(PidDecode.scaleFactor)× from \(width)×\(height)"
        // Only when it applied: a run at 0 is the default and adds nothing to read.
        if let degradeSigma, degradeSigma > 0 {
            note += ", degrade σ \(DisplayNumber.text(degradeSigma, fractionDigits: 2))"
        }
        resolutionNote = note
        width *= PidDecode.scaleFactor
        height *= PidDecode.scaleFactor
    }
}

/// Reads only the file header, not the pixels.
/// An image's pixel size as displayed: EXIF orientations 5–8 (rotated 90°) swap width and height.
nonisolated func imagePixelSize(at path: String) -> (Int, Int)? {
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let w = props[kCGImagePropertyPixelWidth] as? Int,
          let h = props[kCGImagePropertyPixelHeight] as? Int else { return nil }
    let orientation = props[kCGImagePropertyOrientation] as? Int ?? 1
    return orientation >= 5 ? (h, w) : (w, h)
}

extension ImageMetadataInfo {
    /// The info for a gallery image, from whichever family's sidecar it has; an
    /// image without one shows only what the file itself says.
    init(galleryItem item: GalleryItem) {
        self.init(sidecar: item.sidecar, path: item.path)
    }

    init(sidecar: AnySidecar?, path: String) {
        self = switch sidecar {
        case let .flux(meta): ImageMetadataInfo(flux: meta, path: path)
        case let .ideogram4(meta): ImageMetadataInfo(ideogram4: meta, path: path)
        case let .krea2(meta): ImageMetadataInfo(krea2: meta, path: path)
        case let .zimage(meta): ImageMetadataInfo(zimage: meta, path: path)
        case let .qwen21(meta): ImageMetadataInfo(qwen21: meta, path: path)
        case let .seedVR2(meta): ImageMetadataInfo(seedVR2: meta, path: path)
        case let .kandinsky(meta): ImageMetadataInfo(kandinsky: meta, path: path)
        case nil: ImageMetadataInfo(path: path)
        }
    }
}

extension ImageMetadataInfo {
    /// The Time row: whole minutes and seconds from `started` to `ended`, in the
    /// locale's duration format, or nil when either is unknown (sidecars from before
    /// start times were recorded).
    static func elapsed(from started: Date?, to ended: Date?, locale: Locale = .current) -> String? {
        guard let started, let ended else { return nil }
        let secs = Int(ended.timeIntervalSince(started))
        return Duration.seconds(secs).formatted(.units(allowed: [.minutes, .seconds], width: .narrow).locale(locale))
    }
}

extension ImageMetadataInfo {
    /// The model name of an image with no sidecar to say which model made it.
    static let unknownModel = "Unknown"

    /// The most of a prompt ``imageDescription`` reads before it stops.
    static let describedPromptLength = 120

    private static func softnessText(_ softness: Double) -> String {
        "softness \(DisplayNumber.text(softness, fractionDigits: 2))"
    }

    /// `text` cut at the last word break within `limit` characters, with an
    /// ellipsis; unchanged when it fits.
    static func shortened(_ text: String, to limit: Int) -> String {
        guard text.count > limit else { return text }
        let head = text.prefix(limit)
        var cut = head.lastIndex(where: \.isWhitespace).map { head[..<$0] } ?? head
        while let last = cut.last, last.isWhitespace || ",;:.-—".contains(last) {
            cut = cut.dropLast()
        }
        return cut + "…"
    }
}
