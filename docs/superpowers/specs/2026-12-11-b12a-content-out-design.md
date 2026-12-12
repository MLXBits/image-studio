# B12a: images leaving the app — metadata, Share, Export, drag and menus

HIG audit batch B12 (`docs/audits/2026-12-hig-audit.md`) is split in two, the
way B10 was. This is the first half, B12a: how an image leaves the app and what it
carries. It closes HIG-W6-05, HIG-W6-06, HIG-W6-07, HIG-W6-08, HIG-W6-09,
HIG-W6-17, HIG-W6-21 and HIG-W9-10. Decided 2026-12-11. One PR.

B12b (drop targets, image wells, open panels, search, grid sort and size, picker
lists: HIG-W6-10, -11, -15, -16, -19, -22, -23) gets its own design later.
HIG-W6-17 moves from B12b into B12a, because B12a rewrites every menu that names
folders.

## Why

An image can't be shared from the app: there is no Share, no Export, and dragging
works only from the grid. What a file carries depends on how it was made:

- The one-shot CLI (the default) embeds the prompt, the seed and absolute paths
  that contain the macOS user name, plus IPTC "AI Generated" markers.
- The warm driver embeds nothing.
- ComfyUI runs keep ComfyUI's `prompt` and `workflow` PNG chunks.

Strip Metadata, the only way to clean a file, also removes the AI markers. The same
image gets a different context menu on each surface, and the grid's menu has 5
groups with rarely used items at the top level.

## Goals

- Every generated image carries the same embedded block, whatever made it: the
  CLI, the warm driver, ComfyUI or SeedVR2.
- The app's block never holds an absolute path. A ComfyUI graph kept as it is
  (section 1) is not rewritten.
- Every new file carries an AI-provenance tag, and no app action removes it. No
  app action adds one to an image the app didn't make.
- Two choices for the user: whether library files embed the prompt and settings,
  and whether images handed to other apps have them removed.
- Share, Export and drag-out from every surface that shows an image.
- One context-menu model, used by every image surface.
- One word for folders, and one label for Show in Finder.

## Non-goals

- Rewriting existing library files. The project rule forbids bulk edits of the
  user's image folder. Older files keep what mflux embedded, absolute paths
  included. The PR says so and names the cleanup: Export without settings, or
  Remove Prompt and Settings on the files concerned.
- Changing mflux. The app passes mflux's existing `--no-exif` flag and needs nothing new.
- Reading the embedded block back into the app. Replay and the info panel keep
  using sidecars.
- Anything in B12b.

## Anti-goals

- **Taking away a per-file action.** Remove Prompt and Settings (today's Strip
  Metadata) stays a one-click action on the selected images. Export does not
  replace it: Export is a save dialog, and the user treats it as a bulk-first action.
- **Breaking ComfyUI round-trips.** While embedding is on (the default), a
  ComfyUI-made original keeps its `prompt` and `workflow` chunks, so dropping it
  into ComfyUI still reloads the graph.
- **Labelling a real photo as AI.** The gallery shows any image in the library
  folder (`GalleryStore.swift:76`), and the wells show the user's own photos. No
  clean or embed step tags a file the app didn't make.
- **A clean copy that still leaks.** Anything sent out "without prompt and
  settings" carries no prompt, no settings, no paths and no ComfyUI graph.

## Approaches considered

1. **The app writes the embedded block itself (picked).** Pass `--no-exif` to every
   CLI run. After each image lands, embed a block built from the sidecar the app
   already writes. One writer covers all six families and every backend, and
   Export and clean copies reuse it. The cost: the embedded JSON is the app's
   format, not mflux's, so third-party tools that parse mflux's UserComment layout
   see different keys.
2. **Fix it in mflux.** Teach mflux's metadata builder to drop paths and add
   provenance, and have the warm driver pass metadata to `save_image`. This keeps
   mflux's format, but it waits on an mflux release, the warm driver rebuilds
   mflux's metadata by hand for each family, and the app still has no writer for
   Export.
3. **Rewrite mflux's output after each run.** Fragile, tied to mflux's layout, and
   it does nothing for the warm path.

The user picked 1. Before that, the user chose to keep embedding settings in
library files (option A) over writing only provenance into originals (option B).

## Design

### 1. One embedded block (HIG-W9-10)

