# FLUX 3 Layout Boxes Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let FLUX 3 Generate and Edit jobs carry user-drawn layout boxes. The
app adds them to the prompt as BFL's layout table, which works the same on
mflux and on ComfyUI.

**Architecture:** A pure `Flux3Layout` serializer turns a list of
`Flux3LayoutElement` into the prompt suffix. `FluxJob.encodedPrompt` is the
only place that adds the suffix, and all three send sites (CLI, warm driver,
ComfyUI) use it. The Ideogram canvas becomes `BBoxEditorView<Element, CreateForm, Card>`
over a `BBoxCanvasElement` protocol. Ideogram keeps its call sites through a
constrained convenience init. FLUX 3 supplies its own element, creation form
and card.

**Tech Stack:** Swift 6 (default MainActor isolation), SwiftUI, Swift Testing,
XcodeGen.

**Spec:** `docs/superpowers/specs/2026-11-30-flux3-layout-boxes-design.md`.
Read it before you start a task. The format table and the decisions marked
"my call" or "the user's decision" are binding.

## Global Constraints

- Never edit `.xcodeproj` by hand. After you add, move or delete a file, run `xcodegen generate` and commit the `.pbxproj` with the change. Do not commit scheme diffs.
- Every declaration is `@MainActor` unless annotated. `Flux3EditAction`, `Flux3LayoutElement` and `Flux3Layout` are `nonisolated`, on the type and on each extension.
- Before each commit, both of these must pass: `swiftformat --lint --config .swiftformat .` and `swiftlint lint --config .swiftlint.yml --baseline .swiftlint-baseline.json --strict` (SwiftFormat 0.64.7, SwiftLint 0.65.1). `type_contents_order` is the usual failure.
- Tests use Swift Testing (`@Test`, `#expect`) and test pure logic only. No UI tests.
- Icon-only controls use `.buttonStyle(.iconButton)` (28 pt) or `.iconButtonCompact` (22 pt). Menus use `.iconMenuLabel()`.
- A row in the params panel inside a `SectionContainerView` must fit in 305 pt.
- No second canvas implementation. The jscpd duplicated-token share must not rise by more than 0.1 points.
- Commits have no AI attribution: no co-author trailer and no generated-by footer.
- The bbox format is `[top, left, bottom, right]`, integers 0 to 1000. The first reference is `"ref_image_0"`.
- Agents never quit or relaunch the running app. The user does the end-to-end runs.

Run one test suite with:

```bash
xcodebuild -project "MLXBits Image Studio.xcodeproj" -scheme "MLXBits Image Studio" test \
  -only-testing:"MLXBits Image StudioTests/<SuiteName>" 2>&1 | tail -20
```

## Review Focus

1. **A caption that ends in white space or newlines** (a template or wildcard left a trailing `\n\n`). Expected: the caption is trimmed at the end, then joined to the table with exactly one space. Pinned in Task 1.
2. **A desc or text that contains quotes, a backslash, a newline, `/` or emoji.** Expected: valid JSON, with non-ASCII characters and `/` not escaped. Pinned in Task 1.
3. **A form that holds boxes and then switches to FLUX.2, or to a custom checkpoint that loads as FLUX.2.** Expected: no layout on the job and no suffix on the prompt. A custom checkpoint that loads as FLUX 3 does get the layout. Pinned in Tasks 3 and 4.
4. **A multi-seed job that is split per seed (`copy(seed:)`), and a persisted job from before this change.** Expected: each copy keeps the layout and the note. An old job decodes with an empty layout. Pinned in Task 3.
5. **Upsample prompt saved as on, and then boxes are added.** Expected: the job runs without the upsampler, and the toggle shows off and disabled while boxes exist. When the boxes are removed, the saved "on" comes back. Pinned in Task 4.

---

### Task 1: FLUX 3 layout model and serializer

**Files:**
- Create: `Models/Flux3Layout.swift`
- Test: `Tests/Flux3LayoutTests.swift`

