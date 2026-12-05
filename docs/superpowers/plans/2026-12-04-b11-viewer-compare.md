# B11 Viewer and Compare Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make the full-size viewer and Compare behave alike: both full screen with no window toolbar, dark appearance, clear glass over media, Close top-leading, double-click closes, and a zoom readout. The preview pane's empty states move to `ContentUnavailableView`.

**Architecture:** `ViewerFullScreenController` is unchanged; `ContentView` drives it, and the toolbar's visibility, from `isOverlayShowing` instead of `fullSizeImage != nil`. The readout is a pure function on `ImageZoomState`, and both overlays format it. Everything else is view-level edits in `FullSizeImageView`, `CompareView` and `PreviewPaneView`.

**Tech Stack:** SwiftUI on macOS 26 (`glassEffect`, `ContentUnavailableView`), Swift Testing, XcodeGen project.

**Spec:** `docs/superpowers/specs/2026-12-04-b11-viewer-compare-design.md`

## Global Constraints

- Never edit the `.xcodeproj`; no new directories are needed, so no `xcodegen generate`.
- Before every commit, both must pass: `swiftformat --lint --config .swiftformat .` and `swiftlint lint --config .swiftlint.yml --baseline .swiftlint-baseline.json --strict` (CI pins SwiftFormat 0.64.7, SwiftLint 0.65.1). Lint before building: the pre-build SwiftFormat pass rewrites files.
- Swift 6, default `MainActor` isolation; `ImageZoomState` is `nonisolated`, so new members on it stay pure.
- Every new or reworded user-facing string goes in `Resources/Localizable.xcstrings`: run `scripts/sync-strings.sh` after a command-line build.
- Icon-only controls keep `.buttonStyle(.iconButton)` and `.iconLabel(_:help:)`; the viewer's 44pt nav arrows keep their exemption.
- Glass only on chrome over images (spec §3). None in the params panel, gallery or preview pane.
- Agents never quit or relaunch the running app. The user does the hand checks.
- Commits carry no AI attribution.

## Review Focus

1. **Notched MacBook display, full screen:** Compare's top row and the viewer's Close and readout must not sit under the camera housing. Only the black backgrounds ignore the safe area; Compare's controls stay inside it (Task 3).
2. **Viewer → Compare hand-off, or an image deleted while Compare is up:** the window must not leave full screen and enter again on a hand-off, and must leave full screen when Compare closes because its item vanished. Both follow from keying on `isOverlayShowing` (Task 4).
3. **User's own full screen (⌃⌘F) while Compare is up:** closing Compare leaves the window full screen. The controller's `didEnter` already handles this; Task 4 must not bypass `setActive`.
4. **Compare with images of different sizes:** the readout shows a factor (for example "2.0×"), never a misleading percentage (Task 1).
5. **A double-click on a zoomed image:** it closes the overlay. No "reset to fit" branch is left in either overlay (Tasks 2 and 3).

---

### Task 1: Zoom readout value

**Files:**
- Modify: `Utilities/ImageZoomState.swift`
- Test: `Tests/ImageZoomStateTests.swift`

**Interfaces:**
- Produces: `ImageZoomState.Readout` (`nonisolated enum Readout: Equatable { case percent(CGFloat); case factor(CGFloat) }`), where `.percent(2.5)` means 250% of actual size and `.factor(2)` means 2× over fit. Also `func readout(in fit: Fit) -> Readout?`.

- [ ] **Step 1: Write the failing tests** in a new `// MARK: - Readout` section of `ImageZoomStateTests`, using the file's `frame` (a 440pt pane with 20pt padding, so 400pt available) and `square` (800×800, fitted at 0.5 points per pixel):

```swift
@Test func theReadoutIsHiddenAtFit() {
    #expect(ImageZoomState().readout(in: fit(square)) == nil)
}

@Test func theReadoutIsAPercentOfActualSize() {
    var zoom = ImageZoomState()
    zoom.zoom(by: 5, toward: nil, in: fit(square))
    // 0.5 pt/px at fit × 5 = 2.5 pt/px.
    #expect(zoom.readout(in: fit(square)) == .percent(2.5))
}

@Test func imagesOfDifferentSizesReadAsAFactorOverFit() {
    var zoom = ImageZoomState()
    let pair = fit(square, CGSize(width: 1600, height: 800))
    zoom.zoom(by: 2, toward: nil, in: pair)
    #expect(zoom.readout(in: pair) == .factor(2))
}

@Test func withoutLayoutTheReadoutFallsBackToAFactor() {
    var zoom = ImageZoomState()
    zoom.zoom(by: 3, toward: nil, in: fit(square))
    let unlaid = ImageZoomState.Fit(images: [square], frame: .zero, padding: 20)
    #expect(zoom.readout(in: unlaid) == .factor(3))
}
```

