# B14b: Type, Symbols, Icon and Wording — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Close HIG-W8-08, -09, -10, -11, -13, -14, -17, -19 and HIG-W7-15, each held by one source of truth and, where it can be, a lint rule that stops the drift coming back.

**Architecture:** Three small vocabulary files (`Terms.swift`, `Symbols.swift`, `ArrowStep.swift`) plus three SwiftLint custom rules (`drifting_term`, `legacy_symbol`, `fixed_font_size`), shaped like B14a's `ColorRoles.swift` + `raw_colour`. Sweeps move call sites onto them. Assets: thumbnails re-cut to 1x/2x; the app icon becomes an Icon Composer `.icon` with SVG layers, last commit.

**Tech Stack:** SwiftUI (macOS 26, Swift 6, default MainActor), Swift Testing, SwiftLint 0.65.1 custom rules, XcodeGen, `actool`, Icon Composer format.

**Spec:** `docs/superpowers/specs/2026-12-19-b14b-type-symbols-icon-wording-design.md` — read it with this plan; it holds the term table, symbol map and type rules this plan implements.

## Global Constraints

- Branch `hig-b14b`; one commit per task; the icon is the last commit (the user may revert it alone).
- Lint gate before every commit, exactly: `swiftformat --lint --config .swiftformat .` and `swiftlint lint --config .swiftlint.yml --baseline .swiftlint-baseline.json --strict`. No baseline additions.
- Only user-visible strings change. Never rename model IDs, repo names, file names, sidecar keys, UserDefaults/`@AppStorage` keys or values, NDJSON fields, CLI flags, or Swift identifiers.
- Every new or reworded UI string goes through the String Catalog as one literal (AGENTS.md › Localization); run `scripts/sync-strings.sh` after command-line builds.
- Brand terms are interpolated `String` constants, never translated.
- `.caption2` (10pt) is the font floor. No `dynamicTypeSize` caps (no effect on macOS).
- Params rows inside a section container stay within **305pt** (321pt outside).
- BBox canvas files (`BBoxEditorView+Canvas.swift`, `BBoxGeometry.swift`) are B16's: excluded from every new rule, not edited.
- Builds: `xcodebuild -project "MLXBits Image Studio.xcodeproj" -scheme "MLXBits Image Studio" -configuration Debug build` and `… test`. Zero warnings.

## Review Focus

1. **A lint rule firing on a string that is on disk or goes to a CLI** (`HF_TOKEN`, an `hf` repo path, a `@AppStorage` value): it must keep its spelling with a `swiftlint:disable:next` and a reason, never be "fixed". Task 1 Step 7 and Task 3 Step 6 audit every hit before enabling.
2. **The Settings tab's on-disk value changing** when it gains a title: `@AppStorage("settingsTab")` would reset every user's last tab. Pinned by `settingsTabRawValuesAreOnDisk` (Task 1).
3. **A decimal comma reaching the CLI or the clipboard metadata** after `String(format:)` becomes `.formatted`: on-screen text, accessibility values and copied metadata follow the locale; strings built for `buildArgs` and sidecars keep POSIX formatting. Task 4 Step 4 lists which sites stay. (Amended after the final review: copied metadata was first kept POSIX, which mixed "0,26" with "3.50" in one copy.)
4. **A row overflowing the 305pt budget** after font changes (style chips, steps + seed, dimension header): the panel clips every label's leading edge. Task 5 Step 5 probes them.
5. **Arrow keys under right-to-left**: ← must mean previous in LTR and next in RTL in the viewer and Compare. Pinned by `ArrowStepTests` (Task 3).

---

### Task 1: Vocabulary — `Terms`, `SettingsPath`, glossary, sweep, `drifting_term`

