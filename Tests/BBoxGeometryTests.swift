@testable import MLXBits_Image_Studio
import SwiftUI
import Testing

struct BBoxGeometryTests {
    private let unitCanvas = CGSize(width: 1000, height: 1000)

    @Test func normRectMapsFullBoxToCanvas() {
        let rect = BBoxGeometry.normRect([0, 0, 1000, 1000], in: unitCanvas)
        #expect(rect == CGRect(x: 0, y: 0, width: 1000, height: 1000))
    }

    @Test func normRectInvalidBoxIsZero() {
        #expect(BBoxGeometry.normRect([0, 0, 1000], in: unitCanvas) == .zero)
    }

    @Test func toNormScalesByCanvas() {
        let pt = BBoxGeometry.toNorm(CGPoint(x: 500, y: 250), in: unitCanvas)
        #expect(pt == CGPoint(x: 500, y: 250))
    }

    @Test func normalizeBoxOrdersAndClamps() {
        // Endpoints given out of order (bottom-right first) must come back min/max ordered.
        let box = BBoxGeometry.normalizeBox(
            from: CGPoint(x: 400, y: 300), to: CGPoint(x: 100, y: 100), in: unitCanvas
        )
        #expect(box == [100, 100, 300, 400])
    }

    @Test func containsRespectsBounds() {
        let bbox = [100, 100, 300, 400]
        #expect(BBoxGeometry.contains(CGPoint(x: 150, y: 150), bbox: bbox))
        #expect(!BBoxGeometry.contains(CGPoint(x: 50, y: 50), bbox: bbox))
    }

