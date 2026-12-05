# B11: the full-size viewer and Compare

HIG audit batch B11 (`docs/audits/2026-12-hig-audit.md`), 6 findings plus
HIG-W1-10 (merged into HIG-W3-09). Decided 2026-12-04. One PR.

## Why

The viewer and Compare are the two culling overlays, and they don't behave the
same way. The viewer takes the window full screen and hides the toolbar. Compare
stays in the window with the toolbar live, so the toolbar's items act on the UI
hidden under it. Compare also draws its own toolbar row, so there are two. Both
overlays were black but never declared dark mode, so in Light mode the system
parts inside them (hover fills, the spinner) disappear. Their chrome uses fixed
alpha fills where macOS 26 asks for clear glass over media.

## Goals

- Close HIG-W3-09 (with HIG-W1-10), HIG-W3-24, HIG-W8-03, HIG-W8-20 and the rest
  of HIG-W6-14.
- Make both overlays look and behave alike: full screen, no window toolbar, the
  same Close position, and a double-click that closes.
- Record HIG-W1-09 as Intentional.

## Non-goals

- **Changing how the viewer goes full screen.** The forced full screen is the
  user's decision and has been the design from the start. HIG-W1-09 is
  reclassed as Intentional. The audit row should name the trade-off: a Space
  transition each way, and tiled or Stage Manager windows leave their place
  while the overlay is up. It should also give the reason: a full-screen window
  can't be dragged, so the titlebar-drag hang from `a2e2ef3` can't be reached.
- **A separate viewer window**, or a borderless window that covers the screen
  instead. The first is a large refactor for layouts the user doesn't use. The
  second is a workaround.
- **Zoom in the preview pane.** HIG-W6-14 mentions it, but its fix list doesn't
  ask for it.

## Anti-goals

- Losing any Compare control. Close, the title, Make Select, the candidate
  cycle with its "3 / 12" readout, and Fit all stay in Compare's own top row.
- Glass in the content layer (params panel, gallery, preview pane). Glass goes
  only on chrome that floats over images.

## Approaches considered

For HIG-W1-09:

1. **In the window**, with full screen only when the user asks for it. Rejected:
   the user wants full screen kept.
2. **Full screen kept, with a "Viewer opens full screen" setting.** Rejected for
   the same reason, and it adds a second path to test.
3. **A window of its own.** Rejected: see Non-goals.

**Picked: keep the current full-screen controller unchanged.**

For Compare (HIG-W3-09):

1. **Compare stays in the window and hides the toolbar.** Rejected: the overlays
   would still differ, and the titlebar strip would be draggable again.
2. **Compare goes full screen the way the viewer does.** Picked. It reuses the
   same controller, and it puts Compare out of reach of the titlebar hang too.

## Design

### 1. Compare goes full screen (HIG-W3-09, HIG-W1-10)

- `ViewerFullScreenController.setActive` follows `isOverlayShowing` (viewer or
  Compare), not `fullSizeImage != nil`. A hand-off from one overlay to the other
  keeps that value true, so the window doesn't leave full screen and enter
  again.
- `.toolbar(…, for: .windowToolbar)` hides the toolbar while either overlay is
  up.
- `CompareView` ignores the safe area, as `FullSizeImageView` does, so no strip
  of window shows above it. Its top row keeps its 12pt inset from the screen
  edge.
- Update the controller's doc comment and the toolbar comments
  (`ContentView.swift`, the "Compare doesn't" note above the model item) to say
  that both overlays do this. Keep `.disabled(isOverlayShowing)` on the toolbar
  items: it costs nothing, and it covers the frame before the toolbar hides.
- The user's own full screen (View ▸ Enter Full Screen or the green button) is still left alone, as
  the controller already handles.

### 2. Appearance (HIG-W8-03, HIG-W8-04)

Changed after the hand checks, by the user's decision: the overlays follow the
appearance instead of staying dark. A black screen is unwelcome to people who
chose Light mode.

- Both overlays draw `Color.overlaySurround` (`Views/Shared/OverlaySurround.swift`):
  the window background in Light mode and black in Dark mode. They set no colour
  scheme of their own, and the cull pill's forced dark scheme goes.
- Swap `.white.opacity(x)` foregrounds for `.primary`, `.secondary` and
  `.tertiary`. Plain `.white` text becomes `.primary`, and Compare's pane fill
  becomes `Color.primary.opacity(0.03)`. The shared hover fill, Compare's loading
  spinner and the cull pill's divider then adapt with no special cases.
- Keep Compare's tinted Select and Candidate badges, with white text. Those tints
  are identity colours, not chrome.
- HIG-W8-04 (Intentional: permanently dark) is reversed.

