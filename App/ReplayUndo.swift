import Foundation

/// A params form whose fields a replay (Remix, Apply Settings) writes can be read
/// and put back, so Edit ▸ Undo can take a replay back. The fields are the ones
/// the family's `apply(metadata:newSeed:)` sets.
protocol ReplayUndoableForm: AnyObject {
    associatedtype ReplayFields: Equatable
    var replayFields: ReplayFields { get set }
}

/// The model picker and one family's replayed fields at one moment.
struct ReplaySnapshot {
    private let value: Any
    private let equals: (Any) -> Bool
    private let put: () -> Void

    fileprivate init<Value: Equatable>(_ value: Value, restore: @escaping () -> Void) {
        self.value = value
        equals = { ($0 as? Value) == value }
        put = restore
    }

    /// Puts the picker and the form back as they were.
    func restore() {
        put()
    }

    /// Whether `other` holds the same picker and fields, so a replay between
    /// the two changed nothing.
    func matches(_ other: Self) -> Bool {
        equals(other.value)
    }
}

/// The picker and one family's replayed fields, compared as one value.
private struct ReplayCapturedState<Fields: Equatable>: Equatable {
    let model: FluxModelVariant
    let customModelRepo: String
    let customBaseModel: FluxModelVariant
    let fields: Fields
}

extension ReplayAction {
    /// The model picker and the form that replaying `sidecar` would change, as
    /// they are now. Restoring it arms the picker guard a replay arms. Nil when
    /// the sidecar has nothing to replay.
    func capture(for sidecar: AnySidecar) -> ReplaySnapshot? {
        guard let target = sidecar.replayTarget else { return nil }
        return switch target {
        case .flux: capture(forms.flux)
        case .ideogram4: capture(forms.ideogram4)
        case .krea2: capture(forms.krea2)
        case .zimage: capture(forms.zimage)
        case .qwen21: capture(forms.qwen21)
        case .seedVR2, .kandinsky: nil
        }
    }

    private func capture(_ form: some ReplayUndoableForm) -> ReplaySnapshot {
        let picker = forms.flux
        let state = ReplayCapturedState(
            model: picker.model, customModelRepo: picker.customModelRepo,
            customBaseModel: picker.customBaseModel, fields: form.replayFields
        )
        return ReplaySnapshot(state) {
            armGuard(model: state.model, customBase: state.customBaseModel)
            picker.customModelRepo = state.customModelRepo
            picker.customBaseModel = state.customBaseModel
            picker.model = state.model
            form.replayFields = state.fields
        }
    }
}

extension ParamsPanelState: @MainActor ReplayUndoableForm {
    struct ReplayFields: Equatable {
        var model: FluxModelVariant
        var customModelRepo: String
        var customBaseModel: FluxModelVariant
        var prompt: String
        var negativePrompt: String
        var width: Int
        var height: Int
        var steps: Int
        var guidance: Double
        var quantize: Int
        var lowRam: Bool
        var imagePath: String
        var imageStrength: Double
        var editImagePaths: [String]
        var isEditMode: Bool
        var loras: [LoraEntry]
        var board: String
        var pidDecode: Bool
        var pidDegradeSigma: Double
        var upsamplePrompt: Bool
        var layout: [Flux3LayoutElement]
        var editLayout: [Flux3LayoutElement]
        var seed: Int
        /// Which model the pair belongs to, and every other model's: a replay files them.
        var tuningModel: FluxModelVariant?
        var shelvedTuning: [FluxModelVariant: FluxTuning]
    }

    var replayFields: ReplayFields {
        get {
            ReplayFields(
                model: model, customModelRepo: customModelRepo, customBaseModel: customBaseModel,
                prompt: prompt, negativePrompt: negativePrompt, width: width, height: height,
                steps: steps, guidance: guidance, quantize: quantize, lowRam: lowRam,
                imagePath: imagePath, imageStrength: imageStrength, editImagePaths: editImagePaths,
                isEditMode: isEditMode, loras: loras, board: board, pidDecode: pidDecode,
                pidDegradeSigma: pidDegradeSigma, upsamplePrompt: upsamplePrompt,
                layout: layout, editLayout: editLayout, seed: seed,
                tuningModel: tuningModel, shelvedTuning: shelvedTuning
            )
        }
        set {
            model = newValue.model
            customModelRepo = newValue.customModelRepo
            customBaseModel = newValue.customBaseModel
            steps = newValue.steps
            guidance = newValue.guidance
            tuningModel = newValue.tuningModel
            shelvedTuning = newValue.shelvedTuning
            prompt = newValue.prompt
            negativePrompt = newValue.negativePrompt
            width = newValue.width
            height = newValue.height
            quantize = newValue.quantize
            lowRam = newValue.lowRam
            imagePath = newValue.imagePath
            imageStrength = newValue.imageStrength
            editImagePaths = newValue.editImagePaths
            isEditMode = newValue.isEditMode
            loras = newValue.loras
            board = newValue.board
            pidDecode = newValue.pidDecode
            pidDegradeSigma = newValue.pidDegradeSigma
            upsamplePrompt = newValue.upsamplePrompt
            layout = newValue.layout
            editLayout = newValue.editLayout
            seed = newValue.seed
        }
    }
}

