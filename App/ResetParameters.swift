import Foundation

/// The fields Generate ▸ Reset Parameters to Model Defaults sets: a form's steps,
/// guidance, precision and size, and Ideogram's preset. Nil where the family's form
/// has no such field. The prompt, seed, LoRAs, images and folder are the user's
/// work and stay as they are (HIG-W9-01).
struct ModelStartingValues: Equatable {
    var steps: Int?
    var guidance: Double?
    var quantize: Int
    var width: Int
    var height: Int
    var preset: Ideogram4Preset?

    /// `resolved`'s values for a form that has every field but a preset.
    init(_ resolved: ModelDefaults.Resolved) {
        self.init(
            steps: resolved.steps, guidance: resolved.guidance, quantize: resolved.quantize,
            width: resolved.width, height: resolved.height
        )
    }

    init(steps: Int?, guidance: Double?, quantize: Int, width: Int, height: Int, preset: Ideogram4Preset? = nil) {
        self.steps = steps
        self.guidance = guidance
        self.quantize = quantize
        self.width = width
        self.height = height
        self.preset = preset
    }
}

extension FamilyForms {
    /// Puts the active form's starting values back to its model's, and returns the
    /// values it replaced, or nil when they already matched.
    @discardableResult
    func resetActiveToModelDefaults(settings: AppSettings) -> ModelStartingValues? {
        guard let form = active else { return nil }
        let before = form.startingValues
        let target = form.modelStartingValues(settings: settings)
        guard before != target else { return nil }
        form.startingValues = target
        return before
    }

    /// Whether Reset Parameters to Model Defaults would change the active form.
    func activeDiffersFromModelDefaults(settings: AppSettings) -> Bool {
        guard let form = active else { return false }
        return form.startingValues != form.modelStartingValues(settings: settings)
    }
}

extension ParamsPanelState {
    var startingValues: ModelStartingValues {
        get { ModelStartingValues(steps: steps, guidance: guidance, quantize: quantize, width: width, height: height) }
        set { set(newValue) }
    }

    /// A custom checkpoint starts from the defaults of the model it loads as.
    func modelStartingValues(settings: AppSettings) -> ModelStartingValues {
        ModelStartingValues(settings.resolvedDefaults(for: loadsAs))
    }

    private func set(_ values: ModelStartingValues) {
        writeTuning {
            steps = values.steps ?? steps
            guidance = values.guidance ?? guidance
        }
        quantize = values.quantize
        width = values.width
        height = values.height
    }
}

extension Krea2ParamsPanelState {
    var startingValues: ModelStartingValues {
        get { ModelStartingValues(steps: steps, guidance: guidance, quantize: quantize, width: width, height: height) }
        set { set(newValue) }
    }

    func modelStartingValues(settings: AppSettings) -> ModelStartingValues {
        ModelStartingValues(settings.resolvedDefaults(for: .krea2))
    }

    private func set(_ values: ModelStartingValues) {
        steps = values.steps ?? steps
        guidance = values.guidance ?? guidance
        quantize = values.quantize
        width = values.width
        height = values.height
    }
}

extension ZImageParamsPanelState {
    var startingValues: ModelStartingValues {
        get { ModelStartingValues(steps: steps, guidance: guidance, quantize: quantize, width: width, height: height) }
        set { set(newValue) }
    }

    /// The picked variant's: Turbo and Base differ in steps and guidance.
    func modelStartingValues(settings: AppSettings) -> ModelStartingValues {
        ModelStartingValues(settings.resolvedDefaults(for: variant))
    }

    private func set(_ values: ModelStartingValues) {
        steps = values.steps ?? steps
        guidance = values.guidance ?? guidance
        quantize = values.quantize
        width = values.width
        height = values.height
    }
}

extension Qwen21ParamsPanelState {
    /// Qwen 2.1 Turbo runs without guidance, so its form has none.
    var startingValues: ModelStartingValues {
        get { ModelStartingValues(steps: steps, guidance: nil, quantize: quantize, width: width, height: height) }
        set {
            steps = newValue.steps ?? steps
            quantize = newValue.quantize
            width = newValue.width
            height = newValue.height
        }
    }

    func modelStartingValues(settings: AppSettings) -> ModelStartingValues {
        var values = ModelStartingValues(settings.resolvedDefaults(for: .qwen21Turbo))
        values.guidance = nil
        return values
    }
}

extension Ideogram4ParamsPanelState {
    /// Ideogram 4's built-in starting values: the Normal preset, Q8, and the
    /// aspect presets' megapixel target at 1:1.
    static func modelStartingValues(settings: AppSettings) -> ModelStartingValues {
        let d = settings.resolvedDefaults(for: .ideogram4)
        return ModelStartingValues(
            steps: nil, guidance: nil, quantize: d.quantize, width: d.width, height: d.height, preset: .normal
        )
    }

    /// The preset carries Ideogram's steps and guidance.
    var startingValues: ModelStartingValues {
        get { ModelStartingValues(steps: nil, guidance: nil, quantize: quantize, width: width, height: height, preset: preset) }
        set {
            quantize = newValue.quantize
            width = newValue.width
            height = newValue.height
            preset = newValue.preset ?? preset
        }
    }

    func modelStartingValues(settings: AppSettings) -> ModelStartingValues {
        Self.modelStartingValues(settings: settings)
    }
}
