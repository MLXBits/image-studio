import SwiftUI

/// The one capsule for a count, a tag or a category ("Server", "SFW"): `.secondary`
/// text on `.fill.tertiary`, no hue (HIG-W8-25). A status rides on the glyph only.
struct NeutralChip: View {
    private let text: Text
    private let systemImage: String?
    private let role: StatusRole?

    var body: some View {
        HStack(spacing: 2) {
            if let glyph = systemImage ?? role?.systemImage {
                Image(systemName: glyph)
                    .foregroundStyle(role?.color ?? .secondary)
                    .accessibilityHidden(true)
            }
            text.foregroundStyle(.secondary)
        }
        .font(.caption2)
        .padding(.horizontal, 5)
        .padding(.vertical, 1)
        .background(.fill.tertiary, in: Capsule())
    }

    /// `role` tints the glyph (its own glyph unless `systemImage` names another).
    init(_ text: LocalizedStringKey, systemImage: String? = nil, role: StatusRole? = nil) {
        self.text = Text(text)
        self.systemImage = systemImage
        self.role = role
    }

    init(verbatim text: String, systemImage: String? = nil, role: StatusRole? = nil) {
        self.text = Text(verbatim: text)
        self.systemImage = systemImage
        self.role = role
    }
}