    @Test func movedKeepsSize() {
        #expect(BBoxGeometry.moved([100, 100, 200, 200], delta: CGSize(width: 50, height: 50))
            == [150, 150, 250, 250])
    }

    @Test func movedClampsAtBounds() {
        // Already near the edge; moving further must not exceed 1000 or change size.
        #expect(BBoxGeometry.moved([900, 900, 1000, 1000], delta: CGSize(width: 100, height: 100))
            == [900, 900, 1000, 1000])
    }

    @Test func resizedBottomRightGrows() {
        #expect(BBoxGeometry.resized(
            [100, 100, 200, 200], handle: .bottomRight, delta: CGSize(width: 50, height: 50), minBox: 10
        ) == [100, 100, 250, 250])
    }

    @Test func resizedEnforcesMinimumBox() {
        // Dragging the bottom-right far past the top-left collapses to the minimum size.
        let box = BBoxGeometry.resized(
            [100, 100, 200, 200], handle: .bottomRight, delta: CGSize(width: -300, height: -300), minBox: 10
        )
        #expect(box == [100, 100, 110, 110])
    }

    @Test func resizedMinimumBoxStaysInFrameAtTopLeftEdge() {
        // A box already smaller than minBox, dragged by its top-left handle into the
        // corner: growing to minBox upward would put y1/x1 below 0.
        let box = BBoxGeometry.resized(
            [0, 0, 5, 5], handle: .topLeft, delta: CGSize(width: -20, height: -20), minBox: 10
        )
        #expect(box == [0, 0, 10, 10])
    }

    @Test func resizedMinimumBoxStaysInFrameAtBottomRightEdge() {
        let box = BBoxGeometry.resized(
            [995, 995, 1000, 1000], handle: .bottomRight, delta: CGSize(width: 20, height: 20), minBox: 10
        )
        #expect(box == [990, 990, 1000, 1000])
    }

    @Test func fitCanvasHonorsAspectRatio() {
        // Wide target constrained by width.
        #expect(BBoxGeometry.fitCanvas(width: 2000, height: 1000, in: CGSize(width: 500, height: 500))
            == CGSize(width: 500, height: 250))
        // Square target constrained by height.
        #expect(BBoxGeometry.fitCanvas(width: 1000, height: 1000, in: CGSize(width: 500, height: 400))
            == CGSize(width: 400, height: 400))
    }

    // MARK: - Hit testing

    @Test func hitTestPrefersTopmost() {
        let back = IdeogramCaptionElement(type: .obj, bbox: [100, 100, 600, 600], desc: "back")
        let front = IdeogramCaptionElement(type: .obj, bbox: [300, 300, 800, 800], desc: "front")
        // The overlap belongs to the later element: the array order is the drawing order.
        let hit = BBoxGeometry.hitTest(CGPoint(x: 400, y: 400), elements: [back, front], preferring: nil)
        #expect(hit == BBoxHit(id: front.id, part: .target))
    }

    @Test func hitTestMissReturnsNil() {
        let element = IdeogramCaptionElement(type: .obj, bbox: [100, 100, 300, 300], desc: "box")
        #expect(BBoxGeometry.hitTest(CGPoint(x: 900, y: 900), elements: [element], preferring: nil) == nil)
    }

    /// A moves (target TA, source SA); B, drawn later, covers TA's corner and most of SA.
    private func moveFixture() -> (a: Flux3LayoutElement, b: Flux3LayoutElement) {
        let a = Flux3LayoutElement(
            tag: "cup", desc: "a cup", action: .move,
            bbox: [100, 100, 300, 300], sourceBBox: [500, 500, 900, 900]
        )
        let b = Flux3LayoutElement(tag: "table", desc: "a table", action: .keep, bbox: [200, 200, 800, 800])
        return (a, b)
    }

    @Test func hitTestPreferringSelectionChecksItsTargetThenSource() {
        let (a, b) = moveFixture()
        let inTargetAndB = CGPoint(x: 250, y: 250)
        let inSourceAndB = CGPoint(x: 600, y: 600)
        #expect(BBoxGeometry.hitTest(inTargetAndB, elements: [a, b], preferring: a.id)
            == BBoxHit(id: a.id, part: .target))
        #expect(BBoxGeometry.hitTest(inSourceAndB, elements: [a, b], preferring: a.id)
            == BBoxHit(id: a.id, part: .source))
    }

    @Test func hitTestWithoutPreferenceUsesReverseDrawingOrder() {
        let (a, b) = moveFixture()
        // B is drawn later, so it wins the overlap with A's source.
        #expect(BBoxGeometry.hitTest(CGPoint(x: 600, y: 600), elements: [a, b], preferring: nil)
            == BBoxHit(id: b.id, part: .target))
        // Only A's source holds this point.
        #expect(BBoxGeometry.hitTest(CGPoint(x: 850, y: 850), elements: [a, b], preferring: nil)
            == BBoxHit(id: a.id, part: .source))
    }

    @Test func hitTestTapPrefersAnyTargetOverALaterSource() {
        // Sources are drawn under every target, so an earlier element's target wins
        // over a later element's source.
        let earlier = Flux3LayoutElement(tag: "lamp", desc: "a lamp", action: .keep, bbox: [100, 100, 400, 400])
        let later = Flux3LayoutElement(
            tag: "cup", desc: "a cup", action: .move,
            bbox: [600, 600, 900, 900], sourceBBox: [300, 300, 500, 500]
        )
        #expect(BBoxGeometry.hitTest(CGPoint(x: 350, y: 350), elements: [earlier, later], preferring: nil)
            == BBoxHit(id: earlier.id, part: .target))
        // A drag start with the later element selected still grabs its source.
        #expect(BBoxGeometry.hitTest(CGPoint(x: 350, y: 350), elements: [earlier, later], preferring: later.id)
            == BBoxHit(id: later.id, part: .source))
    }

    @Test func hitTestFallsBackWhenThePreferredElementMisses() {
        let (a, b) = moveFixture()
        // B is preferred but the point is only in A's source.
        #expect(BBoxGeometry.hitTest(CGPoint(x: 850, y: 850), elements: [a, b], preferring: b.id)
            == BBoxHit(id: a.id, part: .source))
    }

    @Test func hitTestIdeogramElementsHaveOnlyTargets() {
        let back = IdeogramCaptionElement(type: .obj, bbox: [100, 100, 600, 600], desc: "back")
        let front = IdeogramCaptionElement(type: .obj, bbox: [300, 300, 800, 800], desc: "front")
        // A tap takes the topmost box; a drag start prefers the selected one.
        #expect(BBoxGeometry.hitTest(CGPoint(x: 400, y: 400), elements: [back, front], preferring: nil)
            == BBoxHit(id: front.id, part: .target))
        #expect(BBoxGeometry.hitTest(CGPoint(x: 400, y: 400), elements: [back, front], preferring: back.id)
            == BBoxHit(id: back.id, part: .target))
        #expect(BBoxGeometry.hitTest(CGPoint(x: 200, y: 200), elements: [back, front], preferring: front.id)
            == BBoxHit(id: back.id, part: .target))
    }

    @Test func hitTestPreferringSelectedSourceChecksItFirst() {
        let full = [0, 0, 1000, 1000]
        let a = Flux3LayoutElement(tag: "bg", desc: "a wall", action: .move, bbox: full, sourceBBox: full)
        let pt = CGPoint(x: 500, y: 500)
        // A drag start grabs the selected part where both boxes hold the point.
        #expect(BBoxGeometry.hitTest(pt, elements: [a], preferring: a.id, part: .source)
            == BBoxHit(id: a.id, part: .source))
        #expect(BBoxGeometry.hitTest(pt, elements: [a], preferring: a.id, part: .target)
            == BBoxHit(id: a.id, part: .target))
        // Outside the selected part, the other box of the element still takes the drag.
        let (moving, other) = moveFixture()
        let inTargetOnly = CGPoint(x: 250, y: 250)
        #expect(BBoxGeometry.hitTest(inTargetOnly, elements: [moving, other], preferring: moving.id, part: .source)
            == BBoxHit(id: moving.id, part: .target))
    }

    @Test func tapOnCoincidentBoxesOfTheSelectionTogglesThePart() {
        let full = [0, 0, 1000, 1000]
        let a = Flux3LayoutElement(tag: "bg", desc: "a wall", action: .move, bbox: full, sourceBBox: full)
        let pt = CGPoint(x: 500, y: 500)
        // Unselected: the topmost box, the target.
        #expect(BBoxGeometry.tapHit(pt, elements: [a], selected: nil) == BBoxHit(id: a.id, part: .target))
        #expect(BBoxGeometry.tapHit(pt, elements: [a], selected: BBoxHit(id: a.id, part: .target))
            == BBoxHit(id: a.id, part: .source))
        #expect(BBoxGeometry.tapHit(pt, elements: [a], selected: BBoxHit(id: a.id, part: .source))
            == BBoxHit(id: a.id, part: .target))
    }

    @Test func tapInsideOnlyTheSelectedTargetKeepsTheTarget() {
        let (a, b) = moveFixture()
        // Only A's target holds this point (B starts at 200).
        let pt = CGPoint(x: 150, y: 150)
        #expect(BBoxGeometry.tapHit(pt, elements: [a, b], selected: BBoxHit(id: a.id, part: .target))
            == BBoxHit(id: a.id, part: .target))
        #expect(BBoxGeometry.tapHit(pt, elements: [a, b], selected: BBoxHit(id: a.id, part: .source))
            == BBoxHit(id: a.id, part: .target))
    }

    @Test func tapOnOverlapOfOtherElementsIsUnchanged() {
        let (a, b) = moveFixture()
        // B is drawn over A's source: a tap takes B whatever is selected.
        let pt = CGPoint(x: 600, y: 600)
        for selected in [nil, BBoxHit(id: a.id, part: .target), BBoxHit(id: a.id, part: .source)] {
            #expect(BBoxGeometry.tapHit(pt, elements: [a, b], selected: selected) == BBoxHit(id: b.id, part: .target))
        }
        // A coincident Move under another element's target: topmost still wins.
        let full = [0, 0, 1000, 1000]
        let wall = Flux3LayoutElement(tag: "bg", desc: "a wall", action: .move, bbox: full, sourceBBox: full)
        #expect(BBoxGeometry.tapHit(pt, elements: [wall, b], selected: BBoxHit(id: wall.id, part: .target))
            == BBoxHit(id: b.id, part: .target))
        // Ideogram elements have no source, so a tap on the selection keeps its target.
        let back = IdeogramCaptionElement(type: .obj, bbox: [100, 100, 600, 600], desc: "back")
        let backTarget = BBoxHit(id: back.id, part: .target)
        #expect(BBoxGeometry.tapHit(CGPoint(x: 400, y: 400), elements: [back], selected: backTarget) == backTarget)
    }

    @Test func activePartIsTheSourceOnlyWhileTheElementHasOne() {
        #expect(BBoxPart.active(selected: .source, hasSource: true) == .source)
        #expect(BBoxPart.active(selected: .source, hasSource: false) == .target)
        #expect(BBoxPart.active(selected: .target, hasSource: true) == .target)
        #expect(BBoxPart.active(selected: .target, hasSource: false) == .target)
    }

    // MARK: - Guides

    @Test func gridLinesAtThirdsAndCenter() {
        let g = BBoxGeometry.gridLines(in: CGSize(width: 900, height: 600))
        #expect(g.verticalThirds == [300, 600])
        #expect(g.horizontalThirds == [200, 400])
        #expect(g.centerX == 450)
        #expect(g.centerY == 300)
    }

    // MARK: - Frame zones

    @Test func frameZoneNamesCorners() {
        #expect(BBoxGeometry.frameZone(forNorm: CGPoint(x: 100, y: 900)) == "bottom left of frame")
        #expect(BBoxGeometry.frameZone(forNorm: CGPoint(x: 500, y: 100)) == "top center of frame")
        #expect(BBoxGeometry.frameZone(forNorm: CGPoint(x: 900, y: 500)) == "center right of frame")
        #expect(BBoxGeometry.frameZone(forNorm: CGPoint(x: 500, y: 500)) == "center of frame")
    }
}