- [ ] **Step 2: Run them and confirm they fail to compile**

Run: `xcodebuild test -project "MLXBits Image Studio.xcodeproj" -scheme "MLXBits Image Studio" -only-testing:"MLXBits Image StudioTests/ImageZoomStateTests" 2>&1 | grep -E "error:|passed|failed" | head`
Expected: `error: … has no member 'readout'`.

- [ ] **Step 3: Implement `Readout` and `readout(in:)` in `ImageZoomState`.** Return nil when `!isZoomed`. Return `.percent(fitted * scale)` when `fit.imagesShareASize` and `fit.fittedScale` is non-nil. Otherwise return `.factor(scale)`. Add a doc comment naming the View ▸ Actual Size convention (one image pixel to one point).

- [ ] **Step 4: Run the tests again**

Same command. Expected: every `ImageZoomStateTests` test passes.

- [ ] **Step 5: Lint and commit**

```bash
git add Utilities/ImageZoomState.swift Tests/ImageZoomStateTests.swift
git commit -m "feat: zoom readout value for the viewer and Compare"
```

### Task 2: Full-size viewer chrome

**Files:**
- Modify: `Views/PreviewPane/FullSizeImageView.swift`
- Create: `Views/Shared/ZoomReadoutText.swift`

**Interfaces:**
- Consumes: `ImageZoomState.readout(in:) -> Readout?` (Task 1).
- Produces: `struct ZoomReadoutText: View { let readout: ImageZoomState.Readout }`, which Task 3 reuses. It renders `.percent(x)` as `Text(x, format: .percent.precision(.fractionLength(0)))` and `.factor(x)` as `Text("\(x, format: .number.precision(.fractionLength(1)))×")`, in `.caption.monospacedDigit()` with `.secondary` foreground. Its accessibility label is "Zoom" plus its value.

- [ ] **Step 1: Set dark appearance at the root.** Add `.environment(\.colorScheme, .dark)` to the body's root `ZStack`, and remove the same modifier from `cullPill`.
- [ ] **Step 2: Swap fixed whites for hierarchical styles.** The close glyph `.white.opacity(0.8)` becomes `.primary`. The nav glyph `.white` becomes `.primary`. The cull pill's `dim: .white.opacity(0.6)` becomes `.secondary`, which is `CullControls`' default, so drop the argument and update `CullControls.dim`'s doc comment. The hint line's `.white.opacity(0.55)` becomes `.secondary`.
- [ ] **Step 3: Glass.** On `cullPill`, replace `.background(.black.opacity(0.55), in: Capsule())` and the white `strokeBorder` overlay with `.glassEffect(.clear, in: Capsule())`. In `navButton`, replace `.background(.white.opacity(0.18), in: Circle())` with `.glassEffect(.clear, in: Circle())`. Give the hint line `.padding(.horizontal, 10).padding(.vertical, 4)` and then `.glassEffect(.regular, in: Capsule())`.
- [ ] **Step 4: Close top-leading, readout top-trailing.** In the top `HStack`, put Close first, then `Spacer()`, then `ZoomReadoutText(readout:)` when `zoom.readout(in: fit)` is non-nil, inset by the same 8pt padding as Close. Both fade with `chromeVisible`. Update the "top-right" comment to say top-leading.
- [ ] **Step 5: Double-click closes.** `.onTapGesture(count: 2) { onDismiss() }`, with no `zoom.isZoomed` branch.
- [ ] **Step 6: Lint, then build**

Run: `xcodebuild -project "MLXBits Image Studio.xcodeproj" -scheme "MLXBits Image Studio" -configuration Debug build 2>&1 | grep -E "error:|warning:|BUILD" | tail -5`
Expected: `** BUILD SUCCEEDED **`, no warnings.

- [ ] **Step 7: Commit**

```bash
git add Views/PreviewPane/FullSizeImageView.swift Views/Shared/ZoomReadoutText.swift Views/Shared/CullControls.swift
git commit -m "HIG B11: viewer chrome in dark glass, Close leading, zoom readout"
```

