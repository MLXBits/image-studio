import Foundation
@testable import MLXBits_Image_Studio
import Testing

struct Flux3LayoutTests {
    private func element(
        _ tag: String = "cat_1", desc: String = "a cat", text: String? = nil,
        action: Flux3EditAction? = nil, bbox: [Int] = [1, 2, 3, 4], source: [Int]? = nil
    ) -> Flux3LayoutElement {
        Flux3LayoutElement(tag: tag, desc: desc, text: text, action: action, bbox: bbox, sourceBBox: source)
    }

    @Test func emptyLayoutReturnsCaptionUnchanged() {
        #expect(Flux3Layout.prompt(caption: "a cat  ", elements: [], isEdit: false) == "a cat  ")
    }

    @Test func generateRow() {
        let el = Flux3LayoutElement(tag: "cat_1", desc: "a tabby cat", bbox: [100, 200, 900, 800])
        #expect(Flux3Layout.prompt(caption: "A cat <cat_1>.\n\n", elements: [el], isEdit: false)
            == #"A cat <cat_1>. [{"id": "cat_1", "bbox": [100, 200, 900, 800], "desc": "a tabby cat"}]"#)
    }

    @Test func editRowsPerAction() {
        let rows = [
            element("dog_1", desc: "a dog", action: .new),
            element("cat_1", desc: "the cat", action: .remove),
            element("knight_1", desc: "knight", action: .move, source: [5, 6, 7, 8]),
            element("lamp_1", desc: "lamp", action: .keep),
        ]
        let expected = #"""
        c [{"id": "dog_1", "from": null, "src_bbox": null, "tgt_bbox": [1, 2, 3, 4], "desc": "a dog"}, \#
        {"id": "cat_1", "from": "ref_image_0", "src_bbox": [1, 2, 3, 4], "tgt_bbox": null, "desc": "the cat"}, \#
        {"id": "knight_1", "from": "ref_image_0", "src_bbox": [5, 6, 7, 8], "tgt_bbox": [1, 2, 3, 4], "desc": "knight"}, \#
        {"id": "lamp_1", "from": "ref_image_0", "src_bbox": [1, 2, 3, 4], "tgt_bbox": [1, 2, 3, 4], "desc": "lamp"}]
        """#
        #expect(Flux3Layout.prompt(caption: "c", elements: rows, isEdit: true) == expected)
    }

    @Test func editElementWithoutActionIsNew() {
        let out = Flux3Layout.prompt(caption: "c", elements: [element(desc: "x")], isEdit: true)
        #expect(out == #"c [{"id": "cat_1", "from": null, "src_bbox": null, "tgt_bbox": [1, 2, 3, 4], "desc": "x"}]"#)
    }

    @Test func generateIgnoresAction() {
        let out = Flux3Layout.prompt(caption: "c", elements: [element(desc: "x", action: .remove)], isEdit: false)
        #expect(out == #"c [{"id": "cat_1", "bbox": [1, 2, 3, 4], "desc": "x"}]"#)
    }

    @Test func textIsQuotedIntoDesc() {
        let a = Flux3Layout.prompt(caption: "c", elements: [element(desc: "sign", text: " OPEN ")], isEdit: false)
        #expect(a.contains(#""desc": "sign \"OPEN\"""#))
        let b = Flux3Layout.prompt(caption: "c", elements: [element(desc: "", text: "Hi")], isEdit: false)
        #expect(b.contains(#""desc": "\"Hi\"""#))
    }

    @Test func escapingKeepsNonASCIIAndSlashes() {
        let out = Flux3Layout.prompt(
            caption: "c", elements: [element(desc: "café 🐈 a/b \"q\" back\\slash\n")], isEdit: false
        )
        #expect(out.contains(#""desc": "café 🐈 a/b \"q\" back\\slash\n""#))
    }

    @Test func invalidBoxesAreDropped() {
        let bad = [
            element("a_1", bbox: [0, 0, 1000]),
            element("b_1", bbox: [10, 10, 10, 50]),
            element("c_1", bbox: [-1, 0, 5, 5]),
            element("d_1", action: .move, source: [9, 9, 9, 9]),
            element("e_1", action: .move, source: nil),
        ]
        #expect(Flux3Layout.prompt(caption: "c  ", elements: bad, isEdit: true) == "c  ")
        let out = Flux3Layout.prompt(caption: "c", elements: bad + [element("ok_1")], isEdit: true)
        #expect(out.contains("ok_1"))
        for dropped in ["a_1", "b_1", "c_1", "d_1", "e_1"] {
            #expect(!out.contains(dropped))
        }
    }

    @Test func descJoinMirrorsComfyStrip() {
        let out = Flux3Layout.prompt(caption: "c", elements: [element(desc: " sign", text: "OPEN")], isEdit: false)
        #expect(out.contains(#""desc": "sign \"OPEN\"""#))
    }

    @Test func controlCharactersEscape() {
        let out = Flux3Layout.prompt(caption: "c", elements: [element(desc: "a\u{01}b\tc")], isEdit: false)
        #expect(out.contains(#""desc": "a\u0001b\tc""#))
    }

    @Test func tagNormalization() {
        #expect(Flux3Layout.normalizedTag("Red Cat", among: []) == "red_cat_1")
        #expect(Flux3Layout.normalizedTag("cat_2", among: []) == "cat_2")
        #expect(Flux3Layout.normalizedTag("  ", among: []) == "obj_1")
        #expect(Flux3Layout.normalizedTag("cat_1", among: ["cat_1"]) == "cat_2")
        #expect(Flux3Layout.normalizedTag("Big-Red  Cat!", among: []) == "big_red_cat_1")
        #expect(Flux3Layout.normalizedTag("cat_1", among: ["cat_1", "cat_2"]) == "cat_3")
        #expect(Flux3Layout.normalizedTag("cat_007", among: []) == "cat_007")
        #expect(Flux3Layout.normalizedTag("_1", among: []) == "obj_1")
        #expect(Flux3Layout.normalizedTag("1", among: []) == "obj_1")
        #expect(Flux3Layout.normalizedTag("007", among: []) == "obj_007")
        #expect(Flux3Layout.normalizedTag("12_3", among: []) == "obj_12_3")
        #expect(Flux3Layout.normalizedTag("1_2_3", among: []) == "obj_1_2_3")
        #expect(Flux3Layout.normalizedTag("_1_2_", among: []) == "obj_1_2")
        #expect(Flux3Layout.normalizedTag("1", among: ["obj_1"]) == "obj_2")
    }

    @Test func tagAtIntMaxRestartsAtOne() {
        let top = "cat_\(Int.max)"
        #expect(Flux3Layout.normalizedTag(top, among: []) == top)
        #expect(Flux3Layout.normalizedTag(top, among: [top]) == "cat_1")
        #expect(Flux3Layout.normalizedTag(top, among: [top, "cat_1", "cat_2"]) == "cat_3")
        // The search wraps from Int.max to 1 too, not only the first step.
        let belowTop = "cat_\(Int.max - 1)"
        #expect(Flux3Layout.normalizedTag(belowTop, among: [belowTop, top]) == "cat_1")
    }

    @Test func suffixTooLongForIntStaysInTheName() {
        let long = "cat_99999999999999999999"
        #expect(Flux3Layout.normalizedTag(long, among: []) == long + "_1")
        #expect(Flux3Layout.normalizedTag(long, among: [long + "_1"]) == long + "_2")
        #expect(Flux3Layout.normalizedTag("99999999999999999999", among: []) == "obj_99999999999999999999_1")
    }

    @Test func nextTagIsFirstFreeObj() {
        #expect(Flux3Layout.nextTag(in: [element("obj_1"), element("obj_3")]) == "obj_2")
        #expect(Flux3Layout.nextTag(in: []) == "obj_1")
    }

    @Test func citesTag() {
        #expect(Flux3Layout.citesTag("cat_1", in: "a <cat_1> here"))
        #expect(!Flux3Layout.citesTag("cat_1", in: "a <cat_10> here"))
        #expect(!Flux3Layout.citesTag("cat_1", in: "a cat_1 here"))
    }

    @Test func newElementInGenerate() {
        let draft = Flux3Layout.Draft(desc: "a cat", text: "  ")
        let made = Flux3Layout.newElement(from: draft, bbox: [1, 2, 3, 4], existing: [])
        #expect(made.tag == "obj_1")
        #expect(made.desc == "a cat")
        #expect(made.text == nil)
        #expect(made.action == nil)
        #expect(made.bbox == [1, 2, 3, 4])
        #expect(made.sourceBBox == nil)
    }

    @Test func newElementTags() {
        let existing = [element("obj_1"), element("cat_1")]
        func tag(_ raw: String) -> String {
            Flux3Layout.newElement(
                from: Flux3Layout.Draft(desc: "d", tag: raw, action: .new), bbox: [1, 2, 3, 4], existing: existing
            ).tag
        }
        #expect(tag("") == "obj_2")
        #expect(tag("  ") == "obj_2")
        #expect(tag("Cat") == "cat_2")
        #expect(tag("cat_1") == "cat_2")
        #expect(tag("Red Hat") == "red_hat_1")
    }

    @Test func newElementTrimsText() {
        let draft = Flux3Layout.Draft(desc: "sign", text: "  OPEN \n", action: .new)
        let made = Flux3Layout.newElement(from: draft, bbox: [1, 2, 3, 4], existing: [])
        #expect(made.text == "OPEN")
    }

    @Test func newElementActionsInEdit() {
        let box = [100, 100, 400, 400]
        for action in [Flux3EditAction.new, .remove, .keep] {
            let made = Flux3Layout.newElement(
                from: Flux3Layout.Draft(desc: "d", action: action), bbox: box, existing: []
            )
            #expect(made.action == action)
            #expect(made.bbox == box)
            #expect(made.sourceBBox == nil)
        }
        let moved = Flux3Layout.newElement(from: Flux3Layout.Draft(desc: "d", action: .move), bbox: box, existing: [])
        #expect(moved.action == .move)
        #expect(moved.sourceBBox == box)
        #expect(moved.bbox == Flux3Layout.movedCopyBox(of: box))
    }

    @Test func moveElementRestacks() {
        let a = element("a_1"), b = element("b_1"), c = element("c_1")
        var list = [a, b, c]
        list.moveElement(id: a.id, by: 1)
        #expect(list.map(\.tag) == ["b_1", "a_1", "c_1"])
        list.moveElement(id: c.id, by: -1)
        #expect(list.map(\.tag) == ["b_1", "c_1", "a_1"])
        list.moveElement(id: a.id, by: 1)
        #expect(list.map(\.tag) == ["b_1", "c_1", "a_1"])
        list.moveElement(id: b.id, by: -1)
        #expect(list.map(\.tag) == ["b_1", "c_1", "a_1"])
        list.moveElement(id: UUID(), by: 1)
        #expect(list.map(\.tag) == ["b_1", "c_1", "a_1"])
    }

    @Test func appendingCitation() {
        #expect(Flux3Layout.appendingCitation(of: "cat_1", to: "a cat") == "a cat <cat_1>")
        #expect(Flux3Layout.appendingCitation(of: "cat_1", to: "") == "<cat_1>")
        #expect(Flux3Layout.appendingCitation(of: "cat_1", to: "a cat ") == "a cat <cat_1>")
        #expect(Flux3Layout.appendingCitation(of: "cat_1", to: "a cat\n") == "a cat\n<cat_1>")
    }

    @Test func renamingCitation() {
        #expect(Flux3Layout.renamingCitation(in: "a <cat_1> by <cat_1>.", from: "cat_1", to: "dog_1")
            == "a <dog_1> by <dog_1>.")
        let others = "<cat_1_2> <cat_10> cat_1 <xcat_1>"
        #expect(Flux3Layout.renamingCitation(in: others, from: "cat_1", to: "dog_1") == others)
        #expect(Flux3Layout.renamingCitation(in: "", from: "cat_1", to: "dog_1") == "")
        #expect(Flux3Layout.renamingCitation(in: "<cat_1> <cat_1_2>", from: "cat_1", to: "cat_1_3")
            == "<cat_1_3> <cat_1_2>")
    }

    @Test func movedCopyBox() {
        #expect(Flux3Layout.movedCopyBox(of: [100, 100, 400, 400]) == [180, 180, 480, 480])
        #expect(Flux3Layout.movedCopyBox(of: [700, 700, 980, 980]) == [620, 620, 900, 900])
        #expect(Flux3Layout.movedCopyBox(of: [0, 0, 1000, 1000]) == [0, 0, 1000, 1000])
    }

    @Test func actionChanges() {
        let box = [100, 100, 400, 400]
        let keep = element(action: .keep, bbox: box)
        let moved = Flux3Layout.changingAction(of: keep, to: .move)
        #expect(moved.action == .move && moved.sourceBBox == box && moved.bbox == [180, 180, 480, 480])
        let m = element(action: .move, bbox: [1, 2, 3, 4], source: [5, 6, 7, 8])
        for target in [Flux3EditAction.keep, .remove] {
            let r = Flux3Layout.changingAction(of: m, to: target)
            #expect(r.action == target && r.bbox == [5, 6, 7, 8] && r.sourceBBox == nil)
        }
        let n = Flux3Layout.changingAction(of: m, to: .new)
        #expect(n.action == .new && n.bbox == [1, 2, 3, 4] && n.sourceBBox == nil)
        for target in [Flux3EditAction.keep, .remove] {
            let r = Flux3Layout.changingAction(of: element(action: .new, bbox: box), to: target)
            #expect(r.action == target && r.bbox == box && r.sourceBBox == nil)
        }
        #expect(Flux3Layout.changingAction(of: keep, to: .keep) == keep)
    }

    /// Only a Move's source is its real position. A stray source on another action (a hand-edited
    /// sidecar) must not move the box when it becomes a Keep or a Remove.
    @Test func strayKeepOrRemoveSourceIsDroppedNotRestored() {
        let box = [100, 100, 400, 400]
        for from in [Flux3EditAction.new, .keep, .remove] {
            for target in [Flux3EditAction.keep, .remove] where target != from {
                let stray = element(action: from, bbox: box, source: [5, 6, 7, 8])
                let r = Flux3Layout.changingAction(of: stray, to: target)
                #expect(r.action == target && r.bbox == box && r.sourceBBox == nil)
            }
        }
    }

    @Test func codableOmitsIDAndRoundTrips() throws {
        let el = element(text: "T", action: .move, source: [5, 6, 7, 8])
        let data = try JSONEncoder().encode(el)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["id"] == nil)
        let back = try JSONDecoder().decode(Flux3LayoutElement.self, from: data)
        #expect(back.tag == el.tag && back.desc == el.desc && back.text == el.text)
        #expect(back.action == el.action && back.bbox == el.bbox && back.sourceBBox == el.sourceBBox)
        #expect(back.id != el.id)
    }
}
