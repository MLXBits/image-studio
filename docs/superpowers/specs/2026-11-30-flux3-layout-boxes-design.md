# FLUX 3 layout boxes: design

Date: 2026-11-30. Follow-up to PR #146 (FLUX 3 on ComfyUI), which removed the
layout nodes and deferred this work to its own PR.

## Intent

FLUX 3 Image Klein reads bounding boxes from the prompt. This PR lets the user
draw these boxes in the app, for two purposes:

- **Generate:** compose an image with a precise layout. Each box places one
  described element.
- **Edit:** make targeted, inpaint-style edits on the reference image. Each box
  adds, removes, moves or keeps one element. The output stays the reference's
  size. Growing the canvas (outpainting) is not part of this work.

The canvas reuses the Ideogram 4 bounding-box editor.

## Background: the format

The source is BFL's documentation
(<https://docs.bfl.ai/flux_3/flux3_image_bounding_boxes>) and mflux's
`src/mflux/models/flux3/README.md`.

- The boxes are part of the prompt. The prompt is the caption, then one space,
  then a JSON array of rows. mflux has no flag for boxes.
- ComfyUI's `Flux3LayoutPrompt` node also only appends this JSON to the prompt
  (`comfy_extras/nodes_flux.py`). Thus the app can build the full prompt
  string itself and send the same string to both backends.
- `bbox` is `[top, left, bottom, right]`, integers 0 to 1000. The grid
  stretches with the frame, so each axis is relative to the output's own
  height or width. The Ideogram editor uses the same order and range.
- The caption refers to a row by its id in angle brackets: `<cat_1>`. An id is
  a lowercase name plus a number. Citation is optional (ComfyUI's node does
  not require it), but it ties caption words to a box.
- Text to render goes in quotes in `desc`, one row per line of text. This is
  also what ComfyUI's node does for Ideogram text elements: `desc "text"`.
- **Generate row:** `{"id": "cat_1", "bbox": [t, l, b, r], "desc": "..."}`.
- **Edit rows** use `from`, `src_bbox` (position in the reference) and
  `tgt_bbox` (position in the output). The caption refers to the first
  reference as `<ref_image_0>`.

  | Action | `from` | `src_bbox` | `tgt_bbox` |
  |---|---|---|---|
  | New (add, replace, recolor) | `null` | `null` | box |
  | Remove | `"ref_image_0"` | box | `null` |
  | Move | `"ref_image_0"` | old box | new box |
  | Keep | `"ref_image_0"` | box | same box |

  BFL recommends a Keep row for each element that must not move. For a Remove
  row, the caption must also name what the element leaves behind, such as a
  shadow.
- Boxes guide placement. They are not masks. A new element in a very small box
  (about 40 × 25 px in BFL's tests) often does not appear.

## Goals

- FLUX 3 Generate: draw boxes on a canvas with the output's aspect ratio. Each
  box has a tag, a description and optional text to render.
- FLUX 3 Edit: draw boxes over the first reference image. Each box has one of
  the four actions. A Move shows its old box and its new box.
- The same prompt string on local mflux (one-shot CLI and the warm driver) and
  on ComfyUI.
- Remix and Apply Settings restore the boxes into the editor. The last-used
  form remembers them per profile.
- The Ideogram editor behaves exactly as it does now.

## Non-goals

- Outpainting. FLUX 3 edits keep the first reference's size
  (`FluxJob.followsReferenceSize`).
- Boxes on any reference except the first (`from: "ref_image_1"`). The
  caption can still mention the other references in words.
- LLM drafting of the layout (Ideogram has Gemma-assisted captions). The user
  does not want it: a generated layout always needs manual tweaks.
- FLUX.2 Klein. The format is FLUX 3's, so the layout section is hidden for
  FLUX.2. A custom checkpoint gets it when it loads as FLUX 3 (`loadsAs`).
- Colour palettes and the camera/horizon control. These stay Ideogram-only.
- Putting `Flux3LayoutPrompt` or `CreateBoundingBoxes` back into the ComfyUI
  templates. The templates do not change.

## Anti-goals

- A change to Ideogram's behaviour, its caption model or its saved captions.
- A second canvas implementation. CI fails a PR that raises jscpd's duplicated
  share by more than 0.1 points.
- The layout JSON in the editable prompt or in the sidecar's `prompt` field.
  The caption stays clean, so a prompt edit cannot break the JSON, and prompt
  history does not fill with tables.
- A job that has boxes but runs without them, with no visible reason.

## Constraints

- Generate: the canvas aspect ratio is the job's width and height. Edit: it is
  the first reference's aspect ratio. The edit output takes that size, so
  `src_bbox` and `tgt_bbox` are in the same frame and one canvas holds both.
- The params pane is 350 pt wide (305 pt inside a section container). Measure
  the canvas toolbar with an `NSHostingController` size probe. Do not estimate
  it by eye. See "Params panel width budget" in `AGENTS.md`.
- Swift 6, default main-actor isolation. The element model and the serializer
  are pure: mark them `nonisolated`.
- Icon buttons use `.iconButton` or `.iconButtonCompact` only.

## Approaches considered

- **A. Reuse the canvas as it is, with Ideogram's element type.** Generate
  is almost free. Edit needs an action and a second box per element, and
  Ideogram's element has no place for either. This bends Ideogram's model to
  FLUX.
- **B. Make the canvas generic over the element type (chosen).** The canvas
  works with any element that supplies a box, a label and a style. Ideogram's
  element and a new FLUX 3 element both conform. This is a moderate refactor
  of about 1,700 lines of canvas code, mostly type changes, and it keeps each
  model clean. The user chose B because Edit is half of the goal and A only
  reaches it by changing Ideogram.
- **C. A separate FLUX 3 canvas.** Rejected: it fails the jscpd gate.

## Design

### 1. Generic canvas

The canvas files are `BBoxEditorView.swift` with its `+Canvas`, `+Gestures` and
`+Subviews` extensions, plus `BBoxGeometry`, `BBoxKeyCatcher` and
`BBoxTemplates`, all in `Views/Ideogram4/`. They use these parts of
`IdeogramCaptionElement`: `bbox`, `type` (for colour and the label's first
line), `text` and `desc`. Palettes are used only in Ideogram's element cards.
The camera binding is already optional.

- Add a protocol for a canvas element. It supplies the target box, the label
  text, the style key for colour, an optional source box (drawn faded, with an
  arrow to the target), and a "removed" state (drawn struck through).
- The canvas and its gestures work through the protocol.
- The element-specific parts are supplied by the caller: the create popover
  (Ideogram: object/text type; FLUX 3: action and text), the side-panel card,
  and how a new element is made from a drawn box.
- Ideogram passes its elements and its camera binding, so it looks and works
  the same. Its existing tests must stay green.
- FLUX 3 passes no camera binding, so the horizon line and the POV control
  stay hidden. The orientation anchors write `desc`, so they also work for
  FLUX 3. The layout templates (`BBoxTemplates`) apply in Generate only.
- Move the generic files to `Views/Shared/BBox/` and keep the Ideogram-only
  parts (`BBoxSemantics`, the Ideogram adapters) in `Views/Ideogram4/`.
  `project.yml` already includes `Views/` recursively, but run
  `xcodegen generate` for the moved files and update the irregularity note in
  `AGENTS.md`.

### 2. The FLUX 3 element and serializer

`Flux3LayoutElement` (`Models/Flux3Layout.swift`; `nonisolated`, `Codable`,
`Identifiable`, `Equatable`):

- `id: UUID` (not encoded into the prompt)
- `tag: String`. Defaults to `obj_N`, user-editable, and normalized to
  `[a-z0-9_]` with a number suffix.
- `desc: String`, `text: String?`
- `action: Flux3EditAction?`, with the cases `new`, `remove`, `move`,
  `keep`. `nil` in Generate.
- `bbox: [Int]`. The box the element ends up in. For Remove, the box of the
  element that is removed.
- `sourceBBox: [Int]?`. Move only: the old box.

`Flux3Layout` is a pure serializer:
`prompt(caption: String, elements: [Flux3LayoutElement], isEdit: Bool) -> String`.

- No elements: return the caption unchanged.
- Otherwise: the caption with trailing white space removed, then one space,
  then the JSON array. Key order is `id`, then `bbox` (Generate) or `from`,
  `src_bbox`, `tgt_bbox` (Edit), then `desc`. Write each `null` explicitly.
  Do not escape non-ASCII characters or slashes.
- The text goes into `desc` as `desc "text"`, with the outer white space
  trimmed, as ComfyUI's node does it.
- Drop an element whose box is not valid (fewer than 4 values, out of range,
  or zero area). A drawn box cannot be invalid, but a sidecar can be edited by
  hand. The form also drops these elements when it restores a layout (Remix,
  Apply Settings, the last-used form), by the same rule, so nothing is dropped
  unseen: the canvas shows exactly the rows the prompt sends.

### 3. Panel and UX

- A **Layout** section in the FLUX params panel, only when the model loads as
  FLUX 3. In Generate it follows Prompt. In Edit it follows Image Input.
- A compact canvas inline (about 200 pt high, like Ideogram's 220) with an
  expand button. The button opens the large sheet with the side panel, which is
  Ideogram's expanded mode. The sheet also draws the first reference in Edit.
  Today's expanded sheet drops `backgroundImage`. Fix this.
- Below the canvas, a collapsible inline list of element cards, like
  Ideogram's "BBox Elements" card in `IdeogramCaptionEditorView`. Each card
  edits the tag, the description, the text and the action. Measure the list
  against the 305 pt width. The sheet's side panel shows the same cards.
- **Moves** (Edit only; my call). Generate boxes have no action and only
  place an element. The user draws a box on the element where it is now
  and picks Move. The canvas adds the new box as a copy, offset down and to
  the right and kept inside the frame. Both boxes can be selected, dragged and
  resized. A drag start checks the selected element's selected box first, then
  its other box, then the other elements in reverse drawing order, so
  overlapping boxes stay reachable. A tap on the selected element where both
  its boxes hold the point switches the selection between its new and old box,
  so a Move whose boxes coincide (a full-frame box has no room for the offset)
  can still reach its old box. A display-only old box would leave no way to
  correct where the element is now.
- **Action changes** (Edit only; my call). Keep or Remove to Move: copy the box into
  `sourceBBox` and add the offset new box, as above. Move to Keep or Remove:
  `bbox` takes `sourceBBox` (the element's real position) and `sourceBBox` is
  cleared. New keeps its box when it changes to another action, and the
  reverse is also true.
- Generic-canvas consequence: the protocol exposes the source box as writable,
  and the gesture paths (`hitTest`, `canvasGesture`, `handleDragGesture`,
  `updatePosition`) take a box selector (target or source). Ideogram elements
  have no source box, so their paths do not change.
- Edit: the canvas draws the first reference behind the boxes. With no
  reference, the section shows a short note and no canvas.
- Generate and Edit keep **separate element lists**, because their frames
  differ. A switch between the modes keeps both lists. A change to the first
  reference keeps the edit boxes. The user clears them (my call: the boxes
  usually still apply to a similar image, and a silent clear loses work).
- The tags: each element card shows its tag as a button that adds ` <tag>`
  to the end of the prompt (my call: the prompt editor exposes no cursor, and
  the sheet has no prompt field). A card whose tag the caption does not cite
  shows a small "not in prompt" hint. The hint does not block Generate.
- The section's info text explains the tags, `<ref_image_0>` for Edit, and
  that a Remove needs the caption to name what the element leaves behind.
- Colours: Edit actions get fixed colours (new, remove, move, keep). Generate
  elements cycle through the canvas's palette, as Ideogram's objects do.

### 4. Upsampler

The upsampler and layout boxes do not work together in this PR. The FLUX 3
upsampler's system prompt forbids ids and angle-bracket tokens, so it removes
the citations. Its output also links straight to the encoder, so the template
has no place where the app could add the table after it.

- When the active list has boxes, the Upsample prompt toggle is disabled. Its
  help text gives the reason.
- `makeJob` sets `upsamplePrompt` to false when it copies a non-empty layout.
  The disabled toggle makes this visible, so it is not a silent drop.

### 5. Job flow

- `FluxJob` gets `layout: [Flux3LayoutElement]`. Empty means no boxes.
  Persisted jobs decode a missing field as empty.
- `ParamsPanelState.makeJob` copies the list for the current mode, only when
  `loadsAs.isFlux3`.
- Templates, wildcards and the prompt fan-out operate on the caption only.
  The layout is added after them. Each fan-out job carries the same layout.
- **Scenario batches carry the layout too** (the user's decision). A scenario
  roll replaces the whole caption, and the hand-drawn boxes still set the
  composition. The scenario LLM never writes or changes the boxes, because a
  generated layout always needs manual tweaks. A scenario caption will not
  cite the tags, which is acceptable: each row's `desc` still describes what
  goes in its box. When a scenario's `@aspect` gives a frame different from
  the one the boxes were drawn for, the boxes stretch with the frame (the
  0–1000 grid is relative). The job's log notes the difference. The job still
  runs.
- A single accessor (for example `FluxJob.encodedPrompt`) returns
  `Flux3Layout.prompt(caption: prompt, elements: layout, isEdit: isEditMode)`.
  All three places that send the prompt use it:
  - `buildArgs` `--prompt` (`Runner/FluxJobRunner.swift`, about line 305)
  - the warm driver's prompt (about line 140)
  - the ComfyUI `encoder_prompt` parameter
    (`Runner/FluxJobRunner+Flux3Comfy.swift`). `flux2Params` (about line 447)
    is FLUX.2 only and does not change. The upsampler's `upsample_prompt` is
    not affected, because the upsampler is off when a layout is present.
- `job.prompt` stays the caption.

### 6. Persistence and replay

- `GenerationMetadata` gets `layout: [Flux3LayoutElement]?`, written only when
  it is not empty, so sidecars without boxes do not change.
- `ParamsPanelState`'s restore from metadata puts the layout into the Edit
  list or the Generate list, as the job's mode was.
- `FluxFormState` gets `layout` and `editLayout`, both optional.
  `snapshot()` and `applyDefaults` carry them.
- `GallerySearch.haystack` adds each element's tag, description and text.
- `ImageMetadataInfo` shows "Layout: N boxes".

### 7. Tests (Swift Testing, pure logic)

- Serializer: each edit action's row shape. Generate rows. Key order. The
  explicit `null` values. Text quoting. No escaping of non-ASCII characters.
  An empty layout returns the caption unchanged. Invalid boxes are dropped.
- Tag normalization and default numbering.
- Round trips of the sidecar and the form state, and decoding a sidecar from
  before the field.
- `makeJob`: copies the list for the mode. Sends no layout for FLUX.2. Turns
  the upsampler off when a layout is present.
- Scenario fan-out: each scenario job carries the layout with its own caption.
- `buildArgs` and the ComfyUI params send the encoded prompt. `job.prompt`
  stays the caption.
- The Ideogram canvas behaviour stays the same. Run the existing tests for
  `BBoxGeometry` and the caption.

### 8. Verification

The user runs the end-to-end checks in the app. Agents do not quit or
relaunch the running app.

- Generate with three or four boxes, local and ComfyUI, same seed. The images
  should match closely.
- Edit on one photo, local and ComfyUI: a Remove, a Move and a New, with Keep
  rows on the subject.
- **Reference numbering:** BFL's documentation uses `<ref_image_0>` for the
  first reference. mflux's README says "the n-th reference", and no code in
  mflux or ComfyUI parses the token. Use `ref_image_0`, as the documentation
  does. If the Edit results ignore the rows, run the same job once with
  `ref_image_1` to compare.

## Left to the builder

- How the canvas becomes generic: a protocol with an associated type or an
  adapter struct.
- The exact file split under `Views/Shared/BBox/`.
- How the JSON is encoded, provided the key order and the `null` values are
  as described.
- The colours for each action, the size of the sheet, and the wording of the
  hints.