**Files:**
- Create: `Views/Shared/Terms.swift`
- Create: `Tests/TermsTests.swift`
- Modify: `Views/Settings/SettingsView.swift:8-16` (`SettingsTab`: add `nonisolated`, a `title: String`, and use it in the four `.tabItem` labels at `:46-59`)
- Modify: `GLOSSARY.md` (new section "Words in the UI")
- Modify: `.swiftlint.yml` (new `drifting_term` custom rule beside `raw_colour`, `:135`)
- Modify: `AGENTS.md` (new short "Words" section after "Colours": the term table's canonical column, pointing to GLOSSARY.md and `Terms.swift`)
- Modify: every UI string the sweep finds (start from the spec's W8-13 list; known: `Runner/JobRunner.swift:461`, `Utilities/Toolchain.swift:17`, `Utilities/GemmaChatRunner.swift:9`, `Views/Ideogram4/Ideogram4ParamsPanelView.swift:211`, `Views/ParamsPanel/LoraLibraryPicker.swift:70,232`, `Views/ParamsPanel/ParamsPanelView.swift` FLUX 3/img2img strings, `Views/Settings/ModelDefaultsView.swift` "FLUX 3", `Views/Settings/ModelDefaultsView+FluxForm.swift`, `Runner/FluxJobRunner.swift:488-490`, `Models/SourceImageInput.swift`, `Stores/ParamsPanelState.swift`, `Stores/PromptImageForm.swift`, `Views/Shared/Img2ImgInputView.swift`, `Views/Queue/QueueDrawerView.swift:230-231`, `Views/Support/TipJarSection.swift:26,33`, `Views/Shared/AboutView.swift:96`, "Reveal" sites)

**Interfaces:**
- Produces:
  - `nonisolated enum Terms { static let huggingFace: String  /* "Hugging Face" */; static let flux3: String /* "FLUX.3" */ }`
  - `nonisolated enum SettingsPath { static func text(_ tab: SettingsView.SettingsTab, _ sections: String...) -> String }` — joins `"Settings"`, `tab.title`, then each section with `" ▸ "`. "Settings" is `String(localized: "Settings", comment: "First step of a Settings path, as in Settings ▸ Advanced")`. Callers pass already-localized section names (`String(localized: "Python")`).
  - `SettingsView.SettingsTab.title: String` — localized: "Generation", "Models", "LoRAs", "Advanced". Raw values unchanged.

- [ ] **Step 1: Write the failing tests** in `Tests/TermsTests.swift`

```swift
@Test func settingsPathJoinsTabAndSections() {
    #expect(SettingsPath.text(.advanced) == "Settings ▸ Advanced")
    #expect(SettingsPath.text(.models, "Ideogram 4") == "Settings ▸ Models ▸ Ideogram 4")
}
@Test func settingsTabRawValuesAreOnDisk() {
    #expect(SettingsView.SettingsTab.allCases.map(\.rawValue) == ["Generation", "Models", "LoRAs", "Advanced"])
}
@Test func brandTerms() {
    #expect(Terms.huggingFace == "Hugging Face")
    #expect(Terms.flux3 == "FLUX.3")
}
```

- [ ] **Step 2: Run, expect FAIL** (`Terms`/`SettingsPath`/`title` undefined): `xcodebuild … test -only-testing:"MLXBits Image StudioTests/TermsTests"` (check the test target's name in `project.yml`).

- [ ] **Step 3: Implement `Terms.swift`, `SettingsPath`, and `SettingsTab.title`** as in Interfaces. The tab bar's `Label`s read `tab.title`.

- [ ] **Step 4: Run, expect PASS.**

- [ ] **Step 5: Add "Words in the UI" to `GLOSSARY.md`** with the spec's term table (Hugging Face, FLUX.3, image-to-image, Settings ▸ Pane ▸ Section, Retry — failed or cancelled job or request, Show in Finder), each with `_Avoid_`, in the file's existing entry format.

- [ ] **Step 6: Sweep.** Every user-visible variant becomes the canonical term: brand names and Settings paths via `Terms` / `SettingsPath` interpolation; "Retry" replaces "Try Again" and "Re-queue" (button, help "Run this job again", accessibility label "Retry job"); "Show in Finder" replaces "Reveal…"; "image-to-image" in prose, "Use as Image-to-Image Source" in menu items (`Models/SourceImageInput.swift`); "Hugging Face token" for "HF token". The image input control keeps its label "Image Input".

- [ ] **Step 7: Add `drifting_term`** to `.swiftlint.yml`:

```yaml
  drifting_term:
    name: "Drifting term"
    regex: 'HuggingFace|\bHF\b|FLUX 3|img-2-img|\b(img2img|Img2Img)\b|Reveal in Finder|Re-queue|Try Again|Settings (→|›|>)'
    match_kinds: [string]
    included: ["App/.*\\.swift", "Views/.*\\.swift", "Models/.*\\.swift", "Stores/.*\\.swift", "Runner/.*\\.swift", "Utilities/.*\\.swift"]
    excluded: ["Views/Shared/Terms\\.swift"]
    message: "Use the word in GLOSSARY.md › Words in the UI (Terms.swift for brand names and Settings paths)."
    severity: error
```

  Run swiftlint. Each remaining hit is either a user-visible string (fix it) or a non-UI string (log line, translator `comment:`, CLI argument, on-disk key): give those `// swiftlint:disable:next drifting_term` with a one-clause reason.

- [ ] **Step 8: Prove the rule:** add `let x = "HuggingFace"` to any App file, run swiftlint, expect one `drifting_term` error; remove it; run again, expect clean.

- [ ] **Step 9: Add the "Words" section to AGENTS.md**, then the lint gate, build, `scripts/sync-strings.sh`, full test run.

- [ ] **Step 10: Commit** — `git commit -m "HIG B14b: one vocabulary — Terms, Settings paths, glossary words, drifting_term rule (HIG-W8-13)"`

### Task 2: Capitalisation, ellipses and button labels (W8-14)

**Files:**
- Modify: `AGENTS.md` (add the rule set to the "Words" section from Task 1)
- Modify: the W8-14 sites, re-grepped: `Views/Settings/SettingsView.swift` labels and headers, `Views/Settings/ModelDefaultsView+Ideogram4Form.swift`, `ModelDefaultsView+Fields.swift`, `ModelDefaultsView+SeedVR2Form.swift`, `Views/ModelManager/ModelManagerToolDetailView.swift:38`, `Views/Settings/LoraLibraryEditorView.swift` ("Edit" ×2 → "Edit…", "Empty stack", "From current default LoRAs"), `Views/Gallery/GenerationGalleryView.swift` empty states, `Views/Profiles/ProfileSwitchingView.swift:26`, `Views/PreviewPane/PreviewPaneView.swift` "Ready to generate"

**Interfaces:** none.

- [ ] **Step 1: Write the rule set into AGENTS.md › Words:** Title case for buttons, menu items, tabs, section headers, window and sheet titles, empty-state titles. Sentence case for form labels, toggle labels, descriptions, footers, help text. "…" on a button or menu item that opens a sheet, window or panel. Buttons start with a verb.
- [ ] **Step 2: Apply it** to the listed sites and anything the pass finds beside them in the same files (form labels → sentence case: "Batch size shortcut", "Default preset", "Keep model warm" stays a header → title case; empty states → "No Images Yet", "Profiles Unavailable", "Ready to Generate"; buttons → "Remove SeedVR2 Weights", "Empty Stack", "From Current Default LoRAs", "Edit…").
- [ ] **Step 3: Lint gate, build, `scripts/sync-strings.sh`, tests.** Expected: catalog diff holds only the renamed keys.
- [ ] **Step 4: Commit** — `"HIG B14b: title case for buttons and headers, sentence case for labels, Edit… (HIG-W8-14)"`

### Task 3: Symbols and right to left (W8-09, W8-19)

**Files:**
- Create: `Views/Shared/Symbols.swift`
- Create: `Utilities/ArrowStep.swift`, `Tests/ArrowStepTests.swift`
- Modify: the 18 `xmark.circle.fill` sites (list in the spec's recon; classify each), `"doc.on.doc"` / `"doc.on.clipboard"` (×3 each), `"gear"`, `"arrow.counterclockwise"`, `wand.and.sparkles` if present, heart variants (`Views/Support/`), `Views/Settings/LoraLibraryEditorView.swift:139,402` (`minus.circle` for remove)
- Modify: `Views/PreviewPane/FullSizeImageView.swift:108,113,300-305`, `Views/PreviewPane/CompareView.swift:134,141,349-356`, `Views/PreviewPane/PreviewPaneView.swift:208,221`, `Views/Shared/BBox/BBoxEditorView+Subviews.swift:129`
- Modify: `.swiftlint.yml` (`legacy_symbol`), `AGENTS.md` (symbol map table under "Icon buttons and hit targets")

**Interfaces:**
- Produces:
  - `nonisolated enum Symbol` with `static let` names: `delete = "trash"`, `remove = "minus.circle"`, `clear = "xmark.circle.fill"`, `close = "xmark"`, `cancelJob = "stop.circle"` (matches the queue's Stop glyph family, `QueueDrawerView.swift:298`), `retry = "arrow.clockwise"`, `reset = "arrow.uturn.backward"`, `settings = "gearshape"`, `generate = "wand.and.stars"`, `support = "heart"`, `copy = "document.on.document"`, `paste = "document.on.clipboard"`, `previous = "chevron.backward"`, `next = "chevron.forward"`, `sequence = "arrow.forward"`. A failed check uses `StatusRole.error`'s glyph, not a `Symbol`.
  - `nonisolated enum ArrowStep { static func step(keyCode: UInt16, layoutDirection: LayoutDirection) -> Int? }` — `-1` previous, `+1` next, `nil` for any other key.

- [ ] **Step 1: Write the failing tests** in `Tests/ArrowStepTests.swift`

```swift
@Test func leftToRight() {
    #expect(ArrowStep.step(keyCode: 123, layoutDirection: .leftToRight) == -1)
    #expect(ArrowStep.step(keyCode: 124, layoutDirection: .leftToRight) == 1)
}
@Test func rightToLeftFlips() {
    #expect(ArrowStep.step(keyCode: 123, layoutDirection: .rightToLeft) == 1)
    #expect(ArrowStep.step(keyCode: 124, layoutDirection: .rightToLeft) == -1)
}
@Test func otherKeysAreNil() {
    #expect(ArrowStep.step(keyCode: 126, layoutDirection: .leftToRight) == nil)
}
```

- [ ] **Step 2: Run, expect FAIL** (undefined).
- [ ] **Step 3: Implement `ArrowStep.step`.**
- [ ] **Step 4: Run, expect PASS.**
- [ ] **Step 5: Wire it.** The viewer and Compare key monitors replace their `case 123` / `case 124` with `ArrowStep.step(keyCode:layoutDirection:)`, reading `@Environment(\.layoutDirection)`. The gallery grid's arrows (`GalleryCollectionView.swift:275-277,356`) move by screen position and stay as they are. Prev/next buttons and the preview pane's chevrons use `Symbol.previous` / `Symbol.next`; the BBox sequence arrow uses `Symbol.sequence`. The viewer's shortcut help text keeps its ←/→ glyphs (they name keys).
- [ ] **Step 6: Symbol sweep.** Add `Symbols.swift`; every site of a mapped concept uses its constant. Classify each `xmark.circle.fill`: clearing a field (`PathField`, `FolderComboBox`, `Img2ImgInputView`, `ModelDefaultsView+Fields`) → `Symbol.clear`; closing an overlay (`FullSizeImageView:80`, `CompareView:105`, `PreviewPaneView:190`, `ContentView:1036` — check) → `Symbol.close`; removing from a list (`LoraRowView`, `LoraLibraryEditorView`, `EditImageListView`, `Flux3LayoutElementCard`, `IdeogramElementCard`, `ColorPaletteEditor`, `PromptTemplatePickerView:436` — check each) → `Symbol.remove`; cancelling a job (`QueueDrawerView:214`) → `Symbol.cancelJob`. `CullControls.swift:25` is the reject flag's on/off glyph, not a remove: leave it.
- [ ] **Step 7: Add `legacy_symbol`:**

```yaml
  legacy_symbol:
    name: "Legacy or fixed-direction symbol"
    regex: '"(doc\.on\.doc|doc\.on\.clipboard|gear|chevron\.left|chevron\.right|arrow\.left|arrow\.right)"'
    included: ["App/.*\\.swift", "Views/.*\\.swift"]
    excluded: ["Views/Shared/BBox/BBoxEditorView\\+Canvas\\.swift", "Views/Shared/BBox/BBoxGeometry\\.swift"]
    message: "Use Symbols.swift (AGENTS.md › Icon buttons › symbol map); direction symbols must flip (backward/forward)."
    severity: error
```

  Prove it with a planted `"gear"`, then remove the plant.
- [ ] **Step 8: Add the symbol map to AGENTS.md**; lint gate, build, tests.
- [ ] **Step 9: Commit** — `"HIG B14b: one symbol per concept, flipping arrows, legacy_symbol rule (HIG-W8-09, HIG-W8-19)"`

### Task 4: Numbers and units (W8-08, W8-17)

**Files:**
- Modify: `Views/Shared/StepsSeedRow.swift:29,69`, `Views/Shared/DimensionSliderRow.swift:49`, `Views/ParamsPanel/GenerationEstimateView.swift:27,62`, `Views/ParamsPanel/PidDecodeToggleView.swift:44,96,146,158`, `Views/ParamsPanel/Flux3LayoutElementCard.swift:110`, `Views/ParamsPanel/Flux3CreateForm.swift:43` (only if the field is numeric)
- Modify: `Views/ModelManager/ModelManagerFooter.swift:17`, `Views/Shared/ImageMetadataInfo.swift:27,229,257,312,353-357`, `Views/Shared/ImageMetadataPanel.swift:133`, `Views/Shared/Img2ImgInputView.swift:130`, `Views/Shared/PanelSections.swift:114`, `Views/Settings/ModelDefaultsView.swift:201`
- Test: `Tests/ImageMetadataInfoElapsedTests.swift` (create, or add to an existing ImageMetadataInfo test file if one exists)

**Interfaces:**
- Produces: `ImageMetadataInfo.elapsed(from: Date?, to: Date?, locale: Locale = .current) -> String?` (adds `locale`; existing callers unchanged).

- [ ] **Step 1: Write the failing test**

```swift
@Test func elapsedUsesDurationUnits() {
    let start = Date(timeIntervalSince1970: 0)
    let en = Locale(identifier: "en_US")
    #expect(ImageMetadataInfo.elapsed(from: start, to: start + 65, locale: en) == "1m 5s")
    #expect(ImageMetadataInfo.elapsed(from: start, to: start + 45, locale: en) == "45s")
    #expect(ImageMetadataInfo.elapsed(from: nil, to: start, locale: en) == nil)
}
```

- [ ] **Step 2: Run, expect FAIL** (no `locale:` parameter).
- [ ] **Step 3: Implement** with `Duration.seconds(secs).formatted(.units(allowed: [.minutes, .seconds], width: .narrow).locale(locale))`. If the formatter's en_US narrow output differs in spacing from the test's strings, match the test to the formatter (the formatter is the authority) and say so in the commit body.
- [ ] **Step 4: Run, expect PASS.** Then apply the remaining changes:
  - Numbers in SF Mono → `.monospacedDigit()` on the text style (e.g. `.font(.body.monospacedDigit())`). Code, logs, JSON, hex and paths keep `design: .monospaced` (`NotepadView`, `ErrorBox`, `FailedJobView`, `ColorPaletteEditor`).
  - `ModelManagerFooter:17` → `Text("\(bytes.formatted(.byteCount(style: .file))) on disk")`.
  - On-screen and accessibility decimals (`GenerationEstimateView:27`, `PidDecodeToggleView:44,158`, `ImageMetadataInfo:27,229,257,312`, `ImageMetadataPanel:133`, `Img2ImgInputView:130` → `.formatted(.percent…)`, `PanelSections:114`, `ModelDefaultsView:201`) → `.formatted(.number.precision(.fractionLength(n)))` with the same `n` as today.
  - **Stay as `String(format:)`:** `ColorPaletteEditor.swift:184` (hex), and anything that reaches `buildArgs` or a sidecar — check `PidDecodeToggleView:44`'s callers before changing it. Copied metadata (`ImageMetadataPanel.swift:183,274`) follows the locale through `DisplayNumber` (amended after the final review).
  - Catalog download and RAM sizes (`ModelSelection.swift:112`, `QuantRowView.swift:32-39`) are approximate GB estimates from the catalog, not byte counts: they stay.
- [ ] **Step 5: Lint gate, build, `scripts/sync-strings.sh`, tests.**
- [ ] **Step 6: Commit** — `"HIG B14b: SF Pro tabular digits for numbers, Finder-matching sizes, locale-aware decimals and durations (HIG-W8-08, HIG-W8-17)"`

### Task 5: Text size floor and text styles (W7-15)

**Files:**
- Modify: `Views/Gallery/GalleryCollectionView.swift:96`, `Views/ParamsPanel/StyleChips.swift:17,40,60`, `Views/ParamsPanel/PromptTemplatePickerView.swift:166,208`, `Views/PreviewPane/PreviewPaneView.swift:209,222`, `Views/Ideogram4/IdeogramElementCard.swift:114`
- Modify (disable comments only): `Views/Support/SupportView.swift:14`, `Views/Settings/ModelsFolderStepView.swift:17`, `Views/Settings/OutputDirectoryPromptView.swift:31`, `Views/PreviewPane/FullSizeImageView.swift:221`
- Modify: `.swiftlint.yml` (`fixed_font_size`), `AGENTS.md` (new "Type" section after "Words")

**Interfaces:** none.

- [ ] **Step 1: Measure first.** Write a throwaway probe (scratchpad, not committed) that hosts the style chip row, `StepsSeedRow` and the dimension picker header in `NSHostingController(rootView:).sizeThatFits(in:)` and prints their widths. Record the numbers (expected today: header 300, steps + seed 301).
- [ ] **Step 2: Change fonts:** stars 7pt → `.caption2`; style chips 9pt → `.caption2`, 8pt semibold → `.caption2.weight(.semibold)`; template picker 16/18pt glyphs → `.title3` / `.title2`; preview chevrons → `.body.weight(.semibold)`; element card → `.system(.caption2, design: .rounded, weight: .bold)`.
- [ ] **Step 3: Add `fixed_font_size`:**

```yaml
  fixed_font_size:
    name: "Fixed font size"
    regex: '\.system\(size:'
    included: ["App/.*\\.swift", "Views/.*\\.swift"]
    excluded: ["Views/Shared/BBox/BBoxEditorView\\+Canvas\\.swift"]
    message: "Use a text style; .caption2 is the floor (AGENTS.md › Type)."
    severity: error
```

  The four hero/media sites get `// swiftlint:disable:next fixed_font_size` with the reason ("44pt hero glyph", "media chrome sized to its 44pt target"). Prove the rule with a plant.
- [ ] **Step 4: Write AGENTS.md › Type:** text styles everywhere (they follow system font changes; macOS has no third-party Dynamic Type, so nothing reads the Accessibility slider), `.caption2` floor, `.system(size:)` only for hero glyphs and media chrome with a disable comment, no `dynamicTypeSize` caps, numbers in `.monospacedDigit()`.
- [ ] **Step 5: Re-run the probe.** Expected: every row ≤ 305pt. If the chip row grows past it, reduce the chip's horizontal padding (not the font) and re-measure. Check the gallery stars still fit the thumbnail badge at the smallest grid size.
- [ ] **Step 6: Lint gate, build, tests.**
- [ ] **Step 7: Commit** — `"HIG B14b: 10pt floor, text styles over fixed sizes, fixed_font_size rule (HIG-W7-15)"`

### Task 6: Template thumbnails (W8-11)

**Files:**
- Modify: all 20 `App/Assets.xcassets/template_images/**/*.imageset/` (their `Contents.json` and PNGs)

**Interfaces:** none.

- [ ] **Step 1: Check for unique art.** `shasum` every PNG under `template_images`; group by imageset. Expected: within each set, every file has the same hash (or the @2x is the largest). If a set holds distinct images, stop and report it.
- [ ] **Step 2: Re-cut each set** (scripted in the scratchpad): keep the 256px file as `<name>@2x.png`, write `<name>.png` with `sips -Z 128`, delete every other PNG (including `@3x` and `… 1.png` / `… 2.png` duplicates), and write `Contents.json` with exactly a 1x and a 2x entry.
- [ ] **Step 3: Verify:** every imageset has 2 PNGs at 128 and 256px (`sips -g pixelWidth`); build succeeds with no asset-catalog warnings.
- [ ] **Step 4: Commit** — `"HIG B14b: template thumbnails at real 1x and 2x, no @3x (HIG-W8-11)"`

### Task 7: Audit doc and final verification

**Files:**
- Modify: `docs/audits/2026-12-hig-audit.md` (the nine rows get "**Fixed in #NNN**" prefixes; the batches table marks B14b done; the summary's open-after paragraph updates to B15–B17; the B14b/B17 decisions row records "no text-size setting, 10pt floor, text styles", decided 2026-12-19)

- [ ] **Step 1: Update the audit doc** as #177 did for B14a (use the PR number once the PR exists; until then write `#TBD` and fix it after `gh pr create`).
- [ ] **Step 2: Full verification:** lint gate, clean build (zero warnings), full test run, `scripts/sync-strings.sh` leaves no diff.
- [ ] **Step 3: Commit** — `"docs: mark B14b's findings fixed in the HIG audit"`

### Task 8: App icon (W8-10) — last commit

**Files:**
- Create: `App/AppIcon.icon/icon.json`, `App/AppIcon.icon/Assets/ring.svg`, `glass.svg`, `mesh.svg`
- Delete: `App/Assets.xcassets/AppIcon.appiconset/`
- Modify: `project.yml` only if `App/AppIcon.icon` isn't picked up by the `App` source path (check after `xcodegen generate`; `ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon` is already set); commit the regenerated `.pbxproj`

**Interfaces:** none.

- [ ] **Step 1: Draw the layers** on a 1024×1024 canvas, from `App/Assets.xcassets/AppIcon.appiconset/icon_512x512.png`, flat fills only (no baked gradients, shadows or highlights):
  - `ring.svg`: lilac annulus (~#b89ad4), outer radius ≈ 0.36 of the canvas, inner ≈ 0.28; knurl as fine ticks on the outer rim only if it survives a 32px render.
  - `glass.svg`: dark barrel disc (~#1a0a1e) inside the ring and a smaller plum glass sphere (~#3a1a46).
  - `mesh.svg`: purple (~#9b6fc4) wireframe lines and node dots over the sphere, stroke wide enough for 32px; fewer nodes than the PNG if needed.
- [ ] **Step 2: Write `icon.json`:** a vertical gradient fill (~#2a0f2e top → #12060f bottom) in `fill-specializations` with a dark-appearance variant; one group per layer (ring, glass, mesh) with glass on for the glass layer, system specular and shadow left on; `"supported-platforms": {"squares": "shared"}`. Use `/Users/paul/Git/hermes-agent-pr/apps/desktop/assets/icon.icon/icon.json` as a format reference only.
- [ ] **Step 3: Render to check:** `xcrun actool App/AppIcon.icon --compile <scratch>/out --app-icon AppIcon --platform macosx --minimum-deployment-target 26.0 --output-partial-info-plist <scratch>/p.plist`, then `sips -s format png <scratch>/out/AppIcon.icns --out <scratch>/icon-1024.png` and resamples at 128, 32 and 16. Look at each image. Open the `.icon` in Icon Composer (`open -a "Icon Composer" App/AppIcon.icon`) only to confirm it loads; dark, tinted and clear previews are the user's hand check.
- [ ] **Step 4: Swap it in:** delete the appiconset, `xcodegen generate`, build; confirm the built app's `Contents/Resources/AppIcon.icns` exists and `Info.plist` names `AppIcon`.
- [ ] **Step 5: Lint gate, tests.**
- [ ] **Step 6: Commit** — `"HIG B14b: layered Icon Composer app icon (HIG-W8-10)"` — and put the 1024/128/32/16 renders' absolute scratchpad paths in the hand-off, for the PR body.
