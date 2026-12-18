import SwiftUI

nonisolated extension RAMFit {
    /// The fit's status role: its hue. `systemImage` keeps the four shapes.
    var role: StatusRole {
        switch self {
        case .comfortable: .ready
        case .tight: .caution
        case .strained: .warning
        case .tooBig: .error
        }
    }

    var color: Color {
        role.color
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