// MARK: - Photo dimensions (angle / shot size / lens / depth of field)

struct PhotoDimensionTests {
    @Test func horizonMapsToPOV() {
        #expect(CameraPOV.forHorizon(150) == .high)
        #expect(CameraPOV.forHorizon(500) == .eye)
        #expect(CameraPOV.forHorizon(850) == .low)
    }

    @Test func writeReplacesSameDimensionKeepingOthers() {
        // The existing angle token is replaced; free text and the DoF token survive.
        let photo = "low-angle shot looking up, 35mm, shallow depth of field"
        #expect(CameraPOV.high.write(to: photo)
            == "35mm, shallow depth of field, high-angle shot looking down")
    }

    @Test func writeToEmptyGivesClauseOnly() {
        #expect(CameraPOV.low.write(to: nil) == "low-angle shot looking up")
        #expect(ShotSize.medium.write(to: "") == "medium shot")
    }

    @Test func dimensionsAreIndependent() {
        var photo: String?
        photo = ShotSize.closeUp.write(to: photo)
        photo = Lens.telephoto.write(to: photo)
        photo = DepthOfField.shallow.write(to: photo)
        #expect(photo == "close-up shot, telephoto lens, shallow depth of field (f/2.8)")
        // Replacing the lens leaves the other two intact.
        photo = Lens.macro.write(to: photo)
        #expect(photo == "close-up shot, shallow depth of field (f/2.8), macro lens")
    }

    @Test func currentDetectsPresentToken() {
        let photo = "wide shot, 50mm lens, high-angle shot looking down"
        #expect(ShotSize.current(in: photo) == .wide)
        #expect(Lens.current(in: photo) == .normal)
        #expect(CameraPOV.current(in: photo) == .high)
        #expect(DepthOfField.current(in: photo) == nil)
    }

    @Test func clearRemovesOnlyThatDimension() {
        #expect(Lens.clear(in: "wide shot, 50mm lens") == "wide shot")
    }

    @Test func freeTextPreserved() {
        #expect(ShotSize.medium.write(to: "golden hour, bokeh") == "golden hour, bokeh, medium shot")
    }
}

