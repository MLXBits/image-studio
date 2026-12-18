import AppKit
@testable import MLXBits_Image_Studio
import SwiftUI
import Testing

struct ColorRolesTests {
    @Test func ratioOfBlackOnWhiteIs21() throws {
        let aqua = try #require(NSAppearance(named: .aqua))
        #expect(abs(WCAG.ratio(.black, .white, in: aqua) - 21) < 0.01)
        // The sweep's measured figure for secondary text on the window (2026-12-18).
        #expect(abs(WCAG.ratio(.secondaryLabelColor, .windowBackgroundColor, in: aqua) - 3.95) < 0.05)
    }

    @Test(arguments: StatusRole.allCases, [NSAppearance.Name.aqua, .darkAqua])
    func roleGlyphsPassOnTheWindow(role: StatusRole, appearance: NSAppearance.Name) throws {
        let appearance = try #require(NSAppearance(named: appearance))
        #expect(WCAG.ratio(role.nsColor, .windowBackgroundColor, in: appearance) >= 3)
    }

    @Test func everyStatusHasItsOwnGlyph() {
        #expect(Set(StatusRole.allCases.map(\.systemImage)).count == StatusRole.allCases.count)
    }

    @Test func colorSetsLoad() {
        for name in ["Ready", "Warning", "Caution", "AccentColor"] {
            #expect(NSColor(named: name) != nil, "missing Color Set \(name)")
        }
    }

    @Test func accentIsTheSystemAccent() {
        #expect(ColorRole.accent == Color.accentColor)
    }

    @Test func ramFitUsesStatusRoles() {
        #expect(RAMFit.comfortable.color == StatusRole.ready.color)
        #expect(RAMFit.tight.color == StatusRole.caution.color)
        #expect(RAMFit.strained.color == StatusRole.warning.color)
        #expect(RAMFit.tooBig.color == StatusRole.error.color)
    }

    @Test func estimatePillGlyphTakesTheRole() {
        #expect(EstimatePill.glyphColor(for: RAMFit.tight) == StatusRole.caution.color)
        #expect(EstimatePill.glyphColor(for: RAMFit.tooBig) == StatusRole.error.color)
    }

    @Test func increasedContrastStrengthensChrome() throws {
        #expect(Chrome.stroke(.standard) == .separatorColor)
        #expect(Chrome.stroke(.increased) == .secondaryLabelColor)
        #expect(Chrome.fill(.standard) == .quaternarySystemFill)
        #expect(Chrome.fill(.increased) == .tertiarySystemFill)
        let aqua = try #require(NSAppearance(named: .aqua))
        #expect(
            WCAG.ratio(Chrome.stroke(.increased), .windowBackgroundColor, in: aqua)
                > WCAG.ratio(Chrome.stroke(.standard), .windowBackgroundColor, in: aqua)
        )
    }

    @Test func reduceTransparencyMakesScrimsOpaque() {
        #expect(Scrim.opacity(base: 0.35, reduceTransparency: false) == 0.35)
        #expect(Scrim.opacity(base: 0.35, reduceTransparency: true) == 0.75)
        #expect(Scrim.opacity(base: 0.9, reduceTransparency: true) == 0.9)
    }
}
