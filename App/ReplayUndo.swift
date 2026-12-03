import Foundation

/// A params form whose fields a replay (Remix, Apply Settings) writes can be read
/// and put back, so Edit ▸ Undo can take a replay back. The fields are the ones
/// the family's `apply(metadata:newSeed:)` sets.
protocol ReplayUndoableForm: AnyObject {
    associatedtype ReplayFields
    var replayFields: ReplayFields { get set }
}

extension ReplayAction {
    /// The model picker and the form that replaying `sidecar` would change, as they
    /// are now. Calling the result puts them back, with the picker guard a replay
    /// arms. Nil when the sidecar has nothing to replay.
    func capture(for sidecar: AnySidecar) -> (() -> Void)? {
        guard let target = sidecar.replayTarget else { return nil }
        let restoreForm: () -> Void
        switch target {
        case .flux: restoreForm = capture(forms.flux)
        case .ideogram4: restoreForm = capture(forms.ideogram4)
        case .krea2: restoreForm = capture(forms.krea2)
        case .zimage: restoreForm = capture(forms.zimage)
        case .qwen21: restoreForm = capture(forms.qwen21)
        case .seedVR2: return nil
        }
        let picker = forms.flux
        let model = picker.model
        let repo = picker.customModelRepo
        let base = picker.customBaseModel
        return {
            armGuard(model: model, customBase: base)
            picker.customModelRepo = repo
            picker.customBaseModel = base
            picker.model = model
            restoreForm()
        }
    }

    private func capture(_ form: some ReplayUndoableForm) -> () -> Void {
        let fields = form.replayFields
        return { form.replayFields = fields }
    }
}

extension ParamsPanelState: ReplayUndoableForm {
    struct ReplayFields {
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
                layout: layout, editLayout: editLayout, seed: seed
            )
        }
        set {
            model = newValue.model
            customModelRepo = newValue.customModelRepo
            customBaseModel = newValue.customBaseModel
            prompt = newValue.prompt
            negativePrompt = newValue.negativePrompt
            width = newValue.width
            height = newValue.height
            steps = newValue.steps
            guidance = newValue.guidance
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

extension Ideogram4ParamsPanelState: ReplayUndoableForm {
    struct ReplayFields {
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

extension Qwen21ParamsPanelState: ReplayUndoableForm {
    struct ReplayFields {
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
struct PromptImageReplayFields<Shared: PromptImageForm> {
    var shared: Shared
    var batchSeeds: [Int]
    var seed: Int
}

extension Krea2ParamsPanelState: ReplayUndoableForm {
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

extension ZImageParamsPanelState: ReplayUndoableForm {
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