extension Ideogram4ParamsPanelState: @MainActor ReplayUndoableForm {
    struct ReplayFields: Equatable {
        var caption: IdeogramCaption
        var usePlainPrompt: Bool
        var plainPrompt: String
        var preset: Ideogram4Preset
        var width: Int
        var height: Int
        var quantize: Int
        var lowRam: Bool
        var loras: [LoraEntry]
        var board: String
        var pidDecode: Bool
        var pidDegradeSigma: Double
        var batchSeeds: [Int]
        var seed: Int
    }

    var replayFields: ReplayFields {
        get {
            ReplayFields(
                caption: caption, usePlainPrompt: usePlainPrompt, plainPrompt: plainPrompt, preset: preset,
                width: width, height: height, quantize: quantize, lowRam: lowRam, loras: loras, board: board,
                pidDecode: pidDecode, pidDegradeSigma: pidDegradeSigma, batchSeeds: batchSeeds, seed: seed
            )
        }
        set {
            caption = newValue.caption
            usePlainPrompt = newValue.usePlainPrompt
            plainPrompt = newValue.plainPrompt
            preset = newValue.preset
            width = newValue.width
            height = newValue.height
            quantize = newValue.quantize
            lowRam = newValue.lowRam
            loras = newValue.loras
            board = newValue.board
            pidDecode = newValue.pidDecode
            pidDegradeSigma = newValue.pidDegradeSigma
            batchSeeds = newValue.batchSeeds
            seed = newValue.seed
        }
    }
}

extension Qwen21ParamsPanelState: @MainActor ReplayUndoableForm {
    struct ReplayFields: Equatable {
        var prompt: String
        var isEditMode: Bool
        var editImagePaths: [String]
        var matchReferenceSize: Bool
        var width: Int
        var height: Int
        var steps: Int
        var quantize: Int
        var loras: [LoraEntry]
        var board: String
        var enhancePrompt: Bool
        var batchSeeds: [Int]
        var seed: Int
    }

    var replayFields: ReplayFields {
        get {
            ReplayFields(
                prompt: prompt, isEditMode: isEditMode, editImagePaths: editImagePaths,
                matchReferenceSize: matchReferenceSize, width: width, height: height, steps: steps,
                quantize: quantize, loras: loras, board: board, enhancePrompt: enhancePrompt,
                batchSeeds: batchSeeds, seed: seed
            )
        }
        set {
            prompt = newValue.prompt
            isEditMode = newValue.isEditMode
            editImagePaths = newValue.editImagePaths
            matchReferenceSize = newValue.matchReferenceSize
            width = newValue.width
            height = newValue.height
            steps = newValue.steps
            quantize = newValue.quantize
            loras = newValue.loras
            board = newValue.board
            enhancePrompt = newValue.enhancePrompt
            batchSeeds = newValue.batchSeeds
            seed = newValue.seed
        }
    }
}

/// Krea 2's and Z-Image's replayed fields: the shared ones, held in the family's
/// saved-form type, plus the seed.
struct PromptImageReplayFields<Shared: PromptImageForm & Equatable>: Equatable {
    var shared: Shared
    var batchSeeds: [Int]
    var seed: Int
}

extension Krea2ParamsPanelState: @MainActor ReplayUndoableForm {
    var replayFields: PromptImageReplayFields<Krea2FormState> {
        get {
            var shared = Krea2FormState()
            shared.copySharedFields(from: self)
            return PromptImageReplayFields(shared: shared, batchSeeds: batchSeeds, seed: seed)
        }
        set {
            takeSharedFields(from: newValue.shared)
            batchSeeds = newValue.batchSeeds
            seed = newValue.seed
        }
    }
}

extension ZImageParamsPanelState: @MainActor ReplayUndoableForm {
    var replayFields: PromptImageReplayFields<ZImageFormState> {
        get {
            var shared = ZImageFormState()
            shared.variant = variant
            shared.copySharedFields(from: self)
            return PromptImageReplayFields(shared: shared, batchSeeds: batchSeeds, seed: seed)
        }
        set {
            variant = newValue.shared.variant
            takeSharedFields(from: newValue.shared)
            batchSeeds = newValue.batchSeeds
            seed = newValue.seed
        }
    }
}