// MARK: - Orientation clause

struct OrientationClauseTests {
    @Test func applyAppendsToDescription() {
        let result = OrientationClause.apply(
            partA: "head", zoneA: "bottom left of frame",
            partB: "feet", zoneB: "top center of frame",
            to: "a reclining figure"
        )
        #expect(result == "a reclining figure, head at bottom left of frame, feet at top center of frame")
    }

    @Test func applyReplacesPriorClauseNoDuplicate() {
        let first = OrientationClause.apply(
            partA: "head", zoneA: "top left of frame",
            partB: "feet", zoneB: "bottom right of frame",
            to: "a figure"
        )
        let second = OrientationClause.apply(
            partA: "head", zoneA: "bottom left of frame",
            partB: "feet", zoneB: "top center of frame",
            to: first
        )
        #expect(second == "a figure, head at bottom left of frame, feet at top center of frame")
    }

    @Test func applyToEmptyDescGivesClauseOnly() {
        let result = OrientationClause.apply(
            partA: "head", zoneA: "center of frame",
            partB: "feet", zoneB: "bottom center of frame",
            to: ""
        )
        #expect(result == "head at center of frame, feet at bottom center of frame")
    }

    @Test func applyReplacesMultiWordLabels() {
        let first = OrientationClause.apply(
            partA: "left hand", zoneA: "top left of frame",
            partB: "tail fin", zoneB: "bottom right of frame",
            to: "a koi fish"
        )
        let second = OrientationClause.apply(
            partA: "left hand", zoneA: "center of frame",
            partB: "tail fin", zoneB: "top center of frame",
            to: first
        )
        #expect(second == "a koi fish, left hand at center of frame, tail fin at top center of frame")
    }

