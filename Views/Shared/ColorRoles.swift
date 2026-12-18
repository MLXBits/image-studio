import AppKit
import SwiftUI

// Every colour the app draws comes from this file (HIG B14a; AGENTS.md › Colours).
// System semantic colours first, under role names; Color Sets in Assets.xcassets only
// where the system has none, each with Any, Dark, High Contrast and Dark High Contrast
// variants. Views name a role, never a hue: the `raw_colour` lint rule enforces it.

// MARK: - Contrast

/// The WCAG 2 contrast ratio between two colours as they resolve in an appearance.
nonisolated enum WCAG {
    private struct RGBA {
        var red = 0.0, green = 0.0, blue = 0.0, alpha = 1.0

        var luminance: Double {
            func linear(_ value: Double) -> Double {
                value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        }

        init(red: Double, green: Double, blue: Double) {
            self.red = red
            self.green = green
            self.blue = blue
        }

        init(_ color: NSColor, in appearance: NSAppearance) {
            appearance.performAsCurrentDrawingAppearance {
                guard let srgb = color.usingColorSpace(.sRGB) else { return }
                red = srgb.redComponent
                green = srgb.greenComponent
                blue = srgb.blueComponent
                alpha = srgb.alphaComponent
            }
        }

        func over(_ back: Self) -> Self {
            Self(
                red: red * alpha + back.red * (1 - alpha),
                green: green * alpha + back.green * (1 - alpha),
                blue: blue * alpha + back.blue * (1 - alpha)
            )
        }
    }

    /// Composites `foreground` over `background` (by its alpha), then returns
    /// (L1 + 0.05) / (L2 + 0.05), from 1 to 21.
    static func ratio(_ foreground: NSColor, _ background: NSColor, in appearance: NSAppearance) -> Double {
        let back = RGBA(background, in: appearance)
        let front = RGBA(foreground, in: appearance).over(back)
        let lighter = max(front.luminance, back.luminance)
        let darker = min(front.luminance, back.luminance)
        return (lighter + 0.05) / (darker + 0.05)
    }
}

// MARK: - Status

/// A status: one hue and one glyph each, so it reads without colour too. Text beside
/// a status glyph stays a label level; it never takes the hue.
nonisolated enum StatusRole: CaseIterable, Sendable {
    case ready
    case warning
    /// RAM "tight", rating stars. Orange is Warning's alone.
    case caution
    case error

    private static let readyColor = NSColor(named: "Ready") ?? .systemGreen
    private static let warningColor = NSColor(named: "Warning") ?? .systemOrange
    private static let cautionColor = NSColor(named: "Caution") ?? .systemYellow

    var nsColor: NSColor {
        switch self {
        case .ready: Self.readyColor
        case .warning: Self.warningColor
        case .caution: Self.cautionColor
        case .error: .systemRed
        }
    }

    var color: Color {
        Color(nsColor: nsColor)
    }

    var systemImage: String {
        switch self {
        case .ready: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .caution: "exclamationmark.circle.fill"
        case .error: "exclamationmark.octagon.fill"
        }
    }
}

// MARK: - Roles

enum ColorRole {
    /// The user's accent; the `AccentColor` set applies only under Multicolor. Never
    /// name the asset directly: that pins purple over the user's choice.
    static let accent = Color.accentColor
    /// A selected item: gallery selection, the selected swatch, Compare's Select pane.
    static let selected = Color(nsColor: .selectedContentBackgroundColor)
    /// The surround the full-size viewer and Compare draw around images. It follows
    /// the appearance: the window background in Light mode, black in Dark mode, the
    /// neutral surround media apps use there (HIG-W8-04).
    static let overlaySurround = Color(nsColor: NSColor(name: "overlaySurround") { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .black : .windowBackgroundColor
    })
    /// Dimming layers over images.
    static let scrim = Color.black
    static let supportHeart = Color.pink
    static let rating = StatusRole.caution.color
    static let pick = StatusRole.ready.color
    static let reject = StatusRole.error.color

    // The box canvas's edit tints, one fixed colour each. The rest of the canvas's
    // colours over images are B16's.
    nonisolated static let editNew = Color(hue: 0.33, saturation: 0.75, brightness: 0.80)
    nonisolated static let editRemove = Color(hue: 0.0, saturation: 0.75, brightness: 0.90)
    nonisolated static let editMove = Color(hue: 0.11, saturation: 0.85, brightness: 0.95)
    nonisolated static let editKeep = Color(hue: 0.62, saturation: 0.65, brightness: 0.90)
}

// MARK: - Over images

/// Dimming layers over images: their base opacity, raised under Reduce Transparency
/// so whatever sits on them reads over a white image.
nonisolated enum Scrim {
    static func opacity(base: Double, reduceTransparency: Bool) -> Double {
        reduceTransparency ? max(base, 0.75) : base
    }
}

// MARK: - Shape

enum Radius {
    /// Every container: section cards, wells, sheets' inner boxes.
    static let container: CGFloat = 8
    /// The floor for a shape nested concentrically in a container; matches the icon
    /// button's hover fill so the two agree.
    static let nestedMinimum: CGFloat = IconButtonMetrics.cornerRadius
}

// MARK: - Chrome

/// Card, section and well edges and fills: system levels, a step stronger under
/// Increase Contrast. Edges here are never the only cue for a state, so they follow
/// the system rather than a 3:1 target (B14a, amended 2026-12-18).
nonisolated enum Chrome {
    static func stroke(_ contrast: ColorSchemeContrast) -> NSColor {
        contrast == .increased ? .secondaryLabelColor : .separatorColor
    }

    static func fill(_ contrast: ColorSchemeContrast) -> NSColor {
        contrast == .increased ? .tertiarySystemFill : .quaternarySystemFill
    }
}

extension ColorRole {
    /// Behind an image in the preview, gallery detail and Compare, in every state.
    static let imageWell = Color(nsColor: .quaternarySystemFill)
    /// A control's hover fill.
    static let hoverFill = Color(nsColor: .tertiarySystemFill)
}

private struct ChromeBackground<S: InsettableShape>: ViewModifier {
    let shape: S
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content.background(Color(nsColor: Chrome.fill(contrast)), in: shape)
    }
}

private struct ChromeBorder<S: InsettableShape>: ViewModifier {
    let shape: S
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content.overlay(shape.strokeBorder(Color(nsColor: Chrome.stroke(contrast)), lineWidth: 1))
    }
}

extension View {
    /// Makes this view the container its concentric children measure from. Without
    /// it a `ConcentricRectangle` inside draws square corners.
    func panelContainer() -> some View {
        containerShape(RoundedRectangle(cornerRadius: Radius.container))
    }

    /// The chrome fill in `shape` (a container by default).
    func chromeBackground(
        in shape: some InsettableShape = RoundedRectangle(cornerRadius: Radius.container)
    ) -> some View {
        modifier(ChromeBackground(shape: shape))
    }

    /// The chrome hairline on `shape` (a container by default).
    func chromeBorder(
        in shape: some InsettableShape = RoundedRectangle(cornerRadius: Radius.container)
    ) -> some View {
        modifier(ChromeBorder(shape: shape))
    }
}