**Interfaces:**
- Produces:
  ```swift
  nonisolated enum Flux3EditAction: String, Codable, CaseIterable { case new, remove, move, keep }

  nonisolated struct Flux3LayoutElement: Codable, Identifiable, Equatable {
      var id = UUID()            // not in CodingKeys; a fresh id on decode
      var tag: String
      var desc: String
      var text: String?
      var action: Flux3EditAction?   // nil in Generate
      var bbox: [Int]                // final position (Remove: the removed element's box)
      var sourceBBox: [Int]?         // Move only: the old position
  }

  nonisolated enum Flux3Layout {
      static let firstReference = "ref_image_0"
      static func prompt(caption: String, elements: [Flux3LayoutElement], isEdit: Bool) -> String
      static func isValid(_ bbox: [Int]) -> Bool
      static func normalizedTag(_ raw: String, among others: [String]) -> String
      static func nextTag(in elements: [Flux3LayoutElement]) -> String
      static func citesTag(_ tag: String, in caption: String) -> Bool
      static func changingAction(of element: Flux3LayoutElement, to action: Flux3EditAction) -> Flux3LayoutElement
      static func movedCopyBox(of bbox: [Int]) -> [Int]
  }
  ```

- [ ] **Step 1: Write the failing tests** in `Tests/Flux3LayoutTests.swift`. The format matches Python's `json.dumps(rows, ensure_ascii=False)`: `", "` and `": "` separators, as BFL's and ComfyUI's examples show.

  ```swift
  @Test func emptyLayoutReturnsCaptionUnchanged() {
      #expect(Flux3Layout.prompt(caption: "a cat  ", elements: [], isEdit: false) == "a cat  ")
  }
  @Test func generateRow() {
      let el = Flux3LayoutElement(tag: "cat_1", desc: "a tabby cat", bbox: [100, 200, 900, 800])
      #expect(Flux3Layout.prompt(caption: "A cat <cat_1>.\n\n", elements: [el], isEdit: false)
          == #"A cat <cat_1>. [{"id": "cat_1", "bbox": [100, 200, 900, 800], "desc": "a tabby cat"}]"#)
  }
  @Test func editRowsPerAction() {
      // new / remove / move / keep. Exact expected rows:
      // {"id": "dog_1", "from": null, "src_bbox": null, "tgt_bbox": [1, 2, 3, 4], "desc": "a dog"}
      // {"id": "cat_1", "from": "ref_image_0", "src_bbox": [1, 2, 3, 4], "tgt_bbox": null, "desc": "the cat"}
      // {"id": "knight_1", "from": "ref_image_0", "src_bbox": [5, 6, 7, 8], "tgt_bbox": [1, 2, 3, 4], "desc": "knight"}
      // {"id": "lamp_1", "from": "ref_image_0", "src_bbox": [1, 2, 3, 4], "tgt_bbox": [1, 2, 3, 4], "desc": "lamp"}
  }
  @Test func editElementWithoutActionIsNew()      // action nil in an edit -> the "new" row shape
  @Test func generateIgnoresAction()              // action set, isEdit false -> the Generate row shape
  @Test func textIsQuotedIntoDesc() {
      // desc "sign", text " OPEN " -> "desc": "sign \"OPEN\""; desc "" + text "Hi" -> "desc": "\"Hi\""
  }
  @Test func escapingKeepsNonASCIIAndSlashes() {
      // desc: `café 🐈 a/b "q" back\slash` + "\n" -> the JSON string `café 🐈 a/b \"q\" back\\slash\n`
  }
  @Test func invalidBoxesAreDropped()   // [0,0,1000], [10,10,10,50], [-1,0,5,5], a move whose sourceBBox is invalid; all invalid -> caption unchanged
  @Test func tagNormalization() {
      #expect(Flux3Layout.normalizedTag("Red Cat", among: []) == "red_cat_1")
      #expect(Flux3Layout.normalizedTag("cat_2", among: []) == "cat_2")
      #expect(Flux3Layout.normalizedTag("  ", among: []) == "obj_1")
      #expect(Flux3Layout.normalizedTag("cat_1", among: ["cat_1"]) == "cat_2")
  }
  @Test func nextTagIsFirstFreeObj()        // [obj_1, obj_3] -> "obj_2"; [] -> "obj_1"
  @Test func citesTag()                     // "a <cat_1> here" cites cat_1, not cat_10; "cat_1" without brackets does not
  @Test func movedCopyBox() {
      #expect(Flux3Layout.movedCopyBox(of: [100, 100, 400, 400]) == [180, 180, 480, 480])
      #expect(Flux3Layout.movedCopyBox(of: [700, 700, 980, 980]) == [620, 620, 900, 900])
      #expect(Flux3Layout.movedCopyBox(of: [0, 0, 1000, 1000]) == [0, 0, 1000, 1000])
  }
  @Test func actionChanges() {
      // keep [100,100,400,400] -> move: sourceBBox [100,100,400,400], bbox [180,180,480,480]
      // move (source S, bbox B) -> keep or remove: bbox S, sourceBBox nil
      // move -> new: bbox B, sourceBBox nil
      // new -> keep/remove: box unchanged; same action -> unchanged
  }
  @Test func codableOmitsIDAndRoundTrips()   // the encoded JSON has no "id" key; decode then compare every field except id
  ```

- [ ] **Step 2: Run the suite to verify it fails.** `-only-testing:"MLXBits Image StudioTests/Flux3LayoutTests"`. Expected: a build failure, because `Flux3Layout` does not exist yet.

- [ ] **Step 3: Implement `Models/Flux3Layout.swift`.**
  - Build the JSON by hand in this fixed key order: `id`, then `bbox` (Generate) or `from`, `src_bbox`, `tgt_bbox` (Edit), then `desc`.
  - Encode each string value with a `JSONEncoder` that uses `.withoutEscapingSlashes`. Do not use `.sortedKeys`.
  - `isValid` uses the same rule as `IdeogramCaptionElement.isBBoxValid`.
  - `normalizedTag`:
    - lowercase the tag, and turn each run of characters outside `[a-z0-9_]` into one `_`;
    - trim `_` from both ends; an empty result becomes `obj`;
    - add `_1` when the tag has no `_<digits>` suffix;
    - while the tag is in `others`, increase that number.

- [ ] **Step 4: Run the suite.** Expected: all tests pass.

- [ ] **Step 5: Lint, then commit.**
  ```bash
  xcodegen generate
  git add Models/Flux3Layout.swift Tests/Flux3LayoutTests.swift "MLXBits Image Studio.xcodeproj/project.pbxproj"
  git commit -m "feat: FLUX 3 layout element and prompt serializer"
  ```

### Task 2: Make the bbox canvas generic (no behaviour change)

**Files:**
- Move: `Views/Ideogram4/BBoxEditorView.swift`, `+Canvas`, `+Gestures`, `+Subviews`, `BBoxGeometry.swift`, `BBoxKeyCatcher.swift`, `BBoxTemplates.swift`, from `Views/Ideogram4/` to `Views/Shared/BBox/` (use `git mv`)
- Create: `Views/Shared/BBox/BBoxCanvasElement.swift`
- Create: `Views/Ideogram4/IdeogramCreateForm.swift` (the body of today's `createPopover`)
- Create: `Views/Ideogram4/IdeogramCaptionElement+Canvas.swift` (the conformance and the convenience init)
- Modify: `Views/Ideogram4/IdeogramElementCard.swift`, so it can be built from a `BBoxCardContext`
- Modify: `Tests/BBoxGeometryTests.swift` (`BBoxTemplateTests`)
- Modify: `AGENTS.md`, irregularity 3: the canvas now lives in `Views/Shared/BBox/`, and `BBoxSemantics.swift` stays in `Views/Ideogram4/`

**Interfaces:**
- Produces:
  ```swift
  enum BBoxTint { case object, text, new, remove, move, keep }
  enum BBoxPart: Equatable { case target, source }
  struct BBoxHit: Equatable { let id: UUID; let part: BBoxPart }

  protocol BBoxCanvasElement: Identifiable where ID == UUID {
      var bbox: [Int] { get set }
      var desc: String { get set }
      var sourceBBox: [Int]? { get set }   // default extension: get nil, set no-op
      var canvasLabel: String { get }      // the label's first line
      var canvasTint: BBoxTint { get }
      var isStruckThrough: Bool { get }    // default false
  }

  struct BBoxCardContext {
      let accentColor: Color; let isSelected: Bool
      let onSelect: () -> Void; let onTextFocus: () -> Void; let onRemove: () -> Void
      let onMoveForward: (() -> Void)?; let onMoveBackward: (() -> Void)?
  }

  struct BBoxEditorView<Element: BBoxCanvasElement, CreateForm: View, Card: View>: View {
      @Binding var elements: [Element]
      let outputWidth: Int; let outputHeight: Int
      var isExpanded = false
      var backgroundImage: NSImage?
      var cameraStyle: Binding<IdeogramCaptionStyle?>?
      var templates: [BBoxTemplate]       // empty hides the layouts menu
      let makeFromTemplate: (BBoxTemplate.Box, [Element]) -> Element
      let createForm: (_ bbox: [Int], _ commit: @escaping (Element) -> Void, _ cancel: @escaping () -> Void) -> CreateForm
      let card: (Binding<Element>, BBoxCardContext) -> Card
  }

  struct BBoxTemplate { struct Box { let bbox: [Int]; let desc: String }; let boxes: [Box] /* replaces elements */ }

  extension BBoxGeometry {
      static func boxColor(at index: Int, tint: BBoxTint) -> Color          // replaces boxColor(at:type:)
      static func hitTest<E: BBoxCanvasElement>(_ pt: CGPoint, elements: [E], selectedID: UUID?) -> BBoxHit?
  }
  ```
  - Ideogram keeps today's init through `extension BBoxEditorView where Element == IdeogramCaptionElement, CreateForm == IdeogramCreateForm, Card == IdeogramElementCard`, with the same labels: `elements:outputWidth:outputHeight:isExpanded:backgroundImage:cameraStyle:`. The two call sites (`IdeogramCaptionEditorView.swift:166`, `App/ContentView.swift:1088`) therefore do not change.

- [ ] **Step 1: Write the failing tests** in `Tests/BBoxGeometryTests.swift`:
  ```swift
  @Test func hitTestPrefersTopmost()        // two overlapping Ideogram elements, no selection -> the later one, part .target
  @Test func hitTestMissReturnsNil()
  ```
  Change `BBoxTemplateTests.libraryBoxesAreValid` to iterate `template.boxes`, with `#expect(Flux3Layout.isValid(box.bbox))` and `#expect(!box.desc.isEmpty)`.

