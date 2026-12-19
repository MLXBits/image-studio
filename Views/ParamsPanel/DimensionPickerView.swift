import SwiftUI

// MARK: - Aspect ratio presets

enum AspectPreset: String, CaseIterable, Identifiable {
    case free = "Free"
    case w21h9 = "21:9"
    case w16h9 = "16:9"
    case w3h2 = "3:2"
    case w4h3 = "4:3"
    case w5h4 = "5:4"
    case sq1h1 = "1:1"
    case w4h5 = "4:5"
    case w3h4 = "3:4"
    case w2h3 = "2:3"
    case w9h16 = "9:16"
    case w9h21 = "9:21"

    /// How far a size's ratio may sit from a preset's and still count as it.
    private static let tolerance = 0.06

    static func detect(w: Int, h: Int) -> Self {
        let ratio = Double(w) / Double(h)
        guard let closest = Self.allCases
            .filter({ $0 != .free })
            .min(by: { abs(($0.ratio ?? 1) - ratio) < abs(($1.ratio ?? 1) - ratio) }),
            closest.matches(w: w, h: h)
        else { return .free }
        return closest
    }

    /// The preset a `w`×`h` size shows while `selected` is chosen: `selected` while the
    /// size still matches it, else the closest. A small snapped size can sit nearer a
    /// neighbour's ratio (5:4 at 416×320 reads as 4:3), and must keep the preset that made it.
    static func resynced(selected: Self, w: Int, h: Int) -> Self {
        selected.matches(w: w, h: h) ? selected : detect(w: w, h: h)
    }

    var id: String {
        rawValue
    }

    var ratio: Double? {
        switch self {
        case .free: nil
        case .w21h9: 21.0 / 9.0
        case .w16h9: 16.0 / 9.0
        case .w3h2: 3.0 / 2.0
        case .w4h3: 4.0 / 3.0
        case .w5h4: 5.0 / 4.0
        case .sq1h1: 1.0
        case .w4h5: 4.0 / 5.0
        case .w3h4: 3.0 / 4.0
        case .w2h3: 2.0 / 3.0
        case .w9h16: 9.0 / 16.0
        case .w9h21: 9.0 / 21.0
        }
    }

    var swapped: Self {
        switch self {
        case .free: .free
        case .w21h9: .w9h21
        case .w16h9: .w9h16
        case .w3h2: .w2h3
        case .w4h3: .w3h4
        case .w5h4: .w4h5
        case .sq1h1: .sq1h1
        case .w4h5: .w5h4
        case .w3h4: .w4h3
        case .w2h3: .w3h2
        case .w9h16: .w16h9
        case .w9h21: .w21h9
        }
    }

    /// Whether a `w`×`h` size is within tolerance of this preset's ratio.
    func matches(w: Int, h: Int) -> Bool {
        guard let r = ratio, w > 0, h > 0 else { return false }
        let actual = Double(w) / Double(h)
        return abs(r - actual) / actual < Self.tolerance
    }

    /// Canonical dimensions for this ratio at a target total area, so pressing a preset
    /// is always deterministic. The target comes from settings (normal vs rapid
    /// iteration); the constraints supply the step, per-axis range, and area cap.
    func dimensions(megapixels: Double, constraints: DimensionConstraints) -> (width: Int, height: Int)? {
        guard let ratio else { return nil }
        return constraints.dimensions(ratio: ratio, megapixels: megapixels)
    }
}

// MARK: - DimensionPickerView

struct DimensionPickerView: View {
    @Binding var width: Int
    @Binding var height: Int

    let constraints: DimensionConstraints
    let estimate: TimingStore.Estimate?

    @Environment(AppSettings.self) private var settings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var selectedAspect: AspectPreset
    @State private var aspectLocked: Bool
    /// The preset under the pointer: the canvas previews its shape.
    @State private var hoveredPreset: AspectPreset?
    /// Clears the hover preview a moment after the pointer leaves a pill.
    @State private var hoverClear: Task<Void, Never>?
    @State private var halfRes: Bool = false

    private var effectiveRatio: Double? {
        guard aspectLocked else { return nil }
        return selectedAspect.ratio
    }

    /// Editing the megapixel count needs a ratio to hold, so it is only offered while locked.
    private var megapixelSetter: ((Double) -> Void)? {
        guard aspectLocked else { return nil }
        return { setMegapixels($0) }
    }

