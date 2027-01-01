import Foundation

extension ModelDefaultsView {
    /// The form a Settings → Models row shows. Chosen by family in one
    /// exhaustive switch, so a new family is a compile error here instead of
    /// a silent fall-through to Flux's form.
    enum FormKind: Equatable {
        /// FLUX.2 and FLUX 3: the form with ComfyUI file pickers for each variant.
        case fluxComfy(FluxModelVariant)
        /// Any other Flux model (the custom checkpoint).
        case flux(FluxModelVariant)
        case ideogram4
        case krea2
        case zimage(FluxModelVariant)
        case qwen21
        case seedVR2
        case kandinsky

        /// True for the forms with ComfyUI file pickers, which ask the server
        /// for its files when they open.
        var discoversServerFiles: Bool {
            switch self {
            case .fluxComfy, .krea2, .qwen21, .seedVR2, .kandinsky: true
            case .flux, .ideogram4, .zimage: false
            }
        }

        init(_ selection: Selection) {
            switch selection {
            case .seedVR2: self = .seedVR2
            case .kandinsky: self = .kandinsky
            case let .model(model): self.init(model)
            }
        }

        private init(_ model: FluxModelVariant) {
            switch model.family {
            case .flux:
                let onComfy = FluxModelVariant.builtIn.contains(model) || model.isFlux3
                self = onComfy ? .fluxComfy(model) : .flux(model)
            case .ideogram4: self = .ideogram4
            case .krea2: self = .krea2
            case .zimage: self = .zimage(model)
            case .qwen21: self = .qwen21
            case .seedvr2: self = .seedVR2
            case .kandinsky: self = .kandinsky
            }
        }
    }
}