- [ ] **Step 2: Run `BBoxGeometryTests` and `BBoxTemplateTests`.** Expected: a build failure, because `hitTest` and `boxes` do not exist yet.

- [ ] **Step 3: Implement the refactor.**
  - `IdeogramCaptionElement` conforms to `BBoxCanvasElement`:
    - `canvasLabel`: `"\"text\""` or `"T"` for text elements, `"•"` for objects;
    - `canvasTint`: `.text` or `.object`.
  - Move `newElementType`, `newElementText` and `newElementDesc` out of the canvas into `IdeogramCreateForm`. Keep the ⌘↵ shortcut there.
  - `hitTest` only scans targets in this task. Task 5 extends it.
  - `expandedSheet` passes `backgroundImage` and every closure on to `Self(...)`, which fixes the dropped background.
  - The orientation anchors and the camera menu stay generic through `desc` and `cameraStyle`.
  - `boxColor(at:tint:)` keeps the current hues for `.object` (0.36) and `.text` (0.58). Pick one fixed hue for each edit tint.

- [ ] **Step 4: Run all tests.** Expected: everything passes, including the existing `BBoxGeometryTests` and `OrientationClause` tests. Build the app with zero warnings.

- [ ] **Step 5: Manual check (user).** Open an Ideogram 4 caption. Draw, move, resize, delete, apply a template, use the orientation anchor and the camera menu, and open the expanded sheet. All of it should behave as before. Adjust Boxes from the gallery should now show the image in the sheet.

