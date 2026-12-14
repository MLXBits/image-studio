import AppKit
@testable import MLXBits_Image_Studio
import Testing

struct SelectionChipTests {
    @Test func activeSelectionUsesSelectedContentColours() {
        #expect(SelectionChipColors.fill(isOn: true, isKey: true) == .selectedContentBackgroundColor)
        #expect(SelectionChipColors.label(isOn: true, isKey: true) == .alternateSelectedControlTextColor)
    }

    @Test func inactiveSelectionIsUnemphasized() {
        #expect(SelectionChipColors.fill(isOn: true, isKey: false) == .unemphasizedSelectedContentBackgroundColor)
        #expect(SelectionChipColors.label(isOn: true, isKey: false) == .labelColor)
    }

    @Test func offChipIsAQuietFill() {
        #expect(SelectionChipColors.fill(isOn: false, isKey: true) == .quaternarySystemFill)
        #expect(SelectionChipColors.label(isOn: false, isKey: true) == .labelColor)
    }

    @Test func disabledChipLabelIsSecondary() {
        #expect(SelectionChipColors.label(isOn: false, isKey: true, isEnabled: false) == .secondaryLabelColor)
        #expect(SelectionChipColors.label(isOn: true, isKey: false, isEnabled: false) == .secondaryLabelColor)
        #expect(SelectionChipColors.label(isOn: true, isKey: true, isEnabled: false) == .alternateSelectedControlTextColor)
    }
}
