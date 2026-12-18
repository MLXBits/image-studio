import SwiftUI

/// A status line: the role's glyph in the role's hue, the text in `.secondary`
/// (an error's message in `.primary`, since it is what the user must act on).
/// The hue never goes on the text: system hues as text miss 4.5:1 on the Light
/// window (HIG-W8-23), and the glyph's shape carries the status without colour.
struct StatusLabel: View {
    private let text: Text
    private let role: StatusRole
    private let systemImage: String?
    private let font: Font

    var body: some View {
        Label {
            text.foregroundStyle(role == .error ? .primary : .secondary)
        } icon: {
            if let systemImage {
                Image(systemName: systemImage).foregroundStyle(role.color).accessibilityHidden(true)
            } else {
                StatusGlyph(role)
            }
        }
        .font(font)
    }

    /// `systemImage` replaces the role's glyph where a more specific one says more
    /// (a lock for lost folder access); the role still sets its hue.
    init(_ text: LocalizedStringKey, role: StatusRole, systemImage: String? = nil, font: Font = .caption) {
        self.text = Text(text)
        self.role = role
        self.systemImage = systemImage
        self.font = font
    }

    init(verbatim text: String, role: StatusRole, systemImage: String? = nil, font: Font = .caption) {
        self.text = Text(verbatim: text)
        self.role = role
        self.systemImage = systemImage
        self.font = font
    }
}

/// A status role's glyph alone, for a row whose text sits elsewhere. Hidden from
/// VoiceOver: the row's text or label says the status.
struct StatusGlyph: View {
    let role: StatusRole

    var body: some View {
        Image(systemName: role.systemImage)
            .foregroundStyle(role.color)
            .accessibilityHidden(true)
    }

    init(_ role: StatusRole) {
        self.role = role
    }
}
