import Observation
import SwiftUI

/// Which entry the Models window shows, and the hand-off back to the main window.
@Observable
final class ModelManagerRouter {
    enum Item: Hashable {
        case model(FluxModelVariant)
        case custom
        case seedVR2
        case kandinsky
        case gemma
    }

    /// A custom checkpoint: its repo or path, and the model it loads as.
    struct CustomCheckpoint: Equatable {
        var repo: String
        var loadsAs: FluxModelVariant
    }

    /// A "Use this" request the main window applies to its model and precision.
    struct UseRequest: Equatable {
        let model: FluxModelVariant
        let quantize: Int
        /// Set when `model` is `.custom`.
        var custom: CustomCheckpoint?
        let id = UUID()

        init(model: FluxModelVariant, quantize: Int) {
            self.model = model
            self.quantize = quantize
        }

        init(custom: CustomCheckpoint) {
            model = .custom
            quantize = 0
            self.custom = custom
        }
    }

    /// What the main window does with a ``UseRequest``.
    enum UseOutcome: Equatable {
        /// A job is running, so the selection stays where it is.
        case ignore
        /// The model is already picked: only the precision changes.
        case setQuantize
        /// A custom checkpoint is already picked: only its repo and target change.
        case setCustom
        /// Switch the model, then set the precision after its reset to defaults.
        case switchModel
    }

    /// Where the Models window's entry is kept between launches (HIG-W1-06).
    static let selectionKey = "modelsWindowSelection"

    /// The Models window entry for `model`: a custom checkpoint has its own.
    static func item(for model: FluxModelVariant) -> Item {
        model == .custom ? .custom : .model(model)
    }

    /// The main window's answer to `request` while it shows `currentModel`.
    static func outcome(of request: UseRequest, currentModel: FluxModelVariant, busy: Bool) -> UseOutcome {
        if busy {
            return .ignore
        }
        guard request.model == currentModel else { return .switchModel }
        return request.custom == nil ? .setQuantize : .setCustom
    }

    /// The Models window's entry, kept between launches.
    var selection: Item? {
        didSet {
            defaults.set(selection?.storageValue, forKey: Self.selectionKey)
        }
    }

    var pendingUse: UseRequest?
    /// The main window's custom checkpoint, which the Custom entry starts its draft from.
    var mainCustom = CustomCheckpoint(repo: "", loadsAs: .flux2Klein9B)
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        selection = defaults.string(forKey: Self.selectionKey).flatMap { Item(storageValue: $0) }
            ?? .model(.flux3Klein)
    }

    func show(_ item: Item, open: OpenWindowAction) {
        selection = item
        open(id: ModelManagerView.windowID)
    }
}

extension ModelManagerRouter.Item {
    /// The entry as stored: "model:<variant>", "custom", "seedVR2", "kandinsky" or "gemma".
    var storageValue: String {
        switch self {
        case let .model(variant): "model:\(variant.rawValue)"
        case .custom: "custom"
        case .seedVR2: "seedVR2"
        case .kandinsky: "kandinsky"
        case .gemma: "gemma"
        }
    }

    /// Nil for an entry this build doesn't know, such as a retired model's.
    init?(storageValue: String) {
        switch storageValue {
        case "custom": self = .custom
        case "seedVR2": self = .seedVR2
        case "kandinsky": self = .kandinsky
        case "gemma": self = .gemma
        default:
            let prefix = "model:"
            guard storageValue.hasPrefix(prefix),
                  let variant = FluxModelVariant(rawValue: String(storageValue.dropFirst(prefix.count)))
            else { return nil }
            self = ModelManagerRouter.item(for: variant)
        }
    }
}
