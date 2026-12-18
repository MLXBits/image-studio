import SwiftUI

nonisolated extension RAMFit {
    var color: Color {
        switch self {
        case .comfortable: StatusRole.ready.color
        case .tight: StatusRole.caution.color
        case .strained: StatusRole.warning.color
        case .tooBig: StatusRole.error.color
        }
    }

    /// A shape per tier, for when colour can't carry the fit: shown with
    /// Differentiate Without Color on. Green and red alone read alike to many.
    var systemImage: String {
        switch self {
        case .comfortable: "checkmark.circle.fill"
        case .tight: "exclamationmark.circle.fill"
        case .strained: "exclamationmark.triangle.fill"
        case .tooBig: "xmark.octagon.fill"
        }
    }
}
