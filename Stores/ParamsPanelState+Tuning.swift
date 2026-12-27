import Foundation

/// Flux's steps and guidance belong to one model at a time: a distilled 4-step model and a
/// 50-step base can't share them. The live pair is ``ParamsPanelState/tuningModel``'s. A picker
/// move shelves it under that model and takes the new model's last pair, or its starting values,
/// and ``LastForms`` saves every model's pair.
extension ParamsPanelState {
    /// The Flux model the selection runs as, or nil while it runs as another family.
    private var tunableTarget: FluxModelVariant? {
        loadsAs.family == .flux ? loadsAs : nil
    }

    /// Every model's pair as ``FluxFormState`` saves it, the live one included.
    var savedTuning: [String: FluxTuning]? {
        var all = shelvedTuning
        if let tuningModel {
            all[tuningModel] = FluxTuning(steps: steps, guidance: guidance)
        }
        return all.isEmpty ? nil : Dictionary(uniqueKeysWithValues: all.map { ($0.key.rawValue, $0.value) })
    }

    /// Takes the saved pairs, then the selection's: its last pair, else its starting values.
    func loadTuning(_ saved: [String: FluxTuning]?, settings: AppSettings) {
        shelvedTuning = Dictionary(uniqueKeysWithValues: (saved ?? [:]).compactMap { key, value in
            FluxModelVariant(rawValue: key).map { ($0, value) }
        })
        tuningModel = nil
        retune(settings: settings)
    }

    /// The picker moved: shelves the live pair under its model, then takes the new model's last
    /// pair, else its starting values. Does nothing when the pair is already the selection's.
    func retune(settings: AppSettings) {
        guard let target = tunableTarget, target != tuningModel else { return }
        shelveTuning()
        let saved = shelvedTuning[target]
        let d = settings.resolvedDefaults(for: target)
        steps = saved.map { target.clampedSteps($0.steps) } ?? d.steps
        guidance = saved?.guidance ?? d.guidance
        tuningModel = target
    }

    /// Writes values set for the selection as it is now (a replay, an undo, a reset), shelving
    /// the live pair under its model first, so it isn't filed under the new one.
    func writeTuning(_ write: () -> Void) {
        shelveTuning()
        write()
        tuningModel = tunableTarget
    }

    private func shelveTuning() {
        if let tuningModel {
            shelvedTuning[tuningModel] = FluxTuning(steps: steps, guidance: guidance)
        }
    }
}