- [ ] **Step 6: Lint, `xcodegen generate`, commit.** Message: `refactor: generic bbox canvas shared by Ideogram and FLUX 3`

### Task 3: The job carries the layout; every send site uses the encoded prompt

**Files:**
- Modify: `Models/FluxJob.swift` (field, init, `copy(seed:)`, `CodingKeys`, decode, encode)
- Modify: `Runner/FluxJobRunner.swift` (`buildArgs` ~L305, `driverRequest` ~L140, `willRunLocally` ~L184)
- Modify: `Runner/FluxJobRunner+Flux3Comfy.swift` (`encoder_prompt` ~L72)
- Test: `Tests/Flux3LayoutJobTests.swift` (new). Follow the setup in `Tests/Flux3ModelRouteTests.swift` for `buildArgs`/`driverRequest`, and in `Tests/Flux3ComfyGraphTests.swift` for the graph.

**Interfaces:**
- Consumes: `Flux3Layout.prompt(caption:elements:isEdit:)`, `Flux3LayoutElement` (Task 1).
- Produces:
  ```swift
  // FluxJob
  var layout: [Flux3LayoutElement]    // persisted, key "layout"; lenient decode ?? []
  var layoutNote: String?             // transient: not persisted
  var encodedPrompt: String           // Flux3Layout.prompt(caption: prompt, elements: loadsAs.isFlux3 ? layout : [], isEdit: isEditMode)
  // init gains `layout: [Flux3LayoutElement] = []` and `layoutNote: String? = nil`; copy(seed:) passes both

  // FluxRunnerSpec
  static func noteLayout(job: FluxJob)   // appends layoutNote + "\n" to job.log when set
  ```