- **No more mflux embedding.** `JobRunner` appends `--no-exif` to the arguments
  from `Spec.buildArgs` (`Runner/JobRunner.swift:497`), once for every family.
  Every CLI the app runs (`Runtime/tools.txt`) takes the flag through mflux's
  `add_output_arguments`, `mflux-upscale-seedvr2` included. The warm driver already
  saves with no metadata (`Resources/mflux_driver.py:636`).
- **One call site.** `JobRunner` calls `Spec.writeMetadata` from six places. A
  single private helper replaces those calls. It writes the sidecar, then hands
  the image to the embedder. The embedding does file I/O, so it runs off the main
  actor.
- **The embedder** (`Utilities/`, `nonisolated`) writes:
  - **EXIF UserComment:** the sidecar's JSON, with every string value that is an
    absolute path (starts with `/` or `~/`) reduced to its last path component.
    The walk is generic over the JSON, not per field, so a path field added to a
    sidecar later is redacted without anyone remembering to. (My call.)
  - **XMP:** `Iptc4xmpExt:DigitalSourceType`, plus `xmp:CreatorTool` =
    "MLXBits Image Studio <version>". The source type follows the job (my call):
    `http://cv.iptc.org/newscodes/digitalsourcetype/trainedAlgorithmicMedia`
    for text-to-image, and `…/compositeWithTrainedAlgorithmicMedia` for a job
    that took a source image (an edit, img2img, a SeedVR2 upscale). It is read
    from the sidecar, so the clean operation (section 2) picks the same value.
  - **IPTC:** the same source type and creator tool where IPTC has fields for them.
  - **For PNG:** chunks are added without re-encoding the pixels, the way
    `GalleryMetadataStripping.swift` already filters chunks. Other formats go
    through ImageIO with `CGImageDestinationCopyImageSource`, so nothing is
    recompressed.
