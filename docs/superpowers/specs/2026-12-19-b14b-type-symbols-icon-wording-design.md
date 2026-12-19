# B14b: type, symbols, icon and wording — design

Date: 2026-12-19. Batch B14b of the HIG audit (`docs/audits/2026-12-hig-audit.md`,
remediation batches table). Base: `main` at `1c911b3` (after B14a, #177).

## Intent

The last polish batch before Settings (B15). It makes the app read as one product in four
places where it drifts today: the words it uses for the same thing, the symbols it draws for
the same action, how it sets numbers and text, and an app icon that predates macOS 26's
layered icons. The user's own requirement on top of the audit: **the fixes must not drift
again.** Each area gets one source of truth plus a lint rule that fails CI, the way B14a did
colours (`ColorRoles.swift` + `raw_colour`).

## Findings in scope

HIG-W8-08, HIG-W8-09, HIG-W8-10, HIG-W8-11, HIG-W8-13, HIG-W8-14, HIG-W8-17, HIG-W8-19,
HIG-W7-15. The audit's file:line references are from early December; counts below were
re-measured on `1c911b3`. Treat the audit rows as the list of symptoms, and re-grep at
implementation time.

## Goals

1. One vocabulary, recorded in `GLOSSARY.md`, held by `Terms.swift` and a `drifting_term`
   lint rule (W8-13), plus one capitalisation and ellipsis rule set applied in one sweep (W8-14).
2. One symbol per concept, held by a symbol map and a lint rule (W8-09); direction-bearing
   symbols that flip right to left (W8-19).
3. One typeface for numbers, and locale-aware units and number formatting (W8-08, W8-17).
4. No text below 10pt, text styles instead of fixed sizes, held by a lint rule (W7-15).
5. Correct template thumbnail assets (W8-11).
6. A layered vector app icon in Icon Composer format (W8-10), last in the PR.

## Non-goals

- **No in-app text-size setting** (W7-15 decision, 2026-12-19). It collides with the 350pt
  params pane and its 305pt row budget (AGENTS.md › Params panel width budget).
- **No localization work beyond what new or reworded strings need.** Every string this batch
  rewords goes through the String Catalog (AGENTS.md › Localization); the broad sweep is B17
  (HIG-W8-18).
- **No BBox canvas changes.** Its 9pt labels (`BBoxEditorView+Canvas.swift:191,217,267`) and
  its `.system(size:)` stay with B16, excluded from the new rules as `raw_colour` excludes them.
- **No alert-button rewording** beyond W8-14's list; HIG-W4-17 is already fixed.

## Anti-goals

- A sweep that changes model IDs, repo names, file names, sidecar keys, UserDefaults keys or
  NDJSON fields. Only user-visible strings change. "img2img" in identifiers, `FLUX3` in Swift
  names and `hf_` in CLI flags stay.
- A text-scaling rule that breaks the width budget. The steps + seed row (301pt) and the
  dimension header (300pt) are near the 305pt line; measure them after any font change.
- An icon that looks worse than today's. The user will judge it and may revert that commit;
  keep it the last commit so a revert is clean.

## Constraints

- Lint gate: SwiftFormat 0.64.7 and SwiftLint 0.65.1, strict, with the baseline. New custom
  rules must pass on the tree they land in, with no baseline additions.
- Swift 6, default MainActor; `Terms` and the symbol map are pure constants, so mark them
  `nonisolated` (they may be read from nonisolated formatters and tests).
- String Catalog: every reworded string is a single literal, re-synced with
  `scripts/sync-strings.sh` after command-line builds. Interpolating a `String` constant into a
  `Text` literal makes the key `"… %@ …"`, which is what we want for brand names.
- macOS has no third-party Dynamic Type: Apple DTS (developer forums thread 818858, March 2026)
  says Dynamic Type is an iOS/iPadOS/tvOS/visionOS/watchOS feature, and the Accessibility
  "Text size" slider only reaches Apple's listed apps. "Respect system scaling" therefore means
  **use text styles**, which follow system font changes, optical sizing, and anything Apple
  exposes later. Nothing reads the slider.

## Approaches

### Anti-drift mechanism (picked: vocabulary file + lint rule)

- **A. Vocabulary file + SwiftLint custom rule (picked).** `Terms.swift` holds the brand and
  path terms; a `drifting_term` rule with `match_kinds: [string]` rejects known variants inside
  string literals in `App/`, `Views/`, `Models/`, `Stores/`, `Runner/`, `Utilities/`. Same shape
  as `ColorRoles` + `raw_colour`, so the team already knows it. Catches regressions at lint time.
- B. Unit test that scans `Localizable.xcstrings` for variants. Catches only extracted strings;
  misses `String` messages that never reach the catalog, and runs later than lint.
- C. Glossary only. That is what exists now, and the drift grew from it.

### App icon (picked: A, vector layers)

- **A. Hand-written `.icon` with vector SVG layers (picked).** Background as the icon's
  gradient fill, foreground layers drawn from the current art; the system supplies glass,
  specular and shadow. Rendered and checked with Xcode's `ictool`. Flatter than today's
  photographic lens, by design. User: "we'll see how A goes, can always revert."
- B. Current PNG cut into bitmap layers. Keeps the baked lighting the audit flags; system
  lighting then doubles it.
- C. Single-PNG `.icon`. Satisfies the format and nothing else.

## Design

Commit order in one PR (`hig-b14b`), one commit per area, icon last.

### 1. Vocabulary (W8-13) and capitalisation (W8-14)

**Canonical terms** (added to `GLOSSARY.md` in a new "Words in the UI" section, each with
`_Avoid_`):

| Term | Avoid |
|---|---|
| Hugging Face | HuggingFace, HF (in UI text; "HF token" becomes "Hugging Face token") |
| FLUX.3 (and FLUX.3 Klein, matching BFL's naming and `ModelGuide`) | FLUX 3 |
| image-to-image (prose); the control keeps its existing label | img2img, img-2-img, Img2Img in UI text |
| Settings ▸ Pane ▸ Section | →, ›, > as a Settings path separator |
| Retry (a failed or cancelled job or request, any surface) | Try Again, Re-queue |
| Show in Finder | Reveal in Finder, Reveal |

"image-to-image" vs the existing `Source image` glossary entry: the input is still a source
image; "image-to-image" names the mode. Menu items read "Use as Image-to-Image Source" in
title case (W8-14 rule below).

**`Views/Shared/Terms.swift`** (`nonisolated enum Terms`):

- `static let huggingFace = "Hugging Face"`, `static let flux3 = "FLUX.3"`: brand names, not
  translated, interpolated into localized literals: `Text("Set your \(Terms.huggingFace) token…")`.
- `SettingsPath`: builds "Settings ▸ Advanced" and deeper paths from pane names. Pane names come
  from the same source the Settings tabs use (so renaming a tab renames every reference), each
  localized; the separator " ▸ " lives only here. Builder decides whether it is a function
  (`SettingsPath.text(.advanced)`) or static members; it must work both in `Text` literals
  and in `String(localized:)` messages (`Toolchain.swift`, `JobRunner.swift`,
  `GemmaChatRunner.swift` build `String` errors).

**`drifting_term` rule** in `.swiftlint.yml`, `severity: error`, `match_kinds: [string]`,
included over the six source folders, excluding `Terms.swift` and `Tests/`. Regex covers:
`HuggingFace`, `\bHF\b`, `FLUX 3`, `img-2-img`, `\bimg2img\b|\bImg2Img\b` (string literals
only, so identifiers are untouched — check that `match_kinds` excludes interpolated
identifiers inside literals), `Reveal in Finder`, `Re-queue`, `Try Again`,
`Settings (→|›|>)`. Message points to GLOSSARY.md › Words in the UI. Before enabling, confirm
every remaining hit is either fixed or a non-UI string (a log line, a CLI argument), and give
the non-UI ones a `// swiftlint:disable:next drifting_term` with a reason. If the rule fires
on string *keys* that are on disk, those keep their spelling with a disable comment.

**Capitalisation rule set** (W8-14), written into AGENTS.md beside the Colours section as a
short "Words" section:

- Title case: buttons, menu items, tabs, section headers, window and sheet titles,
  empty-state titles.
- Sentence case: form labels, toggles' labels, descriptions, footers, help text.
- A button or menu item that opens a sheet, window or panel ends in "…" ("Edit…").
- Buttons start with a verb.

One pass over the W8-14 list and anything the pass finds beside it. Not lintable reliably;
the AGENTS.md rule is the guard.

### 2. Symbols (W8-09) and right to left (W8-19)

**Symbol map** in AGENTS.md (beside Icon buttons) and as constants in
`Views/Shared/Symbols.swift` (`nonisolated enum Symbol { static let delete = "trash" … }`):

| Concept | Symbol |
|---|---|
| Delete (moves to Trash, removes for good) | `trash` |
| Remove from a list (LoRA from stack, item from a set) | `minus.circle` |
| Clear a field | `xmark.circle.fill` |
| Close an overlay or panel | `xmark` |
| Cancel a running job | `stop.circle` (builder: check what Stop already uses and match it) |
| Failed check / error | the `StatusRole.error` glyph from `ColorRoles.swift` |
| Retry, re-queue | `arrow.clockwise` |
| Reset to default | `arrow.uturn.backward` |
| Settings | `gearshape` |
| Generate | `wand.and.stars` |
| Support | `heart` (decorative hero may be `heart.fill`) |
| Copy / Paste | `document.on.document` / `document.on.clipboard` |
| Previous / next | `chevron.backward` / `chevron.forward` |
| Sequence arrow | `arrow.forward` |

Call sites switch to the constants for the mapped concepts. The 17 `xmark.circle.fill` uses
are classified one by one into clear / close / cancel / remove / failed.

**`legacy_symbol` lint rule** (widened after the CodeRabbit review: it also rejects every mapped glyph and its variants, such as `"trash.fill"`, outside `Symbols.swift`): rejects `"doc.on.doc"`, `"doc.on.clipboard"`, `"gear"`
(exact), `"chevron.left"`, `"chevron.right"`, `"arrow.right"`, `"arrow.left"` (exact names,
so `arrow.left.arrow.right` passes) in `App/` and `Views/`. Full map adherence isn't lintable;
the constants file is the guard.

**Right to left:** `chevron.backward/forward` in `FullSizeImageView`, `CompareView` and
`PreviewPaneView`; `arrow.forward` in `BBoxEditorView+Subviews.swift:129` (subviews file, not
the excluded canvas). The ← / → key handlers in the viewer, Compare and gallery map through
`layoutDirection` (← means previous in LTR, next in RTL). The keyboard-shortcut help text
keeps the literal arrow glyphs (they name physical keys).

### 3. Numbers (W8-08) and units (W8-17)

- Numbers use SF Pro with `.monospacedDigit()`. The 12 `design: .monospaced` sites split:
  numbers (`StepsSeedRow`, `DimensionSliderRow`, `GenerationEstimateView`, `PidDecodeToggleView`,
  `Flux3LayoutElementCard`, `Flux3CreateForm` if numeric) move to `.monospacedDigit()`; code,
  logs, JSON, hex and paths (`NotepadView`, `ErrorBox`, `FailedJobView`, `ColorPaletteEditor`)
  keep SF Mono. Re-measure the steps + seed row after the change (SF Pro digits are narrower,
  so it should shrink, not grow).
- Disk sizes: `bytes.formatted(.byteCount(style: .file))` (decimal, matching Finder) at
  `ModelManagerFooter.swift:17` and every other disk-size label the builder finds
  (`ModelManagerToolDetailView`, `DownloadElapsedText`, `ModelDownloadStatusRow`). RAM keeps GiB
  labelled "GB" (`RAMFit.swift`, `SettingsView.swift:434`, residency floor): that matches
  Apple's memory marketing and is correct as is.
- Durations: `Duration.seconds(n).formatted(.time(pattern: .minuteSecond))` or `.units(…)`
  in place of hand-built "1m 05s" (`DownloadElapsedText`, `ModelDownloadStatusRow`,
  `ImageMetadataInfo`). The builder picks the style per site; elapsed timers keep a fixed
  width (tabular digits).
- Decimals: `String(format: "%.1f")` in Views (15 left) become
  `.formatted(.number.precision(.fractionLength(1)))`. Format strings outside Views that build
  CLI arguments keep `String(format:)` with a POSIX locale: a CLI argument must never get a
  decimal comma. The builder checks each one.

### 4. Text size (W7-15)

Rules (into AGENTS.md as a short "Type" section):

- Use text styles (`.body`, `.callout`, `.caption`, `.caption2` …) everywhere. They are what
  follow system font changes on macOS.
- `.caption2` (10pt) is the floor. Nothing smaller.
- `.system(size:)` only for decorative hero glyphs (the 44pt page glyphs in
  `ModelsFolderStepView`, `OutputDirectoryPromptView`, `SupportView`) and media chrome sized to
  its hit target (`FullSizeImageView`'s nav arrows, 44pt). Each keeps its fixed size with a
  disable comment that says why.
- Changes: gallery stars 7pt → `.caption2` (check they still fit the thumbnail badge);
  style chips 8–9pt → `.caption2` (measure the chip row in the 305pt budget);
  `PromptTemplatePickerView` 16/18pt glyphs → text styles (`.title3`/`.title2` or `.body`
  with `imageScale`); `PreviewPaneView` 15pt chevrons → `.body.weight(.semibold)`;
  `IdeogramElementCard` 10pt rounded → `.caption2.weight(.bold)`, keeping `design: .rounded` via
  `Font.system(.caption2, design: .rounded)`.
- **`fixed_font_size` lint rule**: rejects `\.system\(size:` (and, after the CodeRabbit review, `.custom(_:size:)` and a literal `NSFont` size) in `App/` and `Views/`, excluding
  the two B16 canvas files. The allowed hero sites carry `// swiftlint:disable:next
  fixed_font_size` with a reason.
- No `dynamicTypeSize` caps: they have no effect on macOS today and would be dead code.

### 5. Template thumbnails (W8-11)

Each of the 20 `template_images/*` imagesets becomes 1x (128px) + 2x (256px), generated from
the existing 256px PNG with `sips -Z 128`; the @3x slots and duplicate files go. Verify the
thumbnails' display size in the template picker is 128pt or less (if it is larger, use a
single-scale 256px "universal" image instead and say so in the PR). Check the PNGs' SHA-1s
before deleting so no unique art is lost.

### 6. App icon (W8-10), last commit

- New `App/AppIcon.icon` (bundle: `icon.json` + `Assets/*.svg`), replacing
  `App/Assets.xcassets/AppIcon.appiconset/`. `project.yml`: add the `.icon` to the target's
  sources and set `ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon` as Xcode 26 expects for an
  Icon Composer file; run `xcodegen generate`, commit the `.pbxproj` change with it.
- Art, based on the current icon (`icon_512x512.png`):
  - Fill: a vertical gradient in deep plum (the current background, ~#2a0f2e → #12060f),
    in `fill-specializations`, with a dark-appearance variant.
  - Layer 1 "ring": the lilac lens ring (~#b89ad4) as a flat annulus; the knurled edge as a
    fine tick pattern on its outer rim, or dropped if it shimmers at 16px.
  - Layer 2 "glass": the dark barrel and the glass sphere, flat fills, glass enabled so the
    system adds the highlight the PNG baked in.
  - Layer 3 "mesh": the purple wireframe as vector lines and nodes, thick enough to survive
    32px; may be simplified (fewer nodes) for legibility.
  - No baked shadows, highlights, bevels or gradients inside the layers.
  - Tinted and clear appearances: provide a mono specialisation (or rely on the system's
    layer-based tinting if the layers read well, verified by render).
- Verify with `ictool` renders at 1024, 128, 32 and 16px in light, dark, tinted and clear,
  and put them in the PR body. Remove the old appiconset (including the unnamed
  `image_1780390981_3529870916.png`).
- The user reviews it and may revert this commit alone.

## Verification

- Lint gate (both commands), clean build with zero warnings, full test run.
- `scripts/sync-strings.sh` after the build; the catalog diff holds only reworded strings.
- Width probes (`NSHostingController(rootView:).sizeThatFits`) on the steps + seed row, the
  dimension header and the style chip row before and after.
- Each new lint rule: show it fails on a planted violation, then passes on the tree.
- Hand checks for the user (PR body, ticks): viewer and Compare arrows; gallery stars legible;
  template picker thumbnails sharp on a 1x and 2x display; Models window sizes match Finder;
  the icon in the Dock, Finder and in dark, tinted and clear Dock styles.
- Audit doc: mark each row "Fixed in #NNN", update the summary's open-after note and the
  batches table, as #177 did.

## Settled after the builder check (designer's calls)

- **Settings pane names:** `SettingsView.SettingsTab`'s raw values are on disk
  (`@AppStorage("settingsTab")`), so they stay; the tab enum gains a localized `title`, and
  both the tab bar and `SettingsPath` read it.
- **Retry covers cancelled jobs too:** the queue's restart button (`QueueDrawerView.swift:223-231`)
  shows for cancelled and failed jobs; it becomes "Retry" for both. Glossary: Retry runs a failed
  or cancelled job or request again.
- **Image-to-image control** keeps its label "Image Input"; only prose and menu items change.
- **Thumbnails** display at 48pt (`PromptTemplatePickerView.swift:202`), so 1x 128px + 2x 256px
  is ample; no single-scale fallback.
- **`drifting_term` hits** in translator `comment:` strings and log lines are fixed where the
  text is the user's to read, otherwise disabled with a reason.
- **Catalog download sizes** (`ModelSelection.swift:112`, `"\(Int) GB"`): check whether the
  catalog numbers are GB or GiB; if they come from byte counts, use `.byteCount(style: .file)`.
- The icon serves both flavours (one target; `ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon` is
  already set).

## Left to the builder

- `SettingsPath`'s exact API shape, and whether `Symbol` constants are a enum of strings or a
  `Label`/`Image` helper.
- Which formatted style suits each duration and decimal site.
- Classifying the 17 `xmark.circle.fill` sites.
- Fine art decisions inside the icon (exact hues, knurl or no knurl, mesh density), within the
  layer plan above.