    /// The area the preset buttons currently aim for, in megapixels.
    private var targetMegapixels: Double {
        halfRes ? settings.rapidTargetMegapixels : settings.targetMegapixels
    }

    private var previewRatio: Double {
        hoveredPreset?.ratio ?? Double(width) / Double(max(height, 1))
    }

    /// Where the area cap stops each axis. Both sliders keep the full per-axis scale, so
    /// the thumbs still show the aspect ratio; the cap is a marker on the track instead.
    /// The rows never end below the current value, so a size is always reachable again.
    private var widthLimit: Int {
        effectiveRatio.map { constraints.lockedLimits(ratio: $0).width } ?? constraints.maxSide(other: height)
    }

    private var heightLimit: Int {
        effectiveRatio.map { constraints.lockedLimits(ratio: $0).height } ?? constraints.maxSide(other: width)
    }

    private var dimensionsInfoText: Text {
        let target = mpText(settings.targetMegapixels)
        let rapid = mpText(settings.rapidTargetMegapixels)
        let bolt = Text(Image(systemName: "bolt.fill")).foregroundStyle(ColorRole.accent)
        let text = Text(
            """
            Output image size. Preset buttons set common aspect ratios at \(target) MP — \
            \(rapid) MP with rapid iteration (\(bolt)) on, both configurable in \(SettingsPath.text(.generation)). \
            Width and height snap to multiples of \(constraints.step). \
            The grid preview shows a preset's shape on hover.
            """,
            comment: "Dimensions info text: the two megapixel targets, the rapid-iteration bolt, then the size step"
        )
        guard let maxArea = constraints.maxArea else { return text }
        let cap = Text(
            "Total size is capped at ~\(maxArea / 1_000_000) MP across any aspect ratio.",
            comment: "Dimensions info text, appended when the model caps the total area"
        )
        return Text("\(text) \(cap)", comment: "Dimensions info text: the size text, then the area cap")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 10) {
                headerRow
                DimensionSliderRow(
                    label: "Width", value: widthBinding, range: constraints.range, step: constraints.step,
                    limit: max(widthLimit, width)
                )
                DimensionSliderRow(
                    label: "Height", value: heightBinding, range: constraints.range, step: constraints.step,
                    limit: max(heightLimit, height)
                )
            }
            // Lives here rather than beside the picker because the megapixel field
            // needs the aspect lock, which is this view's own state.
            GenerationEstimateView(
                estimate: estimate, width: width, height: height,
                onSetMegapixels: megapixelSetter
            )
        }
        .onChange(of: width) { _, w in resyncAspect(w: w, h: height) }
        .onChange(of: height) { _, h in resyncAspect(w: width, h: h) }
        .onChange(of: aspectLocked) { _, locked in
            if !locked {
                halfRes = false
            }
        }
    }

    // MARK: - Header row

    /// The widest row in every params panel, and the one that sets the whole panel's
    /// minimum width — so it has a hard budget: **305pt**. That is the 350pt pane less
    /// the panel's 12pt side padding, the scroll view's 5pt trailing content margin and
    /// the section container's 8pt side padding. Overflow here is not clipped locally:
    /// the panel's content column grows past the pane, the fixed-width frame centres it,
    /// and *every* label in the panel loses its leading edge. Measure before adding to
    /// this row (currently 297pt).
    private var headerRow: some View {
        // Matches the pair columns' spacing so 1:1 reads as one more column.
        HStack(alignment: .center, spacing: 3) {
            presetGrid

            Spacer(minLength: 2)

            HStack(alignment: .center, spacing: 6) {
                // Utility controls in a 2×2 block to save horizontal width: at the 28pt
                // icon-button standard a single row of four would cost 124pt, and even
                // the info button hanging off the end of this HStack put the row 18pt
                // over budget.
                // Zero gaps: the 28pt targets already carry the visual breathing room.
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 0) {
                        Button { aspectLocked.toggle() } label: {
                            Image(systemName: aspectLocked ? "lock.fill" : "lock.open")
                                .font(.caption)
                        }
                        .buttonStyle(.iconButton)
                        .foregroundStyle(aspectLocked ? ColorRole.accent : Color.secondary)
                        .iconLabel("Lock Aspect Ratio", help: aspectLocked ? "Unlock aspect ratio" : "Lock aspect ratio")
                        .accessibilitySelected(aspectLocked)

                        Button(action: swapDimensions) {
                            Image(systemName: "arrow.up.arrow.down")
                                .font(.caption)
                        }
                        .buttonStyle(.iconButton)
                        .iconLabel("Swap Width and Height")
                    }

                    HStack(spacing: 0) {
                        // Filled when on: the colour alone doesn't say it.
                        Button(action: toggleHalfRes) {
                            Image(systemName: halfRes ? "bolt.fill" : "bolt")
                                .font(.caption)
                        }
                        .buttonStyle(.iconButton)
                        .foregroundStyle(halfRes ? ColorRole.accent : Color.secondary)
                        .disabled(!aspectLocked)
                        .iconLabel(
                            "Rapid Iteration",
                            help: """
                            Rapid iteration: generate at \(mpText(settings.rapidTargetMegapixels)) MP \
                            instead of \(mpText(settings.targetMegapixels)) MP, \
                            and upscale later with image-to-image.
                            """
                        )
                        .accessibilitySelected(halfRes)

                        InfoButton(
                            title: "Dimensions",
                            description: dimensionsInfoText
                        )
                    }
                }

                canvasPreview
            }
        }
    }

    // MARK: - Preset grid

    /// The solo chip and the pairs are one focus stop; the arrow keys move through them.
    private var presetGrid: some View {
        HStack(alignment: .center, spacing: 3) {
            presetPill(AspectPresetGrid.solo)

            HStack(alignment: .center, spacing: 3) {
                ForEach(AspectPresetGrid.pairs.indices, id: \.self) { idx in
                    let (top, bottom) = AspectPresetGrid.pairs[idx]
                    VStack(spacing: 3) {
                        presetPill(top)
                        presetPill(bottom)
                    }
                }
            }
        }
        .focusable()
        .onMoveCommand { direction in
            let current = aspectLocked ? selectedAspect : .free
            if let next = AspectPresetGrid.neighbor(of: current, direction) {
                selectPreset(next)
            }
        }
    }

    // MARK: - Canvas preview

    private var canvasPreview: some View {
        let maxSide: CGFloat = 38
        let ratio = CGFloat(previewRatio)
        let boxW: CGFloat = ratio >= 1 ? maxSide : maxSide * ratio
        let boxH: CGFloat = ratio >= 1 ? maxSide / ratio : maxSide

        return ZStack {
            RoundedRectangle(cornerRadius: Radius.nestedMinimum)
                .fill(.fill.quaternary)
            CanvasGridLines(cols: 3, rows: 3)
                .stroke(.separator, lineWidth: 0.5)
                .clipShape(RoundedRectangle(cornerRadius: Radius.nestedMinimum))
            RoundedRectangle(cornerRadius: Radius.nestedMinimum)
                .strokeBorder(.tertiary, lineWidth: 1)
        }
        .frame(width: boxW, height: boxH)
        .frame(width: maxSide, height: maxSide, alignment: .center)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: previewRatio)
        .accessibilityHidden(true)
    }

    // MARK: - Ratio-enforcing bindings

    private var widthBinding: Binding<Int> {
        Binding(
            get: { width },
            set: { newVal in
                if let ratio = effectiveRatio {
                    let size = constraints.lockedSize(width: newVal, ratio: ratio)
                        ?? (newVal, constraints.snap(Double(newVal) / ratio))
                    applyDimensions(width: size.width, height: size.height, preserveRatio: true)
                } else {
                    applyDimensions(width: newVal, height: height, preserveRatio: false)
                }
            }
        )
    }

    private var heightBinding: Binding<Int> {
        Binding(
            get: { height },
            set: { newVal in
                if let ratio = effectiveRatio {
                    let size = constraints.lockedSize(height: newVal, ratio: ratio)
                        ?? (constraints.snap(Double(newVal) * ratio), newVal)
                    applyDimensions(width: size.width, height: size.height, preserveRatio: true)
                } else {
                    applyDimensions(width: width, height: newVal, preserveRatio: false, reduceHeight: true)
                }
            }
        )
    }

    init(
        width: Binding<Int>, height: Binding<Int>,
        constraints: DimensionConstraints = .legacy, estimate: TimingStore.Estimate?
    ) {
        _width = width
        _height = height
        self.constraints = constraints
        self.estimate = estimate
        let asp = AspectPreset.detect(w: width.wrappedValue, h: height.wrappedValue)
        _selectedAspect = State(initialValue: asp == .free ? .w16h9 : asp)
        _aspectLocked = State(initialValue: asp != .free)
    }

    // MARK: - Actions

    private func presetDimensions(for preset: AspectPreset) -> (width: Int, height: Int)? {
        preset.dimensions(megapixels: targetMegapixels, constraints: constraints)
    }

    private func resyncAspect(w: Int, h: Int) {
        // Auto-detection must never re-lock: once the user unlocks, typing a value
        // that happens to line up with a preset ratio should keep the aspect unlocked.
        guard aspectLocked else { return }
        let detected = AspectPreset.resynced(selected: selectedAspect, w: w, h: h)
        if detected != .free {
            selectedAspect = detected
        } else {
            aspectLocked = false
        }
    }

    // MARK: - Preset pill

    private func selectPreset(_ preset: AspectPreset) {
        selectedAspect = preset
        aspectLocked = true
        if let (w, h) = presetDimensions(for: preset) {
            applyDimensions(width: w, height: h, preserveRatio: true)
        }
    }

    private func presetPill(_ preset: AspectPreset) -> some View {
        let isActive = aspectLocked && selectedAspect == preset
        return Button { selectPreset(preset) } label: {
            Text(preset.rawValue).font(.subheadline)
        }
        .buttonStyle(SelectableChipStyle(isOn: isActive))
        .focusable(false)
        .onHover { inside in hover(preset, inside: inside) }
        .accessibilityLabel("\(preset.rawValue) aspect ratio")
        .accessibilitySelected(isActive)
    }

    /// Entering a pill previews its shape. Leaving clears the preview a moment later,
    /// unless another pill took it first, so crossing the gaps between pills doesn't
    /// snap it back to the current size.
    private func hover(_ preset: AspectPreset, inside: Bool) {
        hoverClear?.cancel()
        if inside {
            hoveredPreset = preset
            return
        }
        guard hoveredPreset == preset else { return }
        hoverClear = Task {
            try? await Task.sleep(for: .milliseconds(120))
            if !Task.isCancelled, hoveredPreset == preset {
                hoveredPreset = nil
            }
        }
    }

    private func swapDimensions() {
        Swift.swap(&width, &height)
        if selectedAspect != .free {
            selectedAspect = selectedAspect.swapped
        }
    }

    private func toggleHalfRes() {
        halfRes.toggle()
        if let (w, h) = presetDimensions(for: selectedAspect) {
            applyDimensions(width: w, height: h, preserveRatio: true)
        }
    }

    /// Resizes to `megapixels` at the locked ratio. Only reachable while locked, so
    /// the ratio is always a preset's.
    private func setMegapixels(_ megapixels: Double) {
        guard let ratio = effectiveRatio else { return }
        halfRes = false
        let (w, h) = constraints.dimensions(ratio: ratio, megapixels: megapixels)
        applyDimensions(width: w, height: h, preserveRatio: true)
    }

    // MARK: - Math helpers

    /// Trims a megapixel target for display: 1 rather than 1.00, 0.25 rather than 0.3.
    private func mpText(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0 ... 2)))
    }

    /// Snaps + area-fits a (width, height) pair via the active constraints, then
    /// commits both bindings. For the unlocked single-axis case, `reduceHeight`
    /// selects which side absorbs any area-cap reduction (the just-edited axis).
    private func applyDimensions(
        width w: Int, height h: Int, preserveRatio: Bool, reduceHeight: Bool = false
    ) {
        let fitted: (width: Int, height: Int)
        if !preserveRatio, reduceHeight {
            // `fit` reduces `width` to satisfy the area cap; swap so it reduces height.
            let swapped = constraints.fit(width: h, height: w, preserveRatio: false)
            fitted = (swapped.height, swapped.width)
        } else {
            fitted = constraints.fit(width: w, height: h, preserveRatio: preserveRatio)
        }
        width = fitted.width
        height = fitted.height
    }
}

// MARK: - Grid lines shape

nonisolated private struct CanvasGridLines: Shape {
    let cols: Int
    let rows: Int

    func path(in rect: CGRect) -> Path {
        var p = Path()
        for col in 1 ..< cols {
            let x = rect.width * CGFloat(col) / CGFloat(cols)
            p.move(to: CGPoint(x: x, y: rect.minY))
            p.addLine(to: CGPoint(x: x, y: rect.maxY))
        }
        for row in 1 ..< rows {
            let y = rect.height * CGFloat(row) / CGFloat(rows)
            p.move(to: CGPoint(x: rect.minX, y: y))
            p.addLine(to: CGPoint(x: rect.maxX, y: y))
        }
        return p
    }
}
