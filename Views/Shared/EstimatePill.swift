import SwiftUI

/// A neutral capsule carrying a size estimate: the model picker's RAM and disk
/// pills, and the Models window's per-quant download and RAM labels. The text stays
/// `.secondary`; only the leading glyph takes a status role (HIG-W8-05).
struct EstimatePill: View {
    /// The glyph colour for a RAM fit.
    static func glyphColor(for fit: RAMFit) -> Color {
        fit.role.color
    }

    let text: LocalizedStringKey
    let systemImage: String
    /// The glyph's status, or nil for a plain estimate.
    var role: StatusRole?

    var body: some View {
        Label {
            Text(text).foregroundStyle(.secondary)
        } icon: {
            Image(systemName: systemImage).foregroundStyle(role?.color ?? .secondary)
        }
        .font(.caption2)
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(.fill.tertiary, in: Capsule())
    }
}