### Task 3: Compare chrome

**Files:**
- Modify: `Views/PreviewPane/CompareView.swift`

**Interfaces:**
- Consumes: `ZoomReadoutText` (Task 2), `ImageZoomState.readout(in:)` (Task 1).

- [ ] **Step 1: Dark appearance and background.** Add `.environment(\.colorScheme, .dark)` at the root `ZStack`. Change `Color.black` to `Color.black.ignoresSafeArea()`, so the black reaches the screen's edges while the `VStack` of controls stays inside the safe area (Review Focus 1).
- [ ] **Step 2: Swap fixed whites.** Close glyph → `.primary`. Title, cycle buttons and Make Select foreground → `.primary`. The "3 / 12" readout and Fit → `.secondary`. The hint bar → `.secondary`. Leave the badges' `.white` text on tinted capsules and the pane's `Color.white.opacity(0.03)` fill as they are.
- [ ] **Step 3: Glass on Make Select.** Replace `.background(.white.opacity(0.14), in: Capsule())` with `.glassEffect(.clear, in: Capsule())`, keeping `.contentShape(Capsule())` inside the label.
- [ ] **Step 4: Readout beside Fit.** Inside the `if zoom.isZoomed` block, put `ZoomReadoutText` before the Fit button when `zoom.readout(in: fit)` is non-nil.
- [ ] **Step 5: Double-click closes.** The pane's `.onTapGesture(count: 2) { onDismiss() }`. Delete `toggleZoom()`.
- [ ] **Step 6: Lint, then build** (Task 2's command). Expected: `** BUILD SUCCEEDED **`, no warnings.
- [ ] **Step 7: Commit**

```bash
git add Views/PreviewPane/CompareView.swift
git commit -m "HIG B11: Compare chrome in dark glass, double-click closes, zoom readout"
```

### Task 4: Compare goes full screen

**Files:**
- Modify: `App/ContentView.swift` (the toolbar modifier near `.toolbar(fullSizeImage == nil ? …`, the `onChange(of: fullSizeImage != nil)`, the `onChange(of: isOverlayShowing)`, and the comment above the `"model"` toolbar item)
- Modify: `Views/PreviewPane/ViewerFullScreen.swift` (doc comment only)

**Interfaces:**
- Consumes: `isOverlayShowing` (exists in `ContentView`), `ViewerFullScreenController.setActive(_:)` (unchanged).

- [ ] **Step 1: Hide the toolbar for either overlay:** `.toolbar(isOverlayShowing ? .hidden : .automatic, for: .windowToolbar)`. Update its comment to name both overlays.
- [ ] **Step 2: Drive full screen from `isOverlayShowing`.** Delete `.onChange(of: fullSizeImage != nil)`. In the existing `.onChange(of: isOverlayShowing)`, take the new value and call `viewerFullScreen.setActive(showing)` before posting the layout notification.
- [ ] **Step 3: Comments.** The `"model"` item's comment: the controls wait while either overlay covers the window, for the frame before the toolbar hides. `ViewerFullScreenController`'s doc comment: it holds the window full screen while the viewer or Compare is up, and a full-screen window can't be dragged, so the titlebar hang from `a2e2ef3` stays out of reach for both. Keep the property name `viewerFullScreen`.
- [ ] **Step 4: Lint, build, and run the full test suite**

Run: `xcodebuild -project "MLXBits Image Studio.xcodeproj" -scheme "MLXBits Image Studio" test 2>&1 | grep -E "error:|warning:|Test run|failed" | tail -5`
Expected: the test run passes with 0 failures and no warnings.

- [ ] **Step 5: Commit**

```bash
git add App/ContentView.swift Views/PreviewPane/ViewerFullScreen.swift
git commit -m "HIG B11: Compare goes full screen and hides the toolbar, as the viewer does"
```

### Task 5: Preview pane empty states

**Files:**
- Modify: `Views/PreviewPane/PreviewPaneView.swift` (`idleView`, `cancelledView`, `queuedView(displayName:)`)

- [ ] **Step 1: Rebuild the three views with `ContentUnavailableView`**, keeping each glyph and string exactly so the catalog keys stay:
  - idle: `Label("Ready to generate", systemImage: "wand.and.sparkles")`, with description `Text("Write a prompt and press \(KeyboardShortcutCatalog.generate.symbols)")`.
  - cancelled: `Label("Cancelled", systemImage: "stop.circle")`.
  - queued: `Label("Waiting in queue", systemImage: "clock")`, with description `Text(displayName)`.

  Check each call site's frame: if the old `VStack` relied on a parent to centre it, `ContentUnavailableView` still centres.
- [ ] **Step 2: Lint, then build** (Task 2's command). Expected: `** BUILD SUCCEEDED **`.
- [ ] **Step 3: Commit**

```bash
git add Views/PreviewPane/PreviewPaneView.swift
git commit -m "HIG B11: preview pane empty states use ContentUnavailableView"
```

### Task 6: Shortcut list, strings and the audit

**Files:**
- Modify: `Views/PreviewPane/FullSizeImageView.swift` (the `KeyboardShortcutCatalog` extension at the end)
- Modify: `Views/PreviewPane/CompareView.swift` (its `compareView` section)
- Test: `Tests/KeyboardShortcutCatalogTests.swift`
- Modify: `Resources/Localizable.xcstrings` (through `scripts/sync-strings.sh`)
- Modify: `docs/audits/2026-12-hig-audit.md`

**Interfaces:**
- Produces: `KeyboardShortcutCatalog.doubleClickGesture: String`, localized as "Double-click" with comment "Keyboard Shortcuts: a double-click on the image".

- [ ] **Step 1: Write the failing test**

```swift
@Test func doubleClickClosesBothOverlays() {
    let close = { (section: Catalog.Section) in section.entries.first { $0.action == "Close" } }
    #expect(close(Catalog.fullSizeView)?.keys.contains([Catalog.doubleClickGesture]) == true)
    #expect(close(Catalog.compareView)?.keys.contains([Catalog.doubleClickGesture]) == true)
}
```

- [ ] **Step 2: Run it and confirm it fails**

Run: `xcodebuild test -project "MLXBits Image Studio.xcodeproj" -scheme "MLXBits Image Studio" -only-testing:"MLXBits Image StudioTests/KeyboardShortcutCatalogTests" 2>&1 | grep -E "error:|passed|failed" | head`
Expected: `error: … has no member 'doubleClickGesture'`.

- [ ] **Step 3: Implement.** Add `doubleClickGesture` beside `scrollGesture`. The viewer's Close entry becomes `Entry("Close", ["⎋"], [spaceKey], [doubleClickGesture])`, and Compare's becomes `Entry("Close", ["⎋"], [doubleClickGesture])`.
- [ ] **Step 4: Run the test again.** Same command. Expected: every `KeyboardShortcutCatalogTests` test passes.
- [ ] **Step 5: Sync strings.** Run `scripts/sync-strings.sh`. Check with `git diff Resources/Localizable.xcstrings` that the new keys are there: "Double-click", the factor readout's `%@×` and "Zoom". Check that no unrelated entries were rewritten.
- [ ] **Step 6: Update the audit** as spec §6 says:
  - Add a B11 paragraph to Status, leaving the PR number as `#NNN` until the PR exists.
  - The Decisions table's B11 row gets the decided wording.
  - The Recommended order's phase-3 line gets the B11 PR.
  - The B11 batch row is marked done.
  - HIG-W1-09 is reclassed Intentional, with the trade-off and the titlebar-hang reason.
  - HIG-W3-09, HIG-W1-10, HIG-W3-24, HIG-W8-03, HIG-W8-20 and HIG-W6-14 each get the "**Fixed in #NNN.**" prefix. HIG-W6-14's note says double-click closes by the user's decision. HIG-W8-20's note says the Support and onboarding glyphs are page headers, out of scope.
  - Update the V/D/P note if the counts move.
- [ ] **Step 7: Run the full gate:** both lint commands, then Task 4's full test command. Expected: lint clean, 0 test failures, no warnings.
- [ ] **Step 8: Commit**

```bash
git add Views/PreviewPane/FullSizeImageView.swift Views/PreviewPane/CompareView.swift Tests/KeyboardShortcutCatalogTests.swift Resources/Localizable.xcstrings docs/audits/2026-12-hig-audit.md
git commit -m "HIG B11: double-click in the shortcut list, strings, and the audit"
```

After Task 6, the user runs the spec's five hand checks on the built app. The `#NNN` placeholders are filled once the PR is open.
