# Agent notes — MLXBits Image Studio

Orientation for coding agents. This is the canonical file; `CLAUDE.md` is a
symlink to it (see "Using this file with your agent" at the bottom).

SwiftUI macOS app that drives [mflux](https://github.com/filipstrand/mflux)
subprocesses to generate images. Xcode 26+, macOS 26 deployment target.

## Build and verify

`project.yml` is the source of truth. **Never edit `.xcodeproj` directly** — it
is generated and your changes will be overwritten.

```bash
xcodegen generate                       # after any project.yml change
scripts/build-python-runtime.sh          # bundled Python runtime → build/python-runtime/ (cached)
python3 -m unittest discover -s scripts/tests   # runtime build-script tests
```

**Before every commit, run CI's lint gate exactly** — both must pass:

```bash
swiftformat --lint --config .swiftformat .
swiftlint lint --config .swiftlint.yml --baseline .swiftlint-baseline.json --strict
```

`type_contents_order` is the usual catch — a property added below `init` or
methods. Run both before building, too: the pre-build SwiftFormat pass rewrites
files and would hide what `--lint` catches.

CI pins **SwiftFormat 0.64.7** and **SwiftLint 0.65.1** (the lint job in
`.github/workflows/ci.yml`). Check yours with `swiftformat --version` and
`swiftlint version`: versions disagree on some rules, so a different one can
pass locally and fail in CI, or the reverse. To bump, lint `main` with the new
version, then update the version and SHA-256 in `ci.yml` and here together.

Build and test against the project, and open it on its own in Xcode — not
through a workspace that also holds other projects. Scheme-relative paths
resolve against whatever is opened (see Local tips below).

```bash
xcodebuild -project "MLXBits Image Studio.xcodeproj" \
           -scheme "MLXBits Image Studio" -configuration Debug build
xcodebuild -project "MLXBits Image Studio.xcodeproj" \
           -scheme "MLXBits Image Studio" test
```

SwiftFormat and SwiftLint also run as pre-build scripts, so a build rewrites
formatting. Lint before you build to avoid a confusing second diff.

## Repo map

```
App/           Entry point, ContentView root layout, the Generate press and cross-family queues
Models/        Job models, model catalog, LoRA entries, prompt history/templates
Runner/        Generic JobRunner<Spec> engine, per-family specs, warm-driver controller
Stores/        @Observable app state (settings, per-family job stores, gallery, timings)
Utilities/     Keychain, metadata sidecars, progress parsing, the Python toolchain, caption/scenario LLMs
Views/         SwiftUI, one subdirectory per surface (see below); `Views/ModelManager/` is the Models window
Tests/         Swift Testing unit tests — pure logic only, no UI tests
Resources/     Info.plist, entitlements, and the Python drivers shipped in the bundle
project.yml    XcodeGen manifest — source of truth for targets, sources, Info.plist
```

`Resources/mflux_driver.py` and `Resources/scenario_llm_driver.py` are bundled
resources, not build inputs. Changing the NDJSON protocol means changing both
the Python driver and `Runner/DriverProtocol.swift`.

## Naming conventions

Seven model families, defined in `Models/ModelFamily.swift`: `flux`, `ideogram4`,
`krea2`, `zimage`, `qwen21`, `seedvr2`, `kandinsky`. Files follow the family name exactly:

| Concern | Path |
|---|---|
| Job model | `Models/<Family>Job.swift` |
| Runner spec | `Runner/<Family>JobRunner.swift` — `enum <Family>RunnerSpec: JobRunnerSpec` plus `typealias <Family>JobRunner = JobRunner<<Family>RunnerSpec>` |
| Job store | none: `typealias <Family>JobStore = FamilyJobStore<<Family>Job>` in `Stores/FamilyJobStore.swift` |
| Params UI | `Views/<Family>/<Family>ParamsPanelView.swift` + `…ParamsPanelState.swift` |
| Preview UI | none: shared views, wired in `Views/PreviewPane/PreviewPaneView.swift` (see below) |
| Settings form | `Views/Settings/ModelDefaultsView+<Family>Form.swift` |

Glob for these rather than grepping file contents.

**Three irregularities to know before you search:**

1. **Flux is the unprefixed default.** Its store is `JobStore` (not
   `FluxJobStore`), its panel state is `Stores/ParamsPanelState.swift`, and its
   views live in `Views/ParamsPanel/`, not `Views/Flux/`. There is no
   `Views/Flux/` directory.
2. **The upscalers, SeedVR2 and Kandinsky ImageSR, have no `Views/<Family>/`.**
   An upscale is an action on an existing image, not a pickable family, so both
   share `Views/PreviewPane/UpscaleSheet.swift`, one pane each; their queues and
   previews are the shared ones. Their jobs subclass `Models/UpscaleJob.swift`, and
   their stores are `UpscaleJobStore<Job>` (`Stores/UpscaleJobStore.swift`).
   They appear in `ModelFamily` only to get their own `GenerationCoordinator` gate
   identity (the OOM guard that serializes them against generative runs).
   `ModelFamily.upscalers` lists them and `ModelFamily.generative` excludes them.
3. **Ideogram 4 is much larger than the others.** It has a caption editor and
   uses the bounding-box canvas. The canvas (`BBoxEditorView` plus `+Canvas`,
   `+Gestures`, `+Subviews` extensions, `BBoxGeometry`, `BBoxTemplates`) lives in
   `Views/Shared/BBox/` and is generic over `BBoxCanvasElement`
   (`BBoxCanvasElement.swift`). Ideogram's element conformance, create form and
   card stay in `Views/Ideogram4/` (`IdeogramCaptionElement+Canvas.swift`), as
   does `BBoxSemantics.swift`. Start at `BBoxSemantics.swift` and
   `BBoxGeometry.swift` for the model behind that UI.

## Do not search these

Gitignored but present on disk, and expensive to grep:

- `build/`, `DerivedData/` — build output
- `.jscpd-report/` — duplication-checker HTML
- `docs/screenshots/` — binary PNGs
- `build/python-runtime/` — the bundled Python runtime (~1.6 GB)

`*.xcodeproj/` is generated from `project.yml` but tracked in git; read the
manifest instead. After `xcodegen generate`, commit the `.pbxproj` change with
the `project.yml` change. XcodeGen and Xcode 27 write the shared schemes in two
different but equivalent formats, so each one rewrites them (Metal API
validation stays off in both). Do not commit a scheme diff unless you changed
the scheme in `project.yml`.

## Architecture in one paragraph

`Runner/JobRunner.swift` is a generic engine: `JobRunner<Spec: JobRunnerSpec>`
owns queueing, progress parsing, cancellation, and output handling, while each
family's `Spec` supplies only `buildArgs(job:ctx:settings:)` and a few hooks.
Jobs conform to `GeneratedJob`, stores to `GenerationJobStore`.
`GenerationCoordinator` serializes runs across families so two models never sit
resident at once. `MfluxDriverController` is the alternative fast path: a
long-lived warm Python process spoken to over NDJSON on stdio
(`Runner/DriverProtocol.swift`), keyed by a fingerprint of family + model +
quantization + LoRA stack — a fingerprint mismatch forces an unload before the
next load.

When adding a parameter, prefer extending the family's `buildArgs` over touching
`JobRunner` itself. If a change needs `JobRunner` edits, it probably belongs to
all six families.

Every Python tool runs through `Utilities/Toolchain.swift`:
`<interpreter> Resources/run_tool.py <tool> <args>`, on the bundled runtime or
the DMG's Custom Python (mflux tools and the warm driver only). Add new tools to
`PythonTool` and `Runtime/tools.txt` together; a test keeps them equal.

## Recipe: add a model family

Adding Z-Image touched 24 files. In dependency order:

1. `Models/ModelFamily.swift` — add the case; add to `.generative` unless it is
   an upscaler, which goes in `.upscalers`.
2. `Models/<Family>Job.swift` — the job model, conforming to `GeneratedJob`.
3. `Models/FluxModelCatalog.swift` — model IDs, variants, defaults. Also the variant's
   `guide` (`Models/ModelGuide.swift`; the compiler enforces it) and its section in
   `ModelInventory.sections` (a test enforces it), which feed the Models window.
4. `Runner/<Family>JobRunner.swift` — the spec enum, `buildArgs`, `preview(_:)`, the
   typealias. `preview(_:)` returns the family's `PreviewState` case, so add that
   case (step 9, `PreviewPaneView.swift`) first.
5. `Stores/FamilyJobStore.swift` — the store's typealias, and the job's
   `FamilyStoredJob` conformance with its `historyFileName` (a test pins every
   name: it is on disk). The generic store brings `ProfileScopedJobStore` and
   `GenerationJobStore`, which `FamilyQueue<Spec>` (`Runner/FamilyQueue.swift`) needs.
6. Starting values and the saved form. A form's starting steps, guidance, precision
   and size come from the catalog through `AppSettings.resolvedDefaults(for:)`;
   Settings → Models keeps only model source and Low RAM (`ModelDefaults`). Its
   `startingValues` / `modelStartingValues` pair (`App/ResetParameters.swift`) is
   what Generate ▸ Reset Parameters to Model Defaults puts back.
   The last-used form is per profile: a `<Family>FormState` field in
   `LastForms` (`Stores/LastForms.swift`; its key is on disk), the params state's
   `snapshot()` and its line in `FamilyForms.snapshot()`, its restore from
   `settings.lastForms.<family>` in `applyDefaults`, its save in its
   `GenerateAction` generate, and its saved LoRAs in `ContentView.adoptFamilyForm`.
7. `Views/<Family>/` — params panel and panel state. A family with Krea 2's and
   Z-Image's fields conforms its state to `PromptImagePanelState` and its saved
   form to `PromptImageForm` (`Stores/PromptImageForm.swift`), which save,
   restore, decode and replay those fields.
8. `Views/Settings/ModelDefaultsView+<Family>Form.swift`, built from the shared
   sections in `ModelDefaultsView+Sections.swift`, then its case in
   `ModelDefaultsView.FormKind` (`ModelDefaultsView+FormKind.swift`) and in
   `ModelDefaultsView.formBody`.
9. Wire the surfaces that switch on family: `App/FamilyRegistry.swift` (a
   `FamilyQueue` field, built in `init(driver:)`, and its entry in `members` in
   run order: the hand-off, Stop, retry, the gallery's landing handler, profile
   switches, the Dock progress bar and job-finish reporting all loop over that list, so
   `App/FamilyQueues.swift` and `App/MLXBitsImageStudioApp.swift` need no edit),
   `App/FamilyForms.swift` (the family's params state, its `case` in
   `form(for:)`, its entry in `all` and its `FamilyParamsForm` conformance: the
   seed, board, precision and readiness read the active form through it, the
   launch defaults loop over `all`, and LoRA-library edits reach every generative
   family through `form(for:)`; plus, by hand, its
   source images in `lockedSourcePaths` if it takes any), `App/ContentView.swift`
   (a `case` in `queueInspector`, and an accessor over `forms` if ContentView reads
   the form), `App/GenerateAction.swift` (its Generate, queued
   on `families.<family>`; a prompt-field family fans out through
   `PromptFanOut`), `App/ReplayAction.swift` (its `case`: Remix and Apply
   Settings from every surface go through it), `Views/ParamsPanel/ModelPickerView.swift`,
   `Views/ParamsPanel/ParamsPanelView.swift`, `Views/PreviewPane/PreviewPaneView.swift`
   (a `PreviewState` case and its `jobPreview` branch, which replays the job's
   sidecar through `onReplay`), and its `case` in `Models/SourceImageInput.swift`
   and `ContentView.useInImg2Img` (nil, or nothing, if it takes no source image):
   every menu and button offering an image as a source reads that one rule.
10. Metadata and constraints:
    - `Utilities/MetadataSidecar.swift`: the sidecar type, with an optional
      `family` field, and a `source…` field on `UpscaleMetadata` and both
      upscalers' sidecars.
    - `Utilities/AnySidecar.swift`: a `SidecarFamily` case, the `SidecarMetadata`
      conformance, and the `decode`, `filed(under:)`, `family` and `UpscaleSource`
      cases. Also the upscale source in `replayTarget`, which the compiler does not
      check. Never a `legacyFamily` rule: new sidecars are always tagged.
    - `Utilities/GallerySearch.swift` (its `haystack` case) and
      `Views/Shared/ImageMetadataInfo.swift` (its `init(galleryItem:)` case).
    - `Models/ModelFamily.swift`: its `galleryFilePrefix`, which files its images
      in the gallery, and its `SidecarFamily.modelFamily` case.
    - `Views/Shared/DimensionConstraints.swift`, `Utilities/PythonTool.swift` (a
      case for the new CLI) plus `Runtime/tools.txt` (same name), and the
      catalog's `generateTool`.
11. If the family needs a new *directory*, add it to `sources:` in `project.yml`
    and re-run `xcodegen generate`. New files inside an existing directory are
    picked up automatically — no manifest change needed.

Grepping for `ZImage` is the fastest way to find any touchpoint this list misses.

Don't write a per-family store, queue drawer, or preview views for a new family:
CI fails a PR that raises jscpd's duplicated-token share by more than 0.1 points.
Conform the job to `QueueListedJob` (`Stores/JobHistoryFile.swift`) and use the
shared pieces, as every family does: the store extension's queue operations,
`FamilyQueueDrawerView<Spec>` (one `case` in `ContentView.queueInspector`),
`JobStepwisePreviewView` and `JobCompletedPreviewView`
(`Views/Shared/JobPreviewViews.swift`, through `PreviewPaneView.jobPreview`),
`StepsSeedRow` and `SeedField`, `EditImageListView` for a reference list,
`Img2ImgInputView` for an img2img source, and `PromptSection`, `FolderSection`
and `GuidanceSlider` (`Views/Shared/PanelSections.swift`).

## Icon buttons and hit targets

Every icon-only control goes through `Views/Shared/IconButtonStyle.swift`. There
are exactly **two** sizes and no third — do not invent one, and do not hand-roll
`.frame(width:height:) + .contentShape(Rectangle())` on a new button.

```swift
Button { … } label: { Image(systemName: "dice").font(.caption) }
    .buttonStyle(.iconButton)         // 28pt — the default, use this
    .iconLabel("Random Seed", help: "Roll a new random seed")

    .buttonStyle(.iconButtonCompact)  // or 22pt — dense rows only
```

- **Name every icon-only control with `.iconLabel(_:help:)`**, not `.help` alone:
  `.help` is only a tooltip, so VoiceOver reads the symbol's name and Voice
  Control can't target it. The label is a short title ("Remove Box"); `help` is
  the tooltip when it says more. An on/off control whose state shows only as a
  colour or a filled glyph also takes `.accessibilitySelected(isOn)`.

- **28pt (`IconButtonMetrics.size`)** is the default for anything icon-only.
- **22pt (`IconButtonMetrics.compact`)** is only for a row already built around a
  ~22pt line height: capsule chips, list-row accessories, the gallery filter bar,
  inline affordances beside `.caption2` labels. If a 28 fits, use 28.
- The style owns the frame, the hover fill, `contentShape`, and the pressed and
  disabled states. It deliberately does **not** set a font — glyph size stays with
  the caller.
- `Menu` ignores `ButtonStyle`. Use `.iconMenuLabel()` on the label content, with
  `.menuStyle(.borderlessButton)`. The exception is `.menuStyle(.button)`: a menu
  drawn as a button does take a `ButtonStyle`, so `.menuStyle(.button)` +
  `.buttonStyle(.iconButtonCompact)` gives it the icon button's hover and pressed
  states (the toolbar's model pill). For bare shapes and `.onTapGesture` targets use
  `.iconHitTarget()`; a `Circle()` alone hit-tests only its filled path.
- For a label of content-driven width (icon + count, a progress readout), pin only
  the height: `.frame(minWidth:minHeight:) + .contentShape(Rectangle())`.

**Symbol map** (HIG-W8-09). A concept on this list uses its `Symbol` constant
(`Views/Shared/Symbols.swift`), never the name: delete `trash`, remove from a list
`minus.circle`, clear a field `xmark.circle.fill`, close an overlay `xmark`, cancel a
job `stop.circle`, retry `arrow.clockwise`, reset `arrow.uturn.backward`, settings
`gearshape`, generate `wand.and.stars`, support `heart.fill`, copy
`document.on.document`, paste `document.on.clipboard`, previous and next
`chevron.backward` / `chevron.forward`, a sequence `arrow.forward`. A failed check is
`StatusRole.error`'s glyph. Direction arrows are backward and forward so they flip
right to left, and ← and → step through images with `ArrowStep`, in reading order.
Refresh (fetching a list again) is `arrow.clockwise` too, as `Symbol.refresh`; a
collapsed disclosure is `Symbol.collapsed`. The `legacy_symbol` lint rule rejects a
mapped glyph, or a variant of one (`trash.fill`), named anywhere but `Symbols.swift`,
plus `doc.on.doc`, `doc.on.clipboard`, `gear` and the fixed `left` / `right` arrows.

Two traps that produced most of the original ~45 undersized targets:

- **`.padding()` after `.buttonStyle(...)` is not hit area.** It offsets layout, so
  the control *looks* large and behaves glyph-sized. Chrome that should be
  clickable — padding, a capsule or circle background — belongs **inside** the
  label, before the style is applied.
- **`.bordered` + `.controlSize(.small)`** draws an icon-only button at ~20pt.
  Use `.controlSize(.regular)`, or give the label its own internal padding.

Exempt: window `.toolbar` items (AppKit sizes those), non-interactive badges and
status glyphs, whole-row `contentShape(Rectangle())` headers, and the full-size
viewer's 44pt nav arrows (fullscreen media chrome; the standard is a floor, not a
cap — see the comment in `FullSizeImageView.swift`).

## Colours

Every colour comes from `Views/Shared/ColorRoles.swift` (HIG audit B14a). Views
name a role, never a hue; the `raw_colour` SwiftLint rule fails the lint gate on
`.red`, `Color(hue:)`, `.secondary.opacity(…)` and the like anywhere else in `App/`
and `Views/`. Its two excluded files, the box canvas
(`BBoxEditorView+Canvas.swift`, `BBoxGeometry.swift`), are B16's to move.

- **Source:** a system semantic colour or fill style first (`.secondary`,
  `.separator`, `.fill.tertiary`, `selectedContentBackgroundColor`). A Color Set
  in `App/Assets.xcassets` only where the system has none, with Any, Dark, High
  Contrast and Dark High Contrast variants. Its role lives in `ColorRoles.swift`;
  `ColorRolesTests` holds each status hue to 3:1 on the window in Light and Dark.
- **Accent:** `ColorRole.accent` (`Color.accentColor`) marks On, selection, the
  primary action and drop targets. The `AccentColor` set is the app's purple
  under Multicolor only; naming it directly pins purple over the user's accent.
- **Status:** one hue and one glyph per role, `StatusRole`: Ready, Warning (orange
  is Warning's alone), Caution (RAM "tight", stars), Error. Text beside a status
  stays a label level: use `StatusLabel` or `StatusGlyph`, and `NeutralChip` for
  counts, tags and categories.
- **Text:** information reads in `.primary` or `.secondary`. `.tertiary` is for
  placeholders and decoration.
- **Edges:** card, section and well edges use `chromeBorder()` /
  `chromeBackground()`, which step up under Increase Contrast. Only an edge that
  is the sole cue for a state (selection rings, Compare's panes) needs 3:1.
- **Over images:** a badge goes on `imageBadge()`, clear glass on
  `mediaDimming(in:)`. Another dimming layer that backs text or controls takes
  `Scrim.opacity`, so it turns near-opaque under Reduce Transparency; one that
  only dims an image keeps its opacity.
- **Radius:** containers `Radius.container` (8), shapes inside them and small
  standalone thumbnails `Radius.nestedMinimum` (5). A container calls
  `panelContainer()`; a `ConcentricRectangle` with no container shape above it
  draws square corners.

## Words

UI text uses one word per thing. The words are in `GLOSSARY.md` › Words in the UI:
Hugging Face, FLUX.3, image-to-image, Settings paths, Retry, Show in Finder.

- Brand names come from `Terms` (`Views/Shared/Terms.swift`), interpolated into a
  localized literal: `Text("Set your \(Terms.huggingFace) token")`. They are never
  translated.
- A pointer into Settings is `SettingsPath.text(.advanced, String(localized: "Python"))`,
  which writes "Settings ▸ Advanced ▸ Python". Tab names come from
  `SettingsView.SettingsTab.title`; the raw values are on disk.
- The `drifting_term` lint rule fails the gate on an avoided form inside a string
  literal. A string that is on disk, goes to a CLI or is only logged keeps its spelling
  with `// swiftlint:disable:next drifting_term` and the reason.

Capitalisation (HIG-W8-14):

- **Title case:** buttons, menu items, tabs, section headers, window and sheet titles,
  empty-state titles ("No Images Yet", "Empty Stack"). Short prepositions and
  articles stay lowercase ("Move to Trash", "Skip for Now").
- **Sentence case:** form labels, toggle labels, descriptions, footers, help text
  ("Batch size shortcut", "Use by default").
- A button or menu item that opens a sheet, window or panel ends in "…" ("Edit…").
- A button starts with a verb.

## Type

- **Text styles everywhere** (`.body`, `.callout`, `.caption`, `.caption2` …). They are
  what follows system font changes. macOS has no Dynamic Type for other apps' text:
  the Accessibility "Text size" slider reaches only Apple's listed apps, and nothing
  can read it. So don't add `dynamicTypeSize` caps; they do nothing here.
- **`.caption2` (10pt) is the floor.** Nothing smaller, glyphs included. Where a row
  of glyphs can outgrow its space, fall back with `ViewThatFits` (the gallery's
  rating badge shows "★ 5" in its smallest cells).
- **`.system(size:)` only for a hero glyph or media chrome**, with
  `// swiftlint:disable:next fixed_font_size` and the reason. The `fixed_font_size`
  rule enforces it, for `.custom(_:size:)` and a literal `NSFont` size too; the box
  canvas is B16's.
- **Numbers** take tabular digits in SF Pro: `.font(.body.monospacedDigit())`. SF Mono
  (`design: .monospaced`) is for code, logs, JSON, hex, paths and tags.
- **Formatting:** disk sizes `bytes.formatted(.byteCount(style: .file))` (Finder's
  decimal GB), durations through `Duration.formatted`, decimals through
  `DisplayNumber.text(_:fractionDigits:)`, on screen and in copied metadata alike.
  CLI arguments and sidecars keep `String(format:)`, so a decimal comma never
  reaches mflux.

## Sheets, popovers and panels

Pick the surface by what the user does while it is up (HIG audit B9):

- **A window or inspector** for anything used *alongside* the main task: the
  queue is the main window's trailing `.inspector`, the Notepad is a `Window`
  scene. Neither blocks Generate.
- **A popover** for picking: style templates, prompt history, the LoRA library,
  `InfoButton` advice. It has no Done button and binds no key: a click outside
  or Esc closes it. Never present a sheet from inside a popover. Close the
  popover, then present from its host (`ParamsPanelView`'s template edit).
- **A sheet** for a task with its own commit or a read-only detail. Its buttons
  follow one rule:
  - **Read-only or live-binding** (a log, the box editors, whose edits apply as
    they're made): one **Close** button, `.keyboardShortcut(.cancelAction)`.
    Logs use the shared `LogSheet`.
  - **Commit** (Upscale, Add LoRA, Template edit, Profile editor): **Cancel**
    (`.cancelAction`) plus a verb (`.defaultAction`).
- **Size:** a sheet whose content can outgrow it (a log, long text) uses
  `.resizableSheet(min:ideal:)` (`Views/Shared/ResizableSheet.swift`). A frame
  range alone does nothing: a macOS sheet's window is not resizable, and it
  opens at its content's minimum.
- **Open panels** go through `GrantingPanel` or `NSSavePanel.presentForWindow()`,
  which attach to the asking window as a sheet. Never call `runModal()` on one:
  it freezes every window in the app.

The menu bar's modality gate is `MainWindowActions.sheetIsUp`. It is read from
the window (`WindowSheetObserver`), so a new sheet anywhere in the main window
counts without being listed. Commands that open a sheet or act on the form also
check `isFree`, which adds the viewer and Compare.

## Params panel width budget

The pane row's widths live in `App/PaneLayout.swift`: params 350 + its divider,
the preview from 320, the gallery 160–500 in an `HSplitView`, the queue inspector
from 300. The params pane hides itself when the row (the window less the queue) is
narrower than params, preview and gallery at their minimums (about 832pt), and comes
back as it widens; it never clips at the window's edge. With the queue open, params
hold the window wide instead.

The params pane is a fixed 350pt (`ContentView.paramsPane`), and a row that needs
more does **not** clip locally: the panel's content column reports the oversize
width, the fixed frame centres it, and every label in the panel loses its leading
edge — section titles first, because they sit outermost. It looks like the window
is cutting off the sidebar; it is one row inside it.

Budget for a row inside a `SectionContainerView`: **305pt** — 350 less the panel's
12pt side padding, the scroll view's 5pt trailing content margin, and the
container's 8pt side padding. Outside a section container it is 321pt.

Widest rows today: the dimension picker header (300) and steps + seed (301). Both
are near the line, so measure rather than eyeball when adding to either — a
`NSHostingController(rootView:).sizeThatFits(in:)` probe on the row is enough.
This is what four 28pt icon buttons in the dimension row cost the first time.

## Swift concurrency

Swift 6 language mode, with `SWIFT_DEFAULT_ACTOR_ISOLATION: MainActor` and
Approachable Concurrency. A clean build has zero compiler warnings. Isolation
mistakes are build errors here, not warnings.

**Every declaration without an annotation is `@MainActor`**: types, methods,
properties, free functions, and the members of extensions. Code that looks
nonisolated is not. So:

- A pure value type or helper (an options enum, a JSON model, a path or size
  helper) that runs off the main actor needs `nonisolated` on its declaration.
  "Off the main actor" includes `Task.detached`, `nonisolated` functions,
  URLSession or NSItemProvider callbacks, and `@Test(.enabled(if:))` traits. Put
  `nonisolated` on the type **and** on each of its extensions. If one member
  reads app state (`AppSettings`, a store, a `.shared` instance), mark only the
  pure members.
- A class whose callbacks arrive on another thread (URLSession, NSItemProvider,
  `Process`) must be `nonisolated`. The default makes it main-actor, and its
  callbacks then race with it.
- A conformance to a protocol whose associated type or parent protocol
  (`Codable`, `Identifiable`, `Hashable`) is satisfied main-actor needs
  `@MainActor` on the conformance:
  `final class FamilyJobStore<Job: FamilyStoredJob>: @MainActor ProfileScopedJobStore`.
- `deinit` is nonisolated. To touch main-actor properties in it, write
  `isolated deinit`.
- A `Task { }` started from main-actor code runs on the main actor. Two such
  tasks never run at the same time, so their shared state needs no lock.
- Pass a closure, not a method name, to `map`, `compactMap` or
  `contains(where:)`: `{ f($0) }` takes the caller's isolation, while `f`
  keeps its `@MainActor` type.

**Do not:**

- Call `NSLock.lock()` in async code. When state really crosses threads, use
  `OSAllocatedUnfairLock(initialState:)` and `withLock`.
- Write `[weak self]` and `guard let self` in a closure that never uses `self`.
- Bind an error you do not use. Write `catch is CancellationError`.
- Silence a diagnostic with `@unchecked Sendable` or `nonisolated(unsafe)`.
  Fix the isolation.
- Write a doc comment that states an isolation ("not main-actor-isolated")
  unless an annotation makes it true.

## Conventions and gotchas
- PR titles and commit subjects start with a conventional type: `feat:`, `fix:`,
  `chore:`, `docs:`, `refactor:`, `test:`. A squash-merge takes the PR title as the
  commit subject on `main`, so the title is the one that counts. A batch name can
  follow the type (`chore: HIG B15 …`).
- Tests are Swift Testing (`@Test`, `#expect`), not XCTest, and cover pure logic
  only. Do not add UI tests.
- A field that commits on focus loss goes through `commitsOnFocusLoss` so Generate can flush it (`PendingFieldCommit`).
- Progress reporting parses mflux's tqdm output (`Utilities/JobProgressParser.swift`).
  Use the raw step value; do not add app-side ETA estimates on top.
- Secrets go through `Utilities/KeychainHelper.swift`. `.env` holds the Apple
  Team ID for release builds and is gitignored — never commit it or echo it.
  - The data-protection Keychain needs a provisioning profile: an unprovisioned
    build's saves fail with -34018 and Settings says the secret isn't saved.
    The DMG and App Store builds get theirs in CI.
  - Debug builds get one only when the gitignored `Config/Local.xcconfig` sets
    the MLXBits `DEVELOPMENT_TEAM` and `MLX_KEYCHAIN_PROFILE = YES` (see
    `Config/Local.xcconfig.example`). Without the switch they build as before:
    ad-hoc without a team, Apple Development with one. It is opt-in because
    another team can't get a profile for these App IDs. The first build with it
    needs Xcode or `xcodebuild -allowProvisioningUpdates` to create the profile;
    later command-line builds find it. "No profiles for
    'com.mlxbits.image-studio'" (or `….appstore`) means the yearly renewal: run
    one build with `-allowProvisioningUpdates`.
  - A worktree has no `Local.xcconfig`, so its builds can't save secrets until
    the file is copied in.
- The DMG is unsandboxed; the App Store flavor is sandboxed (`Utilities/FileAccess.swift`, spec §4). In both:
  - **Every open panel** that picks a folder or LoRA goes through `GrantingPanel` (or `LibraryFolderPanel`), so the App Store build keeps access across relaunches.
  - **Every new source-image entry point** passes its path through `settings.adoptSourceImage(_:)`.
  - **Anything a job reads from disk** goes in its spec's `accessPaths(job:)`.
- Support (spec §5): the Support window (`Views/Support/`) shows StoreKit tips in the App Store build and the Ko-fi and GitHub Sponsors links in the DMG; the App Store build never shows external donation links (`SupportLinks`). The one-time nudge appears after 50 saved images (`SupportStore`); in DEBUG builds, lower the threshold with the launch argument `-supportNudgeThreshold <n>`. Never call `Product.purchase()` from unit tests: in the hosted test run it shows a real Apple Account sign-in.
  - **Local tips** come from `Resources/Tips.storekit`, set as the App Store scheme's StoreKit configuration (`storeKitConfiguration` in `project.yml`, so `xcodegen generate` keeps it). XcodeGen writes it as `../../Resources/Tips.storekit`, which Xcode resolves from the project's own `project.xcworkspace`; opened through an outside workspace, the path misses and local runs have no tip products. `StoreKitStorefrontTests` don't need it, and are off on CI (`TEST_RUNNER_STOREKIT_TESTS=0`), where unsigned runs aren't entitled to StoreKitTest.
- **Localization.** Every new or reworded user-facing string goes in
  `Resources/Localizable.xcstrings`, extracted by the compiler. Strings no
  change touches wait for the B17 sweep in the HIG audit.
  - SwiftUI: pass a literal to `Text`, `Button`, `.help`, `.accessibilityLabel`
    and so on. Keep it **one literal**: `"a \(n)" + "b"` is a `String` and
    shows verbatim; for a long line use a `"""` literal with a trailing `\`.
  - A `String` (store messages, `NSMenuItem` titles, undo action names):
    `String(localized:comment:)`. A parameter that takes UI text takes
    `LocalizedStringResource` (see `KeyboardShortcutCatalog.Entry`).
  - Counts: interpolate the number and give the key English `one`/`other`
    plural variants in the catalog, never `count == 1 ? "" : "s"`.
  - Xcode syncs the catalog on an IDE build; after a command-line build run
    `scripts/sync-strings.sh`. If you edit the JSON by hand, keep Xcode's
    format (an empty entry is `"key" : {` + blank line + `}`), or the next
    sync rewrites the whole file.
- Do not script bulk reads or edits over the user's image output directory.
  Fix the code and describe the manual cleanup instead.

## Using this file with your agent

`AGENTS.md` is the portable convention, read by Cursor, Codex, and others.
Claude Code auto-loads `CLAUDE.md`, so point one at the other locally:

```bash
ln -s AGENTS.md CLAUDE.md
```

That symlink is gitignored — this file is the only tracked copy, so there is no
second document to keep in sync. Recreate the link after a fresh clone.

If you ever stage the link, use a plain `git add`. Do **not** use `git add -N`
on it: unstaging an intent-to-add symlink writes the empty blob over the link
target and silently breaks it.

## Agent skills

### Issue tracker

GitHub — issues live in `MLXBits/image-studio` via the `gh` CLI. See `docs/agents/issue-tracker.md`.

### Triage labels

Default five-role vocabulary (`needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`). See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: `GLOSSARY.md` + `docs/adr/` at the repo root. See `docs/agents/domain.md`.