- [ ] **Step 1: Write the failing tests:**
  ```swift
  @Test func encodedPromptAddsLayoutForFlux3()       // job.prompt stays the caption
  @Test func encodedPromptIgnoresLayoutOnFlux2()     // .flux2Klein9B with a layout -> encodedPrompt == prompt
  @Test func customFlux3GetsLayout()                 // model .custom, customBaseModel a FLUX 3 variant
  @Test func buildArgsSendsEncodedPrompt()           // the value after "--prompt" == job.encodedPrompt
  @Test func driverRequestSendsEncodedPrompt()
  @Test func comfyEncoderPromptIsEncoded() async throws
  @Test func copyKeepsLayoutAndNote()
  @Test func oldJobJSONDecodesEmptyLayout()          // encode a job, delete "layout" from the JSON, decode -> []
  @Test func layoutRoundTripsThroughJobCodable()
  @Test func noteLayoutAppendsOnce()                 // willRunLocally on a job with a note -> the log contains it once
  ```

- [ ] **Step 2: Run `Flux3LayoutJobTests`.** Expected: a build failure.

- [ ] **Step 3: Implement.**
  - Replace `job.prompt` with `job.encodedPrompt` at the three send sites.
  - `upsample_prompt` keeps `job.prompt`.
  - Call `noteLayout(job:)` in two places:
    - at the start of `willRunLocally`;
    - in `flux3ComfyGraph`, right after the `guard … else { return nil }`, so a job that falls back to local is not noted twice.

- [ ] **Step 4: Run `Flux3LayoutJobTests` and the existing FLUX suites** (`Flux3ModelRouteTests`, `Flux3ComfyGraphTests`, `FluxComfyGraphTests`). Expected: all pass.

- [ ] **Step 5: Lint, `xcodegen generate`, commit.** Message: `feat: FLUX jobs send FLUX 3 layout boxes on every backend`

### Task 4: Form state, makeJob, upsampler gating, last-used form

**Files:**
- Modify: `Stores/ParamsPanelState.swift`
- Modify: `Stores/LastForms.swift` (`FluxFormState`)
- Test: `Tests/Flux3LayoutFormTests.swift` (new). See `Tests/FluxUpsampleFormTests.swift` for the setup.

**Interfaces:**
- Consumes: `FluxJob.layout`, `FluxJob.layoutNote` (Task 3).
- Produces:
  ```swift
  // ParamsPanelState
  var layout: [Flux3LayoutElement] = []        // Generate
  var editLayout: [Flux3LayoutElement] = []    // Edit
  var activeLayout: [Flux3LayoutElement] { get set }   // isEditMode ? editLayout : layout
  var showsLayout: Bool                        // loadsAs.isFlux3
  var layoutBlocksUpsample: Bool               // showsLayout && !activeLayout.isEmpty
  // FluxFormState
  var layout: [Flux3LayoutElement]?; var editLayout: [Flux3LayoutElement]?   // nil when empty
  ```