    @Test func applyReplacesLabelsWithDigitsPunctuationAndCommas() {
        let first = OrientationClause.apply(
            partA: "finger  1", zoneA: "top left of frame",
            partB: "left hand, palm.", zoneB: "bottom right of frame",
            to: "a hand"
        )
        #expect(first == "a hand, finger 1 at top left of frame, left hand palm. at bottom right of frame")
        let second = OrientationClause.apply(
            partA: "finger  1", zoneA: "center of frame",
            partB: "left hand, palm.", zoneB: "top center of frame",
            to: first
        )
        #expect(second == "a hand, finger 1 at center of frame, left hand palm. at top center of frame")
    }

    @Test func stripKeepsFreeTextBeforeTheClause() {
        // The label match is bounded by the comma: the words before it are not a label.
        let desc = "a woman lying on a red sofa, head at bottom left of frame, feet at top right of frame"
        #expect(OrientationClause.strip(from: desc) == "a woman lying on a red sofa")
    }

    @Test func stripLeavesInlineMentionsAlone() {
        // "at top" inside a longer segment is description, not a managed clause.
        let desc = "a lamp hanging at top of the stairs, warm light"
        #expect(OrientationClause.strip(from: desc) == desc)
    }
}

// MARK: - Grid

struct BBoxGridTests {
    @Test func isValid() {
        #expect(BBoxGrid.isValid([0, 0, 1000, 1000]))
        #expect(!BBoxGrid.isValid([]))
        #expect(!BBoxGrid.isValid([0, 0, 10]))
        #expect(!BBoxGrid.isValid([0, 0, 10, 10, 10]))
        #expect(!BBoxGrid.isValid([5, 5, 5, 50]))
        #expect(!BBoxGrid.isValid([5, 5, 50, 5]))
        #expect(!BBoxGrid.isValid([50, 5, 10, 60]))
        #expect(!BBoxGrid.isValid([5, 50, 60, 10]))
        #expect(!BBoxGrid.isValid([-1, 0, 5, 5]))
        #expect(!BBoxGrid.isValid([0, -1, 5, 5]))
        #expect(!BBoxGrid.isValid([0, 0, 1001, 5]))
        #expect(!BBoxGrid.isValid([0, 0, 5, 1001]))
    }
}

// MARK: - Composition templates

struct BBoxTemplateTests {
    @Test func libraryBoxesAreValid() {
        for template in BBoxTemplate.library {
            #expect(!template.boxes.isEmpty)
            for box in template.boxes {
                #expect(BBoxGrid.isValid(box.bbox))
                #expect(!box.desc.isEmpty)
            }
        }
    }

    @Test func ideogramElementFromTemplateBoxIsObject() {
        let box = BBoxTemplate.Box(bbox: [120, 300, 940, 700], desc: "subject")
        let element = IdeogramCaptionElement.fromTemplate(box)
        #expect(element.type == .obj)
        #expect(element.bbox == box.bbox)
        #expect(element.desc == box.desc)
        #expect(element.text == nil)
    }

    @Test func applyingTheSameTemplateTwiceGivesDistinctIDs() {
        let boxes = BBoxTemplate.library[2].boxes
        let elements = (boxes + boxes).map { IdeogramCaptionElement.fromTemplate($0) }
        #expect(Set(elements.map(\.id)).count == elements.count)
    }
}