- **ComfyUI originals**, with embedding on, keep their `prompt` and `workflow`
  chunks as ComfyUI wrote them: no path redaction inside the graph, which could
  break it in ComfyUI. The app's block and the provenance tags go alongside them.
  With embedding off, the chunks are dropped (the user's decision): ComfyUI's
  `prompt` chunk holds the prompt word for word, so keeping it would break the
  toggle's promise.
- **Settings ▸ Generation** gets two toggles, both global, not per profile (my call):
  - "Embed prompt and settings in image files", **on** by default. Off: new files
    carry only the provenance tags, ComfyUI's included.
  - "Remove prompt and settings when sharing", **off** by default (the user's
    decision; the polarity is deliberate). Off: Copy, Share and drags to other
    apps hand over the file as it is, as they do today. On: they hand over clean
    copies (section 4). Its opposite is the default for Export's checkbox.
  - A footer under the pair says that while the second toggle is off, shared
    images carry whatever the file holds, which for older images can include
    folder paths.

### 2. Clean copies, and Remove Prompt and Settings (HIG-W6-08, HIG-W9-10)

- **One clean operation**, used for both in-place cleaning and clean copies. It
  removes every text and metadata chunk (EXIF, XMP, IPTC, PNG
  `tEXt`/`zTXt`/`iTXt`, ComfyUI's `prompt` and `workflow`), then writes the
  provenance tags back, **only** when the image has an app sidecar or the file
  already carried a source-type tag (my call; see the anti-goals). With a
  sidecar, the value comes from it as in section 1; without one, the file's own
  value is kept. It builds on the existing strip code.
- **Strip Metadata is renamed Remove Prompt and Settings** and keeps everything
  else from #152: it acts in place on the selection, puts each original in the
  Trash first, undoes with ⌘Z, and asks first on a volume with no Trash. It stays
  in the grid's context menu, the Image menu and the batch bar. The only change in
  what it does: the provenance tags survive.

### 3. Export… (HIG-W6-08)

- **Where:** Image ▸ Export… with ⇧⌘E (free in `Models/KeyboardShortcutCatalog.swift`;
  add the entry), the context menus (section 6), and the batch bar.
- **One image:** a save panel (`NSSavePanel.presentForWindow()`, never `runModal()`).
  - The default name is the prompt's first words, made safe for a file name, then
    " – " and the date, for example "red fox in snow – 2026-12-11 10.15.png". An
    image with no sidecar or no prompt keeps its file name.
  - An accessory view holds a Format pop-up (PNG, JPEG, HEIC) and an "Include
    prompt and settings" checkbox, ticked unless "Remove prompt and settings
    when sharing" is on.
- **Several images:** a folder picker with "Export" as its button and the same
  accessory view. Names follow the same rule, with " 2", " 3" and so on when
  names collide.
- **What gets written:**
  - **Box ticked:** Export writes a new file anyway, so it rebuilds the block
    from the sidecar: the clean operation, then the embedder as in section 1.
    An older file therefore exports without mflux's absolute paths, and an image
    made with embedding off still exports its settings. A ComfyUI original's
    `prompt` and `workflow` chunks are carried over when it has them (my call).
    An image with no sidecar is copied as it is.
  - **Box clear:** the clean operation.
  - PNG keeps its pixels byte for byte. JPEG and HEIC are re-encoded at quality
    0.9 (my call).
  - Sidecars, cull flags and ratings are never exported.
- **App Store build:** the user-selected read-write entitlement covers the
  destination. No lasting grant is needed.

### 4. Hand-offs: Copy, Share and drag-out (HIG-W6-07, HIG-W6-09)

- **One rule for what leaves the app.** A helper takes image paths and the
  "Remove prompt and settings when sharing" toggle, and returns the files to
  hand over:
  - **Toggle off (the default):** the originals, as they are. No copy is made.
  - **Toggle on:** clean copies in
    `Caches/com.mlxbits.image-studio/Outgoing/<uuid>/<original name>`. The folder
    is emptied at launch. Only a PNG or JPEG keeps its format and name. Any
    other source (HEIC, TIFF, WebP) goes out as a new PNG of the same pixels,
    named `<original base name>.png`, with its orientation and provenance, so
    the type is known before the copy is made. A PNG or JPEG whose clean fails
    is not handed over.
- **Copy** (`ImagePasteboard.copyImages`) puts those files' URLs and bytes on the
  pasteboard, as it does today for originals.
- **Share:**
  - The grid's context menu uses `NSMenuItem.standardShareMenuItem`.
  - The SwiftUI surfaces and the batch bar use `ShareLink(items:)`.
  - The Image menu gets Share. How a share submenu sits in a SwiftUI
    `CommandMenu` is left to the builder; a "Share…" item that opens
    `NSSharingServicePicker` beside the selected cell is the fallback.
- **Drag-out.** The detail preview, the job preview, the full-size viewer, Compare's
  panes and the well thumbnails become drag sources, joining the grid. All of them
  build their drag item from one source:
  - **Drops inside the app** must still get the original: a well, or a folder
    move. The drag carries an app-private type with the original's path, and the
    app's drop targets (`ImageDropResolver`, the grid's move handling) read it
    first.
  - **Drops into other apps** get what the rule says. With the toggle off (the
    default), that's the original's file URL plus its bytes, the same types Copy
    writes. With it on, it's a clean copy, made when the drag starts or delivered
    as a file promise. The builder picks; the constraint is that Finder,
    Messages, Mail and a browser each receive a file.

### 5. Show in Finder (HIG-W6-21)

- "Show in Finder" replaces every "Reveal in Finder" and the bare "Reveal". That
  covers the menus, the metadata panel button, Settings, and the catalog entry
  that sets the shortcut.
- With several images selected, it calls `activateFileViewerSelecting(_:)` with
  all of them.

### 6. One menu model for every image surface (HIG-W6-05, HIG-W6-06)

- **`ImageMenuModel`:** sections of actions, each with a title, a system image
  where macOS has one (Copy, Share, Trash), an enabled state and an optional
  submenu. It is built from the target images, the surface and what that surface
  can do. Two renderers read it: `NSMenu` for the grid, and SwiftUI for the
  detail preview, the job preview, the full-size viewer and Compare. A test pins
  each surface's item list.
- **The grid's menu**, one image:
  ```
  View Full Size
  Copy Image
  Copy Info            ▸  Prompt · Seed · Relative Path · Absolute Path
  Share                ▸
  Export…
  ─────────
  Flag ▸   Rating ▸   Compare
  ─────────
  Apply Settings · Remix with New Seed · Use as Source · Upscale…
  ─────────
  Move To              ▸
  Show in Finder
  Remove Prompt and Settings
  Move to Trash
  ```
  With several images selected, the titles carry the count, as they do today.
- **Other surfaces** take the parts that apply to them. For example, the job
  preview has no Flag, Rating or Move To, and keeps Show Log; the detail preview
  keeps Adjust Boxes… and Show Log. The builder sets each surface's subset by what
  it can act on, and the test records it.
- **Labels:**
  - "Remix (new seed)" becomes "Remix with New Seed" everywhere, the Image menu
    included.
  - "Move to" becomes "Move To". It's a submenu, so it gets no ellipsis.
- **Empty grid space and the "Default" header** get a context menu with New Folder….
- **Queue row menu:** Retry All Failed moves to the drawer footer, because it acts
  on every row. The row's menu gains Cancel (a pending or running job) and Remove
  (a finished one).

### 7. One word: Folder (HIG-W6-17)

- Every user-facing "group" or "Group" becomes "folder" or "Folder": New Folder…,
  "Folder name", the move help text, the Folder field's labels, and "across all
  folders". Code identifiers (`board`) stay as they are.
- **New Folder… with nothing selected creates the folder** on disk and shows it in
  the gallery. Today it only fills in the params Folder field
  (`GenerationGalleryView.confirmNewGroup`).
- Name checks are already done (HIG-W6-24, #151).

### 8. The audit document

- Split B12 into B12a and B12b in the batches table. Move HIG-W6-17 to B12a.
- Mark the B12a rows "Fixed in #<PR>".
- Record the decisions under "Decisions needed": originals keep embedding; the
  sharing toggle and its polarity; Strip kept and renamed, and why; ComfyUI
  chunks kept while embedding is on and dropped when it's off; provenance only
  on app-made images.
- Update the Status paragraph.
- Correct the runtime-checklist steps whose expected results changed (the
  embedded-metadata check, and drag-out).

## Constraints

- **Swift 6, with main-actor isolation by default.** The embedder, the clean
  operation and the name builder are `nonisolated` pure code. The embedding
  after a run lands runs off the main actor.
- **Every new or changed string goes in `Localizable.xcstrings`.** Counted titles
  use plural variants.
- **Icon-only controls** (a batch-bar Share or Export button) use `.iconButton`
  with `.iconLabel`.
- **Panels** are attached to the window: `presentForWindow()` or `GrantingPanel`.
  Never `runModal()`.
- **jscpd:** the menu model exists to remove duplication. Don't add a builder
  per surface.
- **Tests (Swift Testing, pure logic):**
  - path redaction, for each sidecar type;
  - the PNG chunk writer (round trip: the pixels are unchanged, the tags are
    present, and ComfyUI's chunks survive embedding with the toggle on, but not
    embedding with it off, and not cleaning);
  - the provenance rule: the source type per job kind, and no tag written on a
    file with no sidecar and no existing tag;
  - Export with the box ticked on a file carrying mflux's old block: no
    absolute path in the result;
  - the default export name, and collision numbering;
  - each surface's menu items;
  - the hand-off rule under each toggle state;
  - `--no-exif` present in the arguments for every family.
- Lint gate (SwiftFormat and SwiftLint, as in CI) before every commit.

## Hand checks for the user

1. Generate with the warm driver off, then on, then on ComfyUI. In each image's
   Finder Get Info ▸ More Info (or `exiftool`), the prompt and settings are
   present, no `/Users/` path appears, and the AI source type is set. The ComfyUI
   image still loads its workflow when dropped into ComfyUI.
2. Turn "Embed prompt and settings" off and generate, both locally and on
   ComfyUI. Only the provenance tags remain, with no ComfyUI workflow.
3. Remove Prompt and Settings on one image: the prompt is gone and the provenance
   remains. ⌘Z restores the original. Do the same on a photo dropped into the
   library folder: it gains no AI tag.
4. Export one image as JPEG with the box clear, then three images to a folder
   with the box ticked, one of them from before this change. Check the names,
   the formats and the metadata: the older image's export has no `/Users/` path.
5. With "Remove prompt and settings when sharing" on:
   - Copy an image and paste it into TextEdit and into Messages.
   - Drag one from the viewer to the Desktop.
   - Share one to Mail.

   Each copy carries no prompt. Then drag the same image into the img2img well:
   the well gets the original.
6. Right-click an image in the grid, the detail preview, the job preview, the
   viewer and Compare. The menus agree, in the order sketched above.
7. Right-click empty grid space and choose New Folder…: a folder appears. No
   "group" is left anywhere in the UI.
8. Select three images and choose Show in Finder: Finder selects all three.

## Left to the builder

- How Share sits in the Image menu (section 4).
- Clean copy at drag start or a file promise, for drags out with the toggle on.
- Each surface's exact subset of the menu model.
- PNG chunk placement and the IPTC field mapping.
- Whether the outgoing cache also clears when the app quits, as well as at launch.