- [ ] **Step 1: Write the failing tests:**
  ```swift
  @Test func makeJobCopiesModeList()          // Generate -> layout; Edit (with a reference) -> editLayout
  @Test func makeJobSendsNoLayoutForFlux2()
  @Test func layoutTurnsUpsampleOff() {
      // FLUX 3, routesToComfy, upsamplePrompt true, one box -> job.upsamplePrompt == false;
      // the form keeps upsamplePrompt == true; with no boxes -> job.upsamplePrompt == true
  }
  @Test func aspectChangeAddsNote() {
      // form 1024×1024, a Generate layout, size (1344, 768) ->
      // layoutNote == "Layout boxes were drawn for 1024×1024; this job is 1344×768, so they stretch to fit."
      // the same aspect (2048×2048) or no size -> nil; Edit -> nil
  }
  @Test func snapshotAndDefaultsRoundTripBothLists()   // snapshot() -> settings.lastForms.flux -> applyDefaults restores both
  @Test func emptyListsSnapshotAsNil()
  @Test func oldFormStateDecodes()                     // FluxFormState JSON without the keys -> nil, and the form gets []
  ```

- [ ] **Step 2: Run `Flux3LayoutFormTests`.** Expected: a build failure.

- [ ] **Step 3: Implement.**
  - `makeJob` builds `jobLayout = showsLayout ? activeLayout : []`.
  - Its upsample becomes `upsamplePrompt && loadsAs.isFlux3 && routesToComfy && jobLayout.isEmpty`.
  - Set the note only when Generate, the layout is not empty, `size` is given and `size.width * height != size.height * width`.
  - The scenario path needs no change: it already goes through `makeJob` with each scenario's caption.

- [ ] **Step 4: Run `Flux3LayoutFormTests`, `FluxUpsampleFormTests` and `FamilyFormsTests`.** Expected: all pass.

- [ ] **Step 5: Lint, commit.** Message: `feat: FLUX form keeps Generate and Edit layouts; boxes turn the upsampler off`

### Task 5: Source boxes and removed boxes on the canvas

**Files:**
- Modify: `Views/Shared/BBox/BBoxEditorView.swift`, `+Canvas.swift`, `+Gestures.swift`, `BBoxGeometry.swift`
- Create: `Views/ParamsPanel/Flux3LayoutElement+Canvas.swift` (the conformance)
- Test: `Tests/BBoxGeometryTests.swift`

**Interfaces:**
- Consumes: `BBoxCanvasElement`, `BBoxHit`, `BBoxPart` (Task 2); `Flux3LayoutElement` (Task 1).
- Produces:
  - `Flux3LayoutElement: BBoxCanvasElement`. It stores `sourceBBox` itself, so it does not use the default.
    - `canvasLabel`: `"<tag>"`, followed by ` "text"` when the element has text.
    - `canvasTint`: the action's tint; `nil` gives `.text` when the element has text, else `.object`.
    - `isStruckThrough`: `action == .remove`.
  - A new `@State var selectedPart: BBoxPart = .target` on the canvas.
  - `updateElementPosition` and `updateHandle` take a `part: BBoxPart`.

- [ ] **Step 1: Write the failing tests:**
  ```swift
  @Test func hitTestOrderWithSourceBoxes() {
      // A (selected) has target TA and source SA; B, drawn later, overlaps SA.
      // A point inside TA and B -> (A, .target): the selected element's target comes first.
      // A point inside SA and B -> (A, .source): the selected element's source comes before the others.
      // With no selection, a point inside SA and B -> (B, .target): reverse drawing order, each target before its source.
  }
  ```

- [ ] **Step 2: Run `BBoxGeometryTests`.** Expected: FAIL, because sources are not hit-tested yet.

- [ ] **Step 3: Implement.**
  - `hitTest` follows the order in the test.
  - Dragging and the resize handles act on the selected part's box.
  - Drawing:
    - a source box is drawn faded with a dashed stroke, plus an arrow from its centre to the target's centre;
    - a struck-through box gets both diagonals.
  - Ideogram elements have no source box, so their paths stay as they are.

