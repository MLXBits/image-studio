import SwiftUI

// MARK: - Gestures & element mutation

extension BBoxEditorView {
    func canvasGesture(canvasSize: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .local)
            .onChanged { value in
                if !isDragging {
                    isDragging = true
                    focusRequest += 1
                    dragStart = BBoxGeometry.clamp(value.startLocation, in: canvasSize)
                    if mode == .draw {
                        dragCurrent = BBoxGeometry.clamp(value.location, in: canvasSize)
                    } else {
                        // The selected element's boxes win the drag, so a selected
                        // box under another one can still be moved.
                        let normStart = BBoxGeometry.toNorm(dragStart, in: canvasSize)
                        let hit = hitTest(normStart, preferring: selectedID, part: activePart)
                        select(hit: hit)
                        if let hit, let el = element(withID: hit.id), let box = box(of: el, part: hit.part) {
                            dragOriginalBBox = box
                        }
                    }
                }

                dragCurrent = BBoxGeometry.clamp(value.location, in: canvasSize)

                if mode == .select, let selID = selectedID, activeHandle == nil {
                    let delta = CGSize(
                        width: value.translation.width / canvasSize.width * 1000,
                        height: value.translation.height / canvasSize.height * 1000
                    )
                    updateElementPosition(id: selID, part: activePart, original: dragOriginalBBox, delta: delta)
                }
            }
            .onEnded { _ in
                isDragging = false
                // A select-mode drag that ends where it started keeps what its start selected:
                // that hit already preferred the selection's active part at this same point.
                // Re-selecting here (plain or as a tap) would drop a coincident Move's source.
                // A real click is handled by the canvas's SpatialTapGesture.
                if mode == .draw {
                    let normBox = BBoxGeometry.normalizeBox(from: dragStart, to: dragCurrent, in: canvasSize)
                    if normBox[2] - normBox[0] >= minBoxNorm && normBox[3] - normBox[1] >= minBoxNorm {
                        openCreateForm(for: normBox)
                    }
                }
            }
    }

    /// Resizes one box of an element: `box` is that box as the handle drag starts.
    func handleDragGesture(
        handle: BBoxResizeHandle, id: UUID, part: BBoxPart, box: [Int], canvasSize: CGSize
    ) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                if activeHandle == nil {
                    activeHandle = handle
                    dragOriginalBBox = box
                }
                let delta = CGSize(
                    width: value.translation.width / canvasSize.width * 1000,
                    height: value.translation.height / canvasSize.height * 1000
                )
                updateHandle(handle: handle, id: id, part: part, original: dragOriginalBBox, delta: delta)
            }
            .onEnded { _ in activeHandle = nil }
    }

    /// Opens the create popover for a box, with fresh form state.
    func openCreateForm(for bbox: [Int]) {
        pendingBBox = bbox
        createFormSession += 1
        showCreatePopover = true
    }

    /// Adds the element the create form hands back and selects it. A form the
    /// popover closed on keeps its element too (HIG-W4-22), but leaves the mode,
    /// the selection and any newer box's popover to the click that closed it:
    /// that click may be the start of the next box's drag.
    func commitCreate(_ el: Element) {
        elements.append(el)
        guard showCreatePopover, el.bbox == pendingBBox else {
            if el.bbox == pendingBBox {
                pendingBBox = nil
            }
            return
        }
        select(el.id)
        mode = .select
        pendingBBox = nil
        showCreatePopover = false
    }

    func cancelCreate() {
        showCreatePopover = false
        pendingBBox = nil
    }

    func deleteSelected() {
        guard let id = selectedID else { return }
        elements.removeAll { $0.id == id }
        select(nil)
    }

    /// Preview bbox while drawing a new box, or nil when it's too small to matter.
    func previewBBox(canvasSize: CGSize) -> [Int]? {
        guard isDragging else { return nil }
        let box = BBoxGeometry.normalizeBox(from: dragStart, to: dragCurrent, in: canvasSize)
        return box[2] - box[0] >= 2 && box[3] - box[1] >= 2 ? box : nil
    }

    func element(withID id: UUID) -> Element? {
        elements.first { $0.id == id }
    }

    /// The element box under the normalized point. With no preference it is the topmost
    /// box; a drag start prefers the selection's active part (see `BBoxGeometry.hitTest`).
    func hitTest(_ normPt: CGPoint, preferring preferredID: UUID? = nil, part: BBoxPart = .target) -> BBoxHit? {
        BBoxGeometry.hitTest(normPt, elements: elements, preferring: preferredID, part: part)
    }

    /// The box a tap selects: the topmost one, or the selection's other box where both
    /// of its boxes hold the point (see `BBoxGeometry.tapHit`).
    func tapHit(_ normPt: CGPoint) -> BBoxHit? {
        BBoxGeometry.tapHit(normPt, elements: elements, selected: selectedID.map { BBoxHit(id: $0, part: activePart) })
    }

    // MARK: - Selection

    /// Selects an element's box. Every selection change selects the target, except a
    /// hit on a source box.
    func select(_ id: UUID?, part: BBoxPart = .target) {
        selectedID = id
        selectedPart = part
    }

    /// Selects the box a hit landed on, or clears the selection on a miss.
    func select(hit: BBoxHit?) {
        select(hit?.id, part: hit?.part ?? .target)
    }

    /// One of an element's boxes. Nil for a source the element does not have.
    func box(of element: Element, part: BBoxPart) -> [Int]? {
        switch part {
        case .target: element.bbox
        case .source: element.sourceBBox
        }
    }

    func updateElementPosition(id: UUID, part: BBoxPart, original: [Int], delta: CGSize) {
        guard let moved = BBoxGeometry.moved(original, delta: delta) else { return }
        setBox(moved, part: part, id: id)
    }

    func updateHandle(handle: BBoxResizeHandle, id: UUID, part: BBoxPart, original: [Int], delta: CGSize) {
        guard let resized = BBoxGeometry.resized(
            original, handle: handle, delta: delta, minBox: minBoxNorm
        ) else { return }
        setBox(resized, part: part, id: id)
    }

    /// Writes one box of an element. A source is only replaced, never added: an
    /// element without one keeps none.
    private func setBox(_ box: [Int], part: BBoxPart, id: UUID) {
        guard let idx = elements.firstIndex(where: { $0.id == id }) else { return }
        switch part {
        case .target:
            elements[idx].bbox = box
        case .source:
            guard elements[idx].sourceBBox != nil else { return }
            elements[idx].sourceBBox = box
        }
    }

    // MARK: - Z-order (stacking) — array order is the front/back order

    func moveForward(id: UUID) {
        elements.moveElement(id: id, by: 1)
    }

    func moveBackward(id: UUID) {
        elements.moveElement(id: id, by: -1)
    }

    // MARK: - Composition templates

    func chooseTemplate(_ template: BBoxTemplate) {
        if elements.isEmpty {
            applyTemplate(template, replace: true)
        } else {
            pendingTemplate = template
            showTemplateConfirm = true
        }
    }

    func applyTemplate(_ template: BBoxTemplate, replace: Bool) {
        // Each box sees the elements it joins, so a family can number new
        // elements past the ones already placed.
        var result = replace ? [] : elements
        for box in template.boxes {
            result.append(makeFromTemplate(box, result))
        }
        elements = result
        select(nil)
        mode = .select
        pendingTemplate = nil
    }

    // MARK: - Camera angle → style_description.photo (horizon line)

    private func writeCameraPOV(_ pov: CameraPOV) {
        guard let cameraStyle else { return }
        var style = cameraStyle.wrappedValue ?? IdeogramCaptionStyle()
        style.photo = pov.write(to: style.photo)
        cameraStyle.wrappedValue = style
    }

    func horizonDragGesture(canvasSize: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.canvasSpace))
            .onChanged { value in
                draggingHorizon = true
                let ny = Int((value.location.y / max(canvasSize.height, 1) * 1000).rounded())
                horizonNorm = max(0, min(1000, ny))
            }
            .onEnded { _ in
                draggingHorizon = false
                writeCameraPOV(CameraPOV.forHorizon(horizonNorm))
            }
    }

    // MARK: - Orientation anchor → element desc

    /// Head endpoint default: top-center of the box.
    func defaultAnchorA(_ el: Element) -> CGPoint {
        let cx = CGFloat(el.bbox[1] + el.bbox[3]) / 2
        let margin = max(30, CGFloat(el.bbox[2] - el.bbox[0]) / 6)
        return CGPoint(x: cx, y: CGFloat(el.bbox[0]) + margin)
    }

    /// Feet endpoint default: bottom-center of the box.
    func defaultAnchorB(_ el: Element) -> CGPoint {
        let cx = CGFloat(el.bbox[1] + el.bbox[3]) / 2
        let margin = max(30, CGFloat(el.bbox[2] - el.bbox[0]) / 6)
        return CGPoint(x: cx, y: CGFloat(el.bbox[2]) - margin)
    }

    func effectiveAnchorA(_ el: Element) -> CGPoint {
        anchorA ?? defaultAnchorA(el)
    }

    func effectiveAnchorB(_ el: Element) -> CGPoint {
        anchorB ?? defaultAnchorB(el)
    }

    /// 0–1000 norm point → canvas pixels.
    func anchorPoint(_ norm: CGPoint, _ canvas: CGSize) -> CGPoint {
        CGPoint(x: canvas.width * norm.x / 1000, y: canvas.height * norm.y / 1000)
    }

    /// Canvas pixels → 0–1000 norm point, clamped.
    func anchorNorm(_ pt: CGPoint, _ canvas: CGSize) -> CGPoint {
        CGPoint(
            x: max(0, min(1000, pt.x / max(canvas.width, 1) * 1000)),
            y: max(0, min(1000, pt.y / max(canvas.height, 1) * 1000))
        )
    }

    /// Clears anchors when the selection or orientation mode changes so the next
    /// box gets sensible defaults.
    func resetAnchors() {
        anchorForID = selectedID
        anchorA = nil
        anchorB = nil
    }

    func anchorDragGesture(isA: Bool, canvasSize: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.canvasSpace))
            .onChanged { value in
                let norm = anchorNorm(value.location, canvasSize)
                if isA {
                    anchorA = norm
                } else {
                    anchorB = norm
                }
            }
            .onEnded { _ in writeOrientation() }
    }

    /// Writes the orientation clause to the selected element's `desc`, replacing any
    /// previously-written clause rather than duplicating it.
    func writeOrientation() {
        guard let id = selectedID,
              let idx = elements.firstIndex(where: { $0.id == id }) else { return }
        let el = elements[idx]
        let zoneA = BBoxGeometry.frameZone(forNorm: effectiveAnchorA(el))
        let zoneB = BBoxGeometry.frameZone(forNorm: effectiveAnchorB(el))
        let labelA = anchorLabelA.trimmingCharacters(in: .whitespaces)
        let labelB = anchorLabelB.trimmingCharacters(in: .whitespaces)
        elements[idx].desc = OrientationClause.apply(
            partA: labelA.isEmpty ? "head" : labelA, zoneA: zoneA,
            partB: labelB.isEmpty ? "feet" : labelB, zoneB: zoneB,
            to: el.desc
        )
    }
}