### 3. Clear glass over media (HIG-W3-24)

- Viewer: the cull pill uses `.glassEffect(.clear, in: Capsule())`, replacing
  the black fill and white stroke. The nav arrows use
  `.glassEffect(.clear, in: Circle())`, replacing the 0.18 white fill.
- Viewer: the hint line gets `.glassEffect(.regular, in: Capsule())` with small
  padding, because a zoomed image can sit under it.
- Compare: Make Select uses `.glassEffect(.regular, in: Capsule())`: the top row
  sits over flat black, where clear glass has no body (changed at review).
  Compare's hint bar sits below the panes, never on an image, so it gets no glass.
- The system's Reduce Transparency and Increase Contrast fallbacks come with
  `glassEffect`. Add no checks of our own.

### 4. One layout for Close, and system empty states (HIG-W8-20)

- The viewer's Close moves to top-leading, as in Compare and the macOS
  convention.
- The preview pane's idle ("Ready to generate"), cancelled and queued states
  become `ContentUnavailableView`, so glyph and title sizes come from the system.
  The idle state keeps its "Write a prompt and press ⌘↩" description. The queued
  state keeps the job name as its description. The empty gallery already uses
  `ContentUnavailableView`.
- Out of scope: the 44pt glyphs in Support, the output-folder prompt and the
  models-folder step. Those are page headers, not empty states. The audit row
  should say so when it is marked fixed.

### 5. Zoom: double-click and a readout (rest of HIG-W6-14)

Already done in #154 and #155: scroll pans, pinch and ⌘-scroll zoom, and the View
menu has Zoom In, Zoom Out, Actual Size and Zoom to Fit.

- **Double-click closes, in both overlays.** This is the user's decision. A
  double-click on a preview or a gallery image opens the viewer, so a
  double-click is the natural way out. It closes whether or not the image is
  zoomed: the viewer's "zoomed: reset to fit" branch goes away. Compare's
  double-click stops toggling 2× and closes too, so the two overlays agree.
  Compare's zoom stays on pinch, ⌘-scroll, the View menu and Fit.
- **A zoom readout while zoomed.** It shows a percentage of actual size (one
  image pixel to one point, the View ▸ Actual Size convention), for example
  "250%". In the viewer it sits top-trailing, where Close was, and fades with
  the chrome. In Compare it sits beside Fit. When Compare's images differ in
  size there is no single percentage, so it shows the factor over fit instead
  ("2.0×"). It is hidden at fit. *(My call.)*
- Put the readout value in `ImageZoomState` as a pure function, with Swift
  Testing tests beside `Tests/ImageZoomStateTests.swift`.
- Add "Double-click" as a gesture name, and list it with Esc on the Close entry
  of both `KeyboardShortcutCatalog` sections (the viewer's Close also keeps
  Space).

### 6. The audit document

- B11's row: done, with the PR number. HIG-W1-09 reclassed Intentional, with the
  wording from Non-goals. The B11 line in the Decisions table: "**Decided
  2026-12-04:** the viewer keeps forcing full screen (HIG-W1-09, Intentional);
  Compare goes full screen the same way."
- Each fixed row gets the bold "**Fixed in #NNN.**" prefix, as earlier batches
  did. HIG-W6-14's note says that double-click closes, by the user's decision,
  instead of zooming as the row suggested.
- The Status section gets a B11 paragraph, and the Recommended order's phase-3
  line gets B11's PR.

## Constraints

- Every new or reworded string goes into `Resources/Localizable.xcstrings`: the
  readout, the double-click entry, and the `ContentUnavailableView` titles where
  their wording changes.
- Icon-only controls keep `.iconButton` and `.iconLabel`. The nav arrows keep
  their 44pt exemption.
- Lint gate (SwiftFormat 0.64.7 and SwiftLint 0.65.1) before every commit.

## Hand checks for the user

1. Open the viewer, then Compare, from a window that isn't full screen. Each
   enters full screen, shows no window toolbar, and returns the window to where
   it was on Esc.
2. With the window already full screen (View ▸ Enter Full Screen), open and close each. The window
   stays full screen.
3. In Light appearance, hover Close, the arrows and the cycle buttons. Each shows
   a hover highlight. Compare's spinner shows while a large image loads.
4. Turn on Reduce Transparency, then Increase Contrast. The cull pill, the arrows
   and Make Select stay legible and change appearance.
5. Zoom in each overlay. The readout shows while zoomed and hides at fit. A
   double-click closes each overlay, zoomed or not.

## Left to the builder

- The exact glass padding and the readout's font. Use the caption sizes the
  chrome already uses.
- Whether the viewer's `Divider` in the cull pill still needs its frame once the
  colour scheme is set.