- [ ] **Step 4: Run all tests.** Expected: all pass.

- [ ] **Step 5: Lint, `xcodegen generate`, commit.** Message: `feat: bbox canvas draws and edits move sources and removed boxes`

### Task 6: Sidecar, replay, gallery search, metadata panel

**Files:**
- Modify: `Utilities/MetadataSidecar.swift` (`GenerationMetadata`: add `var layout: [Flux3LayoutElement]?` after `upsamplePrompt`; in `from(job:)` write `job.layout.isEmpty ? nil : job.layout`)
- Modify: `Stores/ParamsPanelState.swift` (`apply(metadata:newSeed:)`)
- Modify: `Utilities/GallerySearch.swift` (the `.flux` case)
- Modify: `Views/Shared/ImageMetadataInfo.swift` (add `var layoutBoxCount: Int?`, set in `init(flux:path:)` when the layout is not empty) and `Views/Shared/ImageMetadataPanel.swift` (a "Layout" row showing "N boxes")
- Test: `Tests/Flux3LayoutSidecarTests.swift` (new)

**Interfaces:**
- Consumes: `FluxJob.layout` (Task 3); `ParamsPanelState.layout` and `editLayout` (Task 4).

- [ ] **Step 1: Write the failing tests:**
  ```swift
  @Test func sidecarWritesLayoutOnlyWhenPresent()   // the JSON has no "layout" key for an empty layout
  @Test func sidecarRoundTripsLayout()
  @Test func oldSidecarDecodesNilLayout()
  @Test func replayRestoresIntoModeList() {
      // a meta with editImagePaths -> editLayout = meta.layout, and layout is left as it was;
      // a meta without them -> layout = meta.layout; a meta with layout nil -> that mode's list cleared
  }
  @Test func gallerySearchFindsLayoutText()          // a tag, a desc and a text each match
  @Test func metadataInfoCountsBoxes()
  ```

- [ ] **Step 2: Run `Flux3LayoutSidecarTests`.** Expected: a build failure.

- [ ] **Step 3: Implement.** `GallerySearchTests` builds `GenerationMetadata` memberwise. The new optional field defaults to nil there, so that test needs no change.

- [ ] **Step 4: Run `Flux3LayoutSidecarTests`, `GallerySearchTests` and `SidecarLoraReplayTests`.** Expected: all pass.

- [ ] **Step 5: Lint, commit.** Message: `feat: FLUX 3 layout in sidecars, replay and gallery search`

### Task 7: The Layout section in the FLUX panel

