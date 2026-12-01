@testable import MLXBits_Image_Studio
import Testing

struct Flux3LayoutElementCanvasTests {
    private func element(text: String? = nil, action: Flux3EditAction? = nil) -> Flux3LayoutElement {
        Flux3LayoutElement(tag: "sign", desc: "a sign", text: text, action: action, bbox: [0, 0, 500, 500])
    }

    @Test func tintFollowsTheAction() {
        #expect(element(action: .new).canvasTint == .new)
        #expect(element(action: .remove).canvasTint == .remove)
        #expect(element(action: .move).canvasTint == .move)
        #expect(element(action: .keep).canvasTint == .keep)
        // The action wins over text.
        #expect(element(text: "OPEN", action: .keep).canvasTint == .keep)
    }

    @Test func tintWithoutActionFollowsText() {
        #expect(element().canvasTint == .object)
        #expect(element(text: "").canvasTint == .object)
        #expect(element(text: "  \n").canvasTint == .object)
        #expect(element(text: "OPEN").canvasTint == .text)
    }

    @Test func labelIsTheTagThenQuotedText() {
        // The tag as the caption cites it.
        #expect(element().canvasLabel == "<sign>")
        #expect(element(text: " \n").canvasLabel == "<sign>")
        #expect(element(text: "").canvasLabel == "<sign>")
        #expect(element(text: "OPEN").canvasLabel == "<sign> \"OPEN\"")
        #expect(element(text: " OPEN\n").canvasLabel == "<sign> \"OPEN\"")
        #expect(element(text: "OPEN", action: .move).canvasLabel == "<sign> \"OPEN\"")
    }

    @Test func onlyRemoveIsStruckThrough() {
        #expect(element(action: .remove).isStruckThrough)
        #expect(!element(action: .new).isStruckThrough)
        #expect(!element(action: .move).isStruckThrough)
        #expect(!element(action: .keep).isStruckThrough)
        #expect(!element().isStruckThrough)
    }
}