**Files:**
- Create: `Views/ParamsPanel/Flux3LayoutSection.swift`
- Create: `Views/ParamsPanel/Flux3CreateForm.swift`
- Create: `Views/ParamsPanel/Flux3LayoutElementCard.swift`
- Modify: `Views/ParamsPanel/ParamsPanelView.swift` (the section's placement and the upsample toggle)

**Interfaces:**
- Consumes: `BBoxEditorView` and `BBoxCardContext` (Task 2); `Flux3Layout` helpers (Task 1); `ParamsPanelState.activeLayout`, `showsLayout` and `layoutBlocksUpsample` (Task 4); `imagePixelSize(at:)` (`Views/Shared/ImageMetadataInfo.swift:297`).
- Produces:
  ```swift
  struct Flux3LayoutSection: View { @Bindable var params: ParamsPanelState }
  struct Flux3CreateForm: View {
      let isEdit: Bool; let bbox: [Int]; let existing: [Flux3LayoutElement]
      let commit: (Flux3LayoutElement) -> Void; let cancel: () -> Void
  }
  struct Flux3LayoutElementCard: View {
      @Binding var element: Flux3LayoutElement
      let context: BBoxCardContext; let isEdit: Bool
      let otherTags: [String]; let caption: String; let onInsertTag: () -> Void
  }
  ```

- [ ] **Step 1: Build `Flux3CreateForm`.**
  - Fields: the description, an optional "Text to render", and in Edit an action picker that defaults to New.
  - The tag defaults to `Flux3Layout.nextTag(in: existing)`.
  - For Move, Add creates the element as Keep at the drawn box, then applies `changingAction(of:to: .move)`. This follows "draw where it is now".
  - Add is disabled while the description is empty. ⌘↵ triggers Add.

- [ ] **Step 2: Build `Flux3LayoutElementCard`.**
  - The tag field normalizes on submit with `normalizedTag(_:among: otherTags)`.
  - The description and text fields.
  - In Edit, an action picker that writes through `changingAction`.
  - The tag button: `.iconButtonCompact`, which calls `onInsertTag`. The section appends `" <tag>"` to `params.prompt`.
  - A "not in prompt" caption when `!citesTag(tag, in: caption)`.
  - Remove and z-order through the context.

- [ ] **Step 3: Build `Flux3LayoutSection`.**
  - A `SectionContainerView` titled "Layout". Its info text covers the tags, `<ref_image_0>` in Edit, and naming what a Remove leaves behind.
  - Generate: `BBoxEditorView` over `$params.activeLayout`, at `params.width × params.height`, with `templates: BBoxTemplate.library`.
  - `makeFromTemplate` makes `Flux3LayoutElement(tag: nextTag, desc: box.desc, bbox: box.bbox)`.
  - Edit: load the background `NSImage` from `editImagePaths.first`, and size the canvas to `imagePixelSize(at:)`. Pass `templates: []`. With no reference, show "Add a reference image to draw edit boxes." and no canvas.
  - Frame the canvas at 200 pt high, with the same clip and stroke as `IdeogramCaptionEditorView`.
  - Below it, a `CollapsibleSectionCard` "Boxes" with the cards, keeping its expanded state in `@AppStorage("flux3.layout.boxesExpanded")`.

- [ ] **Step 4: Wire `ParamsPanelView`.**
  - Show `Flux3LayoutSection` when `params.showsLayout`: after Prompt in Generate, and after Image Input in Edit.
  - The upsample toggle binds `get: { params.upsamplePrompt && !params.layoutBlocksUpsample }`. It is disabled when `layoutBlocksUpsample`, with the help text "Layout boxes are on: the upsampler would remove their tags. Remove the boxes to upsample."

- [ ] **Step 5: Measure the width.** Run a throwaway, uncommitted probe: `NSHostingController(rootView: Flux3LayoutSection(...)).sizeThatFits(in: CGSize(width: 305, height: .infinity))`, plus the canvas toolbar on its own. The toolbar and the card rows must measure ≤ 305 pt. If they don't, shorten the toolbar (for example, drop the orientation button from the compact toolbar and keep it in the sheet).

- [ ] **Step 6: Build with zero warnings, run all tests, lint, `xcodegen generate`, commit.** Message: `feat: FLUX 3 layout section in the params panel`

### Task 8: End-to-end verification and docs

**Files:**
- Modify: `ROADMAP.md` (under Shipped: FLUX 3 layout boxes)
- Modify: the design doc, only if the reference-numbering check changes the decision

- [ ] **Step 1 (user): Generate, both backends.** Run FLUX 3 Distilled with 3 or 4 boxes, a caption citing the tags, and the same seed, on local and then ComfyUI. Expected: the boxes are followed, and both logs show the same prompt with the table at the end.
- [ ] **Step 2 (user): Edit, both backends.** One photo, with a Remove (the caption names its shadow), a Move, a New, and Keep on the subject. Expected: each edit lands in its box.
- [ ] **Step 3 (user): Reference numbering.** If Step 2 ignores the rows, rerun the same job once with the token changed to `ref_image_1` (a temporary edit of `Flux3Layout.firstReference`), and keep whichever version works.
- [ ] **Step 4 (user): Scenario batch** with a Generate layout and an `@aspect 16:9` scenario. Expected: the boxes stretch, and the job log shows the note.
- [ ] **Step 5 (user): Remix** a layout image from the gallery. Expected: the boxes come back in the right mode's list.
- [ ] **Step 6: Update `ROADMAP.md`, lint, commit.** Message: `docs: FLUX 3 layout boxes shipped`
