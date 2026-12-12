# B12a: Images Leaving the App — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Every generated image carries the same app-written metadata block (or only an AI-provenance tag), and images leave the app through Share, Export, Copy and drag from every surface, under one context-menu model.

**Architecture:** A pure, `nonisolated` metadata layer (`EmbeddedMetadata` builds the block from a sidecar's JSON; `ImageMetadataWriter` writes or cleans files: PNG chunk by chunk, other formats through ImageIO) replaces mflux's embedding (`--no-exif`). One helper, `OutgoingImages`, decides what leaves the app: the original, or a clean copy made on demand. One `ImageMenuModel` feeds an `NSMenu` renderer (grid) and a SwiftUI renderer (other surfaces).

**Tech Stack:** Swift 6 (default `MainActor` isolation), SwiftUI + AppKit, ImageIO, UniformTypeIdentifiers, Swift Testing.

**Spec:** `docs/superpowers/specs/2026-12-11-b12a-content-out-design.md`. Read it first; this plan argues from it.

## Global Constraints

- Read `AGENTS.md` (symlinked as `CLAUDE.md`) before starting: isolation rules, icon buttons, sheets and panels, localization, lint gate.
- Never edit `.xcodeproj`. New files in existing directories need no `project.yml` change.
- Lint gate before every commit, exactly:
  `swiftformat --lint --config .swiftformat .` and
  `swiftlint lint --config .swiftlint.yml --baseline .swiftlint-baseline.json --strict`.
- Every new or changed user-facing string goes in `Resources/Localizable.xcstrings`. After a command-line build run `scripts/sync-strings.sh`. Counted titles use `one`/`other` plural variants.
- `nonisolated` on every pure type and helper that runs off the main actor (and on each of its extensions). No `@unchecked Sendable`, no `nonisolated(unsafe)`, no `NSLock` in async code.
- Panels: `NSSavePanel.presentForWindow()` (an `NSOpenPanel` is one), never `runModal()`.
- Icon-only controls: `.buttonStyle(.iconButton)` + `.iconLabel(_:help:)`.
- Never script reads or edits over the user's image output folder. Tests use `FakeRuntime.tempDirectory(_:)`.
- Swift Testing (`@Test`, `#expect`), pure logic only, no UI tests.
- Test command (one suite):
  `xcodebuild -project "MLXBits Image Studio.xcodeproj" -scheme "MLXBits Image Studio" test -only-testing:"MLXBits Image StudioTests/<Suite>"`
- Exact values from the spec:
  - Source types: `http://cv.iptc.org/newscodes/digitalsourcetype/trainedAlgorithmicMedia` and `http://cv.iptc.org/newscodes/digitalsourcetype/compositeWithTrainedAlgorithmicMedia`.
  - Creator tool: `MLXBits Image Studio <CFBundleShortVersionString>`.
  - Settings labels: "Embed prompt and settings in image files" (default **on**), "Remove prompt and settings when sharing" (default **off**). Both global.
  - Export: ⇧⌘E; formats PNG, JPEG, HEIC; JPEG/HEIC quality 0.9; checkbox "Include prompt and settings".
  - Default export name: `<prompt's first words> – <yyyy-MM-dd HH.mm>.<ext>`; collisions add " 2", " 3", …
  - Outgoing cache: `Caches/com.mlxbits.image-studio/Outgoing/<uuid>/<original name>`, emptied at launch.
  - Labels: "Remove Prompt and Settings", "Show in Finder", "Remix with New Seed", "Move To", "New Folder…", "Copy Info".

## Review Focus

1. **A prompt in another script** (emoji, CJK, accented, quotes, `/` and `:`) round-trips intact through the embedded block, and its export file name is valid and readable. Tests in Task 1 and Task 7.
2. **A file that is gone, moved or not a valid PNG when the writer runs** (the user trashes an image before the off-main embed, or the PNG is truncated) is left as it is, and no file is created. Tests in Task 2.
3. **Exporting into a folder that already holds a file of that name**, or two selected images with the same prompt made in the same minute, never overwrites anything. Test in Task 7.
4. **With "Remove prompt and settings when sharing" on, a drag into the app's own well or onto a gallery folder** still delivers the original path, never the cache copy. Test in Task 9.
5. **A sidecar from an older build** (no `family` key, or a SeedVR2 sidecar nesting `sourceFlux`) still gets the right source type and has its nested paths redacted. Test in Task 1.

---

### Task 1: The embedded block (`EmbeddedMetadata`)

Pure logic: from a sidecar's JSON to what gets embedded.

**Files:**
- Create: `Utilities/EmbeddedMetadata.swift`
- Test: `Tests/EmbeddedMetadataTests.swift`

**Interfaces:**
- Produces:
  - `nonisolated enum DigitalSourceType: String { case trainedAlgorithmicMedia, compositeWithTrainedAlgorithmicMedia; var uri: String }`
  - `nonisolated struct EmbeddedMetadata: Equatable { var userComment: String?; var sourceType: DigitalSourceType; var creatorTool: String }` (`userComment` nil = provenance only)
  - `static func fromSidecar(_ data: Data, includeSettings: Bool, creatorTool: String) -> EmbeddedMetadata?` (nil when `data` is not a JSON object)
  - `static func redactingPaths(_ json: Any) -> Any`
  - `static func sourceType(of sidecar: [String: Any]) -> DigitalSourceType`
  - `static var appCreatorTool: String` (reads `CFBundleShortVersionString`)

- [ ] **Step 1: Write the failing tests**

```swift
struct EmbeddedMetadataTests {
    @Test func absolutePathsBecomeFileNamesAtAnyDepth() throws {
        let json: [String: Any] = [
            "prompt": "a fox / in snow", "imagePath": "/Users/me/Pictures/in.png",
            "editImagePaths": ["/Users/me/a.png", "~/b.png"],
            "loras": [["path": "/Users/me/loras/x.safetensors", "scale": 0.8]],
            "sourceFlux": ["imagePath": "/Volumes/Ext/src.png"],
            "model": "mflux-community/flux2", "url": "https://example.com/a",
        ]
        let out = try #require(EmbeddedMetadata.redactingPaths(json) as? [String: Any])
        #expect(out["imagePath"] as? String == "in.png")
        #expect(out["editImagePaths"] as? [String] == ["a.png", "b.png"])
        #expect((out["loras"] as? [[String: Any]])?.first?["path"] as? String == "x.safetensors")
        #expect((out["sourceFlux"] as? [String: Any])?["imagePath"] as? String == "src.png")
        #expect(out["prompt"] as? String == "a fox / in snow")   // not a path: untouched
        #expect(out["model"] as? String == "mflux-community/flux2")
        #expect(out["url"] as? String == "https://example.com/a")
    }

    @Test func pathFieldsAreRedactedButALeadingSlashPromptIsKept() throws {
        let json: [String: Any] = [
            "imagePath": "/home/u/My Pictures/in.png", "customModelRepo": "/mnt/models/My Model",
            "loras": [["path": "~me/x.safetensors"]], "prompt": "/imagine a fox",
        ]
        let out = try #require(EmbeddedMetadata.redactingPaths(json) as? [String: Any])
        #expect(out["imagePath"] as? String == "in.png")
        #expect(out["customModelRepo"] as? String == "My Model")
        #expect((out["loras"] as? [[String: Any]])?.first?["path"] as? String == "x.safetensors")
        #expect(out["prompt"] as? String == "/imagine a fox")   // free text: round-trips
    }

    @Test func sourceTypeIsCompositeWhenTheJobTookAnImage() {
        #expect(EmbeddedMetadata.sourceType(of: ["prompt": "x"]) == .trainedAlgorithmicMedia)
        #expect(EmbeddedMetadata.sourceType(of: ["imagePath": ""]) == .trainedAlgorithmicMedia)
        #expect(EmbeddedMetadata.sourceType(of: ["imagePath": "/a.png"]) == .compositeWithTrainedAlgorithmicMedia)
        #expect(EmbeddedMetadata.sourceType(of: ["editImagePaths": ["/a.png"]]) == .compositeWithTrainedAlgorithmicMedia)
        #expect(EmbeddedMetadata.sourceType(of: ["sourcePath": "/a.png"]) == .compositeWithTrainedAlgorithmicMedia)
        #expect(EmbeddedMetadata.sourceType(of: ["family": "seedvr2"]) == .compositeWithTrainedAlgorithmicMedia)
    }

    @Test func settingsOffKeepsOnlyProvenance() throws {
        let data = try JSONSerialization.data(withJSONObject: ["prompt": "fox", "imagePath": "/a.png"])
        let block = try #require(EmbeddedMetadata.fromSidecar(data, includeSettings: false, creatorTool: "T 1"))
        #expect(block.userComment == nil)
        #expect(block.sourceType == .compositeWithTrainedAlgorithmicMedia)
        #expect(block.creatorTool == "T 1")
    }

    @Test func userCommentIsRedactedSortedJSONAndKeepsUnicode() throws {
        let prompt = "狐狸 🦊 « café » \"quoted\" a/b: c"
        let data = try JSONSerialization.data(withJSONObject: ["prompt": prompt, "imagePath": "/Users/me/x.png"])
        let block = try #require(EmbeddedMetadata.fromSidecar(data, includeSettings: true, creatorTool: "T"))
        let comment = try #require(block.userComment)
        #expect(!comment.contains("/Users/"))
        let back = try #require(JSONSerialization.jsonObject(with: Data(comment.utf8)) as? [String: Any])
        #expect(back["prompt"] as? String == prompt)
    }

    @Test func notAnObjectGivesNil() {
        #expect(EmbeddedMetadata.fromSidecar(Data("[1]".utf8), includeSettings: true, creatorTool: "T") == nil)
    }
}
```

Add one more test that encodes a real `SeedVR2Metadata` with a nested `sourceFlux` (`GenerationMetadata`) through `MetadataSidecar`'s encoder settings, runs `fromSidecar`, and expects no `"/"`-prefixed string anywhere in the decoded comment (Review Focus 5). Build the fixtures with the types' memberwise initializers.

- [ ] **Step 2: Run to verify they fail**

Run the suite `EmbeddedMetadataTests`. Expected: build failure, `EmbeddedMetadata` not found.

- [ ] **Step 3: Implement `Utilities/EmbeddedMetadata.swift`**

Rules the tests don't fully pin:
- Redaction goes by field, not by string shape alone. Under a key whose name holds "path" or "repo" (`imagePath`, `editImagePaths`, a LoRA's `path`, a local `customModelRepo`, at any depth), a string starting with `/` or `~` is a path. Under any other key (free text such as `prompt`), a string is a path only when it starts with `~/`, or starts with `/` and either has no whitespace and more than one component, or starts with a top-level folder of this Mac. So `"/imagine a fox"` stays as it is. A path becomes `(s as NSString).lastPathComponent`.
- Recurse through dictionaries and arrays, carrying the path-key context into arrays. Drop the `log` key.
- `userComment` is `JSONSerialization` with `[.sortedKeys, .withoutEscapingSlashes]`, as UTF-8.
- Composite when the top level has a non-empty `imagePath` string, a non-empty `editImagePaths` array, a non-empty `sourcePath`, or `family == "seedvr2"`.

- [ ] **Step 4: Run to verify they pass.** Expected: all `EmbeddedMetadataTests` pass.

- [ ] **Step 5: Lint gate, then commit**

```bash
git add Utilities/EmbeddedMetadata.swift Tests/EmbeddedMetadataTests.swift
git commit -m "B12a: build the embedded metadata block from a sidecar"
```

---

### Task 2: Writing and cleaning files (`ImageMetadataWriter`)

**Files:**
- Create: `Utilities/ImageMetadataWriter.swift` (the public API and the ImageIO path)
- Create: `Utilities/PNGChunks.swift` (chunk parse, filter, insert, CRC, and the hand-built `eXIf` payload)
- Modify: `Stores/GalleryMetadataStripping.swift`: `stripImageMetadata(atPath:)` becomes a thin wrapper over `ImageMetadataWriter.clean(at:)` that keeps its date, flag and rating handling. Move the PNG loop into `PNGChunks`.
- Test: `Tests/ImageMetadataWriterTests.swift`

**Interfaces:**
- Consumes: `EmbeddedMetadata`, `DigitalSourceType` (Task 1); `MetadataSidecar.sidecarURL(for:)`.
- Produces (all `nonisolated`, on `enum ImageMetadataWriter`):
  - `static func embed(_ block: EmbeddedMetadata, at path: String) -> Bool`: removes every metadata chunk or dictionary (an earlier app block, mflux's EXIF, XMP and IPTC, any `tEXt`/`zTXt`/`iTXt`/`eXIf`) **except** ComfyUI's `prompt`/`workflow` `tEXt` chunks, which are kept when `block.userComment != nil` and removed when it is nil. Then it writes `block`.
  - `static func clean(at path: String) -> Bool`: removes every metadata chunk (EXIF, XMP, IPTC, `tEXt`/`zTXt`/`iTXt`/`eXIf`), then writes a provenance-only block **only** if the image has a sidecar (source type from it) or the file already carried a `DigitalSourceType` (kept as it was).
  - `static func existingSourceType(at path: String) -> String?`
  - `static func cleanCopy(of path: String, to destination: URL) -> Bool`: copies the file, then runs `clean(at:)` on the copy. Provenance comes from the **source's** sidecar.
  - `static func embedFromSidecar(at path: String, sidecarOf source: String? = nil, includeSettings: Bool) -> Bool`: reads the sidecar beside `source ?? path` (none → returns false and changes nothing), builds with `EmbeddedMetadata.appCreatorTool`, then calls `embed` on `path`. Export (Task 7) passes the original as `source` when it writes a copy.

Format decisions:
- **PNG:**
  - The XMP packet goes in one `iTXt` chunk with keyword `XML:com.adobe.xmp`. It carries `Iptc4xmpExt:DigitalSourceType`, `xmp:CreatorTool` and, when settings are included, `exif:UserComment`.
  - UserComment also goes in an `eXIf` chunk: little-endian TIFF, IFD0 with one entry (0x8769 → Exif IFD), and an Exif IFD with one entry (0x9286, UNDEFINED, `"ASCII\0\0\0"` + UTF-8 JSON, mflux's encoding).
  - Both chunks go before the first `IDAT`. `IDAT` and colour chunks are copied byte for byte.
- **JPEG, HEIC and others:** `CGImageDestinationCopyImageSource` with an `CGImageMetadata` (XMP tags above) and `kCGImagePropertyExifDictionary[kCGImagePropertyExifUserComment]`. No recompression.
- **Every write** is atomic and keeps the modification date.

- [ ] **Step 1: Write the failing tests**

Fixtures: a 4×4 PNG made with `NSBitmapImageRep` (as in `ImagePasteboardTests`), and a ComfyUI-style PNG made by inserting `tEXt` chunks `prompt` and `workflow` (`{"x":1}`) through `PNGChunks`. Read results back with `CGImageSourceCopyPropertiesAtIndex` and `CGImageSourceCopyMetadataAtIndex` + `CGImageMetadataCopyStringValueWithPath(_, nil, "Iptc4xmpExt:DigitalSourceType" as CFString)`.

```swift
@Test func embedWritesUserCommentAndProvenanceAndKeepsPixels()
// IDAT bytes equal before/after; ExifDictionary UserComment contains "fox"; DigitalSourceType == trainedAlgorithmicMedia uri; CreatorTool == "T 1"
@Test func reEmbeddingReplacesTheOldBlock()
// embed twice with different prompts: exactly one eXIf and one XMP iTXt chunk; comment has the second prompt
@Test func comfyChunksSurviveEmbedWithSettings()
@Test func comfyChunksAreDroppedWhenSettingsAreOff()
@Test func cleanRemovesSettingsAndComfyButKeepsProvenanceForASidecarImage()
@Test func cleanAddsNoProvenanceToAPhotoWithoutSidecarOrTag()
// existingSourceType == nil afterwards
@Test func cleanKeepsAnExistingTagOnAFileWithoutSidecar()
@Test func cleanCopyLeavesTheOriginalUntouched()
// original bytes unchanged; copy has no comment
@Test func jpegEmbedAndCleanRoundTrip()
@Test func missingFileReturnsFalseAndCreatesNothing()           // Review Focus 2
@Test func truncatedPNGIsLeftAsItIs()                           // Review Focus 2: bytes identical, returns false
@Test func embedFromSidecarWithNoSidecarChangesNothing()
```

- [ ] **Step 2: Run `ImageMetadataWriterTests` and `GalleryFileOperationsTests` to verify the new tests fail.** Expected: the new suite fails to build, and the existing suite still passes.

- [ ] **Step 3: Implement `PNGChunks` and `ImageMetadataWriter`; rewire `stripImageMetadata`.** Use `zlib`'s `crc32` from `import zlib` (as `Compression` doesn't expose CRC) or a 256-entry table; the builder picks.

- [ ] **Step 4: Run both suites. Expected: PASS.** Existing strip tests in `GalleryFileOperationsTests` may now see a provenance tag on sidecar'd fixtures. Update only those expectations, and say so in the commit.

- [ ] **Step 5: Lint gate, then commit**

```bash
git add Utilities/ImageMetadataWriter.swift Utilities/PNGChunks.swift Stores/GalleryMetadataStripping.swift Tests/ImageMetadataWriterTests.swift Tests/GalleryFileOperationsTests.swift
git commit -m "B12a: one writer embeds and cleans image metadata, keeping provenance"
```

---

### Task 3: The two Settings toggles

**Files:**
- Modify: `Stores/AppSettings.swift` (snapshot struct field ~:109, property ~:388, load ~:689, save ~:929, the same way as `seedVR2Use7B`)
- Modify: `Views/Settings/SettingsView.swift` (`generationTab`: a new section after "Iteration", headed "Image Files")
- Test: `Tests/AppSettingsProfileTests.swift` (or the suite that already round-trips settings; the builder finds it)

**Interfaces:**
- Produces: `AppSettings.embedGenerationSettings: Bool` (default `true`), `AppSettings.removeSettingsWhenSharing: Bool` (default `false`).

- [ ] **Step 1: Failing test:** `@Test func imageFileTogglesDefaultAndPersist()`. A fresh `AppSettings()` has `embedGenerationSettings == true` and `removeSettingsWhenSharing == false`. Flip both, save, reload through the suite's existing round-trip helper, and expect them flipped.
- [ ] **Step 2: Run it. Expected: FAIL** (no member).
- [ ] **Step 3: Implement** the properties and the section: two `Toggle`s with the spec's labels, and this footer (one literal):
  `"While “Remove prompt and settings when sharing” is off, images you copy, share or drag out carry whatever the file holds. Older images can include folder paths."`
- [ ] **Step 4: Run it. Expected: PASS.**
- [ ] **Step 5: Lint gate, then commit** ("B12a: Settings toggles for embedded and shared metadata").

---

### Task 4: The runner stops mflux embedding and embeds the app's block

**Files:**
- Modify: `Runner/RunnerSupport.swift` (add the pure helper)
- Modify: `Runner/JobRunner.swift`: `:497` (args) and the six `Spec.writeMetadata` calls (`:594`, `:629`, `:740`, `:821`, `:869`, `:1088`)
- Test: `Tests/RunnerSupportTests.swift` (create it if there is none)

**Interfaces:**
- Consumes: `ImageMetadataWriter.embedFromSidecar(at:includeSettings:)` (Task 2), `AppSettings.embedGenerationSettings` (Task 3).
- Produces: `RunnerSupport.withoutMfluxEmbedding(_ args: [String]) -> [String]` (appends `--no-exif` once; idempotent); `JobRunner.recordImage(job:seed:startedAt:generatedAt:path:)` (private).

- [ ] **Step 1: Failing test:** `noExifIsAppendedOnce`. From `["--prompt","x"]` the result ends with `"--no-exif"`, and applying it twice gives the same array. The call sits in the generic `JobRunner`, so every family passes through it; this test is the whole proof.
- [ ] **Step 2: Run it. Expected: FAIL.**
- [ ] **Step 3: Implement.**
  - At `:497`: `let args = RunnerSupport.withoutMfluxEmbedding(Spec.buildArgs(...))`.
  - Replace the six `Spec.writeMetadata` calls with `recordImage(...)`, which calls `Spec.writeMetadata`, captures `settings.embedGenerationSettings` on the main actor, then starts `Task.detached(priority: .utility) { _ = ImageMetadataWriter.embedFromSidecar(at: path, includeSettings: include) }`.
  - Landing does not wait for it.
  - For the closure sites (`reconcileBatch`), the closure calls `recordImage`.
- [ ] **Step 4: Run `RunnerSupportTests` plus the existing runner suites (`BatchExpansionTests`, `DriverOutputStreamTests`). Expected: PASS.**
- [ ] **Step 5: Lint gate, then commit** ("B12a: pass --no-exif and embed the app's block after each image lands").

---

### Task 5: Remove Prompt and Settings

**Files:**
- Modify: `Stores/GalleryStore+FileOperations.swift:252` (the strip path now goes through `stripImageMetadata`, which is `clean(at:)` since Task 2; check that the Trash and undo flow is unchanged)
- Modify: every user-facing "Strip Metadata", "Strip metadata" and "Strip embedded metadata" string: `Views/Gallery/GenerationGalleryView.swift:337`, `:619-626`; `Views/Gallery/GalleryCollectionView.swift` (the context menu; the menu model replaces it in Task 11); `App/ImageCommands.swift:108`; the undo action name; and `GalleryMessages` strip titles. Code names (`stripMetadata`) stay as they are.
- Test: `Tests/GalleryMessagesTests.swift` (if it pins titles), `Tests/GalleryUndoTests.swift` (if it pins the action name)

- [ ] **Step 1: Update the pinned-title tests** to "Remove Prompt and Settings" (the undo name; the batch-bar label "Remove prompt and settings from the selected images"). Run them. Expected: FAIL.
- [ ] **Step 2: Rename the strings.** The batch-bar button keeps `tag.slash`, and takes `.iconLabel("Remove Prompt and Settings", help: "Remove the prompt and settings from the selected images. The AI-generated tag stays.")`.
- [ ] **Step 3: Run the suites. Expected: PASS.**
- [ ] **Step 4: Lint gate, then commit** ("B12a: Strip Metadata becomes Remove Prompt and Settings and keeps provenance").

---

### Task 6: What leaves the app (`OutgoingImages`) and Copy

**Files:**
- Create: `Utilities/OutgoingImages.swift`
- Modify: `Utilities/ImagePasteboard.swift` (`copyImages(atPaths:to:)` gains `removeSettings: Bool`)
- Modify: the `copyImages` callers (`rg -n "copyImages\(" --type swift`), passing `settings.removeSettingsWhenSharing`
- Modify: `App/MLXBitsImageStudioApp.swift` or `AppDelegate` launch (`purge()` once at launch)
- Test: `Tests/OutgoingImagesTests.swift`, `Tests/ImagePasteboardTests.swift`

**Interfaces:**
- Consumes: `ImageMetadataWriter.cleanCopy(of:to:)`.
- Produces (`nonisolated enum OutgoingImages`):
  - `static let privatePathType = NSPasteboard.PasteboardType("com.mlxbits.image-studio.image-path")`, carrying a drag token, not the path (as built; and `UTType` `com.mlxbits.image-studio.image-path`, exported in `Info.plist` through `project.yml`'s `info.properties` → `UTExportedTypeDeclarations`; run `xcodegen generate` and commit the `.pbxproj`/plist change)
  - `static var cacheRoot: URL` (`Caches/com.mlxbits.image-studio/Outgoing`)
  - `static func file(for path: String, removeSettings: Bool, cacheRoot: URL = cacheRoot) -> URL?`: the original's URL when `removeSettings == false`; otherwise a clean copy at `<cacheRoot>/<uuid>/<original name>`, or nil if the copy failed
  - `static func purge(cacheRoot: URL = cacheRoot)`
  - `static func itemProvider(for path: String, removeSettings: Bool) -> NSItemProvider`: registers `privatePathType` (a drag token for the original, UTF-8) and a lazy file representation (`registerFileRepresentation(forTypeIdentifier: <the file's UTType>, visibility: .all)`) whose load handler calls `file(for:removeSettings:)`
  - `struct OutgoingImage: Transferable { let path: String; let removeSettings: Bool }`: `FileRepresentation(exportedContentType: .image) { SentTransferredFile(file(for:...)!) }` (throw `CocoaError(.fileReadUnknown)` when nil)

- [ ] **Step 1: Failing tests:**
  - `keepingSettingsHandsOverTheOriginal`: the returned URL equals the original's.
  - `removingSettingsMakesACleanCopyInTheCache`: the URL is under `cacheRoot`, has the original's file name, the copy has no UserComment, and the original is unchanged.
  - `purgeEmptiesTheCache`.
  - In `ImagePasteboardTests`: `removingSettingsPutsTheCleanCopyOnThePasteboard`. The file URL points into the cache and the PNG bytes carry no UserComment.
- [ ] **Step 2: Run them. Expected: FAIL.**
- [ ] **Step 3: Implement**, and call `OutgoingImages.purge()` at launch, off the main actor.
- [ ] **Step 4: Run them. Expected: PASS.**
- [ ] **Step 5: Lint gate, then commit** ("B12a: one rule for what leaves the app; Copy follows it").

---

### Task 7: Export…

**Files:**
- Create: `Utilities/ExportNaming.swift` (pure)
- Create: `Utilities/ImageExporter.swift` (`nonisolated` file work)
- Create: `Views/Shared/ExportPanel.swift` (the panels and the SwiftUI accessory view hosted in `NSHostingView`)
- Modify: `App/MainWindowCommands.swift:113-166`: `static let export = Binding(key: "e", modifiers: [.command, .shift])`, plus `Entry("Export…", export)` in `imageMenu`
- Modify: `App/MenuBarActions.swift:57` (`GalleryMenuActions.export: () -> Void`), `App/ImageCommands.swift` (`Export…` in `copyItems`), `Views/Gallery/GenerationGalleryView.swift` (`menuActions`, and a batch-bar button `square.and.arrow.up.on.square` with `.iconLabel("Export", help: "Export the selected images")`)
- Test: `Tests/ExportNamingTests.swift`, `Tests/ImageExporterTests.swift`, `Tests/KeyboardShortcutCatalogTests.swift` (if it pins the Image section)

**Interfaces:**
- Consumes: `ImageMetadataWriter.cleanCopy`, `.embedFromSidecar`, `.clean` (Task 2); `AppSettings.removeSettingsWhenSharing`.
- Produces:
  - `nonisolated enum ExportFormat: String, CaseIterable { case png, jpeg, heic; var utType: UTType; var fileExtension: String }`
  - `nonisolated enum ExportNaming { static func baseName(prompt: String?, date: Date, fallback: String) -> String; static func uniqueNames(_ bases: [String], ext: String, existing: Set<String>) -> [String] }`
  - `nonisolated enum ImageExporter { static func export(_ path: String, to url: URL, format: ExportFormat, includeSettings: Bool) -> Bool }`
  - `@MainActor enum ExportPanel { static func run(items: [GalleryItem], settings: AppSettings) async }`: one item opens a save panel, several open a folder picker (`canChooseDirectories`, `prompt = "Export"`, `canCreateDirectories`); failures go through the gallery's existing alert (`GalleryMessages`, one new message, "Couldn't Export N Images", plural variants).

Name rules (`baseName`):
- Collapse whitespace.
- Drop control characters, and replace `/` and `:` with a space.
- Take words until the next one would pass 60 characters, with a maximum of 8 words.
- Append " – " + the date formatted `yyyy-MM-dd HH.mm` (`en_US_POSIX`, local time zone).
- Use `fallback` (the file's name without its extension) when the prompt is empty or nil.

`ImageExporter.export` behaviour:
- **PNG from a PNG source, settings ticked:** copy the file, then `embedFromSidecar(at: copy, sidecarOf: original, includeSettings: true)`. With no sidecar, it's a plain byte copy.
- **PNG from a PNG source, settings clear:** `cleanCopy` (provenance read from the original's sidecar).
- **PNG from any other source:** re-encoded as PNG like JPEG and HEIC below, then the same embed or clean step. (As built: the bytes decide, so a misnamed file is re-encoded too.)
- **JPEG or HEIC:** decode with `CGImageSource`, write with `CGImageDestination` at `kCGImageDestinationLossyCompressionQuality: 0.9`, then the same embed or clean step on the result.
- **ComfyUI chunks:** carried over on a ticked PNG export, since the copy keeps them and `embed` keeps them with settings included. JPEG/HEIC can't hold `tEXt`, so they are dropped.

- [ ] **Step 1: Failing tests:**

```swift
@Test func baseNameTakesThePromptsFirstWordsAndTheDate()
// "red fox in snow" @ 2026-12-11 10:15 local → "red fox in snow – 2026-12-11 10.15"
@Test func baseNameMakesUnsafeCharactersSafeAndKeepsUnicode()      // Review Focus 1
// "狐狸: a/b 🦊" → no "/" or ":"; contains "狐狸" and "🦊"
@Test func baseNameStopsAtSixtyCharactersOrEightWords()
@Test func baseNameFallsBackToTheFileName()
@Test func uniqueNamesNumberCollisionsAndAvoidExistingFiles()      // Review Focus 3
// bases ["a – d","a – d"], existing {"a – d.png"} → ["a – d 2.png","a – d 3.png"]
```

  In `ImageExporterTests`:
  - `tickedPNGExportOfAnOldFileHasNoAbsolutePath`: the fixture embeds mflux's old block (`/Users/x/...` in the UserComment) and has a sidecar beside it.
  - `clearedExportHasProvenanceOnly`.
  - `jpegExportIsAJPEGWithTheBlock`.
  - `exportNeverOverwritesAnExistingFile`: `export` returns false when `to` exists; the panel path only passes fresh names.
- [ ] **Step 2: Run them. Expected: FAIL.**
- [ ] **Step 3: Implement** the naming, the exporter and the panel. The accessory is a SwiftUI `Form`-free `HStack`: a `Picker("Format", …)` with `.pickerStyle(.menu)` and a `Toggle("Include prompt and settings", …)`, initial value `!settings.removeSettingsWhenSharing`. In the save panel, changing the format updates `allowedContentTypes` and the name's extension. Wire the Image menu (⇧⌘E), `GalleryMenuActions.export` and the batch bar.
- [ ] **Step 4: Run them. Expected: PASS.** Then build the app (Debug) once to check the accessory compiles in context.
- [ ] **Step 5: Lint gate, then commit** ("B12a: Export… (⇧⌘E) with format and prompt-and-settings choice").

---

### Task 8: Share

**Files:**
- Modify: `Views/Gallery/GenerationGalleryView.swift`: a batch-bar `ShareLink(items: selected.map { OutgoingImage(path: $0.path, removeSettings: …) }, preview: { SharePreview($0.path.lastPathComponent) })`, with its label `Image(systemName: "square.and.arrow.up")` in `.iconButton` style and `.iconLabel("Share", help: "Share the selected images")`
- Modify: `App/MenuBarActions.swift` (`GalleryMenuActions.shareItems: [OutgoingImage]`), `App/ImageCommands.swift` (a `ShareLink("Share…", items:)` in `copyItems`). If `ShareLink` won't render inside `CommandMenu`, fall back to a "Share…" button that shows `NSSharingServicePicker(items: providers)` relative to the key window's content view, and note which one shipped in the PR.
- The grid and SwiftUI context menus get Share through the menu model (Task 11). This task provides the pieces it uses.
- Test: none new (Transferable plumbing over Task 6's tested helper). Verify by building.

**Interfaces:**
- Consumes: `OutgoingImage`, `OutgoingImages.itemProvider(for:removeSettings:)` (Task 6).
- Produces: `ImageShare.menuItem(for paths: [String], removeSettings: Bool) -> NSMenuItem` (in `Views/Shared/ImageShare.swift`): `NSMenuItem.standardShareMenuItem(for: providers)`, titled "Share".

- [ ] **Step 1: Implement** `ImageShare`, the batch-bar `ShareLink` and the Image menu item.
- [ ] **Step 2: Build (Debug). Expected: success, zero warnings.**
- [ ] **Step 3: Lint gate, then commit** ("B12a: Share from the batch bar and the Image menu").

---

### Task 9: Drag out from every image surface

**Files:**
- Modify: `Views/Gallery/GalleryDragPayload.swift`. `item(for:removeSettings:)` writes `OutgoingImages.privatePathType` with an opaque token from `OutgoingImages.dragToken(for:)`, never the path: any app can read a drag's types. The app's drop targets turn it back into the original with `OutgoingImages.dragPath(forToken:)`, whatever the toggle. For `.fileURL` it writes the original's URL plus the file bytes for PNG/JPEG (the types `ImagePasteboard` writes; factor `ImagePasteboard.item(forPath:)`'s typing into a shared function rather than copy it) when `removeSettings == false`. When `removeSettings == true`, an `NSPasteboardItemDataProvider` supplies `.fileURL` lazily from `OutgoingImages.file(for:removeSettings: true)`. `path(from:)` reads `privatePathType` first, then `.fileURL`.
- Modify: `Views/Gallery/GalleryCollectionView.swift:911` (pass the setting), `:1265` (`registerForDraggedTypes([.fileURL, OutgoingImages.privatePathType])`)
- Modify: `Views/Shared/ImageDropTarget.swift`: `onDrop(of:)` adds the private `UTType`, and `ImageDropResolver.path(from:)` checks it first
- Modify, adding `.onDrag { OutgoingImages.itemProvider(for: path, removeSettings: settings.removeSettingsWhenSharing) }`:
  - `Views/PreviewPane/GalleryItemDetailView.swift:31-48`
  - `Views/Shared/JobPreviewViews.swift` (the completed image)
  - `Views/PreviewPane/FullSizeImageView.swift` (the image; check it doesn't fight the pan `DragGesture`: attach the drag only when the zoom is at fit, and say so in a comment)
  - `Views/PreviewPane/CompareView.swift` (each pane, same rule)
  - the thumbnails in `Views/Shared/Img2ImgInputView.swift` and `Views/Shared/EditImageListView.swift` (find the paths with `fd`)
- Test: `Tests/GalleryDragPayloadTests.swift`

- [ ] **Step 1: Failing tests:**
  - `dragCarriesThePrivatePathAndTheOriginalFile`.
  - `dragReadsThePrivatePathFirst`: an item whose `.fileURL` points into the cache and whose private type holds the original gives back the original (Review Focus 4).
  - `removingSettingsDoesNotPutTheOriginalOnFileURLEagerly`: with `removeSettings: true`, the item's `types` include `.fileURL` but `string(forType: .fileURL)` resolves into `OutgoingImages.cacheRoot`.
  - In `ImageDropResolver`: `aProviderWithThePrivateTypeResolvesToTheOriginal`, using `OutgoingImages.itemProvider` with `removeSettings: true`.
- [ ] **Step 2: Run them. Expected: FAIL.**
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run `GalleryDragPayloadTests` and `EditImageListAppendTests`. Expected: PASS.**
- [ ] **Step 5: Lint gate, then commit** ("B12a: drag images out of every surface; in-app drops keep the original").

---

### Task 10: Show in Finder and one word, Folder

**Files:**
- Modify, "Reveal in Finder" → "Show in Finder" (and the bare "Reveal" → "Show in Finder"):
  - `App/ImageCommands.swift:74`
  - `App/MainWindowCommands.swift:164`
  - `Views/Shared/ImageMetadataPanel.swift:244-245` (`.iconLabel`)
  - `Views/Shared/JobPreviewViews.swift:224`
  - `Views/PreviewPane/GalleryItemDetailView.swift:76`
  - `Views/Settings/SettingsView.swift:167`
  - `Views/Gallery/GalleryCollectionView.swift:1182` (count variant "Show \(n) in Finder", plural)
- Modify: `Views/Gallery/GenerationGalleryView.swift:209-211`: reveal calls `NSWorkspace.shared.activateFileViewerSelecting(urls)` with every selected image when the target is part of the selection
- Modify, "group" → "folder" in user-facing strings only:
  - `GenerationGalleryView.swift:359-360, 507-508, 617, 625` and the `:346` help text
  - `GalleryCollectionView.swift` "New Group…"
  - `App/ImageCommands.swift:104`
  - `App/MainWindowCommands.swift:166`
  - `Views/ParamsPanel/FolderComboBox.swift:78, 90`
  - `Views/Shared/PanelSections.swift:99`
  - `App/FileCommands.swift` (check its 2 hits)
  - Leave prompt-wildcard "group" text (`WildcardExpander`, `ScenarioGenerator`, `ScenarioGeneratorView`): there "group" means a `{a|b}` option group, not a folder.
- Modify: `Stores/GalleryStore+FileOperations.swift`: add `func createBoard(_ name: String, outputDir: String) -> Bool` (refuses `BoardName.problem(name) != nil` and an existing name; creates the directory; rescans)
- Modify: `GenerationGalleryView.confirmNewGroup` (`:894`): with nothing selected, it calls `createBoard`, then selects the board
- Test: `Tests/GalleryFileOperationsTests.swift`, `Tests/KeyboardShortcutCatalogTests.swift`

- [ ] **Step 1: Failing tests:** `createBoardMakesTheFolder`, `createBoardRefusesABadOrTakenName` (`"a/b"`, `".x"`, `"Default"`, an existing name), and the catalog test's expected label "Show in Finder".
- [ ] **Step 2: Run them. Expected: FAIL.**
- [ ] **Step 3: Implement**, renaming the dialog's own state names only where a string literal changes (`showingNewGroup` can stay).
- [ ] **Step 4: Run them. Expected: PASS.** Then `rg -n '"[^"]*\b[Gg]roups?\b[^"]*"' Views App --type swift` lists no folder-sense hits.
- [ ] **Step 5: Lint gate, then commit** ("B12a: Show in Finder everywhere; folders are folders, and New Folder makes one").

---

### Task 11: One image menu model for every surface, and the queue row

**Files:**
- Create: `Views/Shared/ImageMenu/ImageMenuModel.swift` (pure, `nonisolated`)
- Create: `Views/Shared/ImageMenu/ImageMenuNSMenu.swift` (AppKit renderer)
- Create: `Views/Shared/ImageMenu/ImageMenuView.swift` (SwiftUI renderer: `ForEach` over sections, `Divider` between them, `Menu` for submenus, `ShareLink` for `.share`)
- Modify: `Views/Gallery/GalleryCollectionView.swift:1060-1190` (`buildMenu`, `addCullMenuItems`, `addReplayAndSourceItems` are replaced by the model and the renderer), plus the empty-area and "Default" header menus (`:381-387`, `:524-527`) with New Folder…
- Modify: `Views/PreviewPane/GalleryItemDetailView.swift:49-85`, `Views/Shared/JobPreviewViews.swift:204-235`, `Views/PreviewPane/FullSizeImageView.swift:170-183`, `Views/PreviewPane/CompareView.swift:257-269`
- Modify: `App/ImageCommands.swift` ("Remix (new seed)" → "Remix with New Seed", "Move to" → "Move To")
- Modify: `Stores/JobHistoryFile.swift` (`func remove(_ job: PersistedJob)`: removes a terminal job, then saves), `Views/Queue/QueueRowActions.swift` (adds Cancel for pending/running, via the drawer's existing `cancelJob` path passed in as `cancel: (() -> Void)?`, and Remove for terminal; drops Retry All Failed), `Views/Queue/QueueDrawerView.swift` (a footer "Retry All Failed" button beside `PurgeFinishedButton`, shown when any job failed)
- Test: `Tests/ImageMenuModelTests.swift`, plus a `remove` test in the job-store suite (`Tests/FamilyQueuesTests.swift` or wherever `purgeTerminal` is tested)

**Interfaces:**
- Consumes: `ImageShare.menuItem` (Task 8), `OutgoingImage` (Task 6), `GalleryMenuActions.export` (Task 7).
- Produces:

```swift
nonisolated enum ImageMenuSurface { case grid, detail, jobPreview, viewer, compareSelect, compareCandidate }
nonisolated enum ImageMenuAction: Hashable {
    case viewFullSize, copyImage, copyPrompt, copySeed, copyRelativePath, copyAbsolutePath
    case share, export, flag(PickFlag?), rating(Int), compare, makeSelect
    case applySettings, remix, useAsSource, upscale, moveTo(String), newFolder
    case showInFinder, removePromptAndSettings, moveToTrash, showLog, adjustBoxes, close
}
nonisolated struct ImageMenuEntry: Identifiable { let action: ImageMenuAction?; let title: String; let systemImage: String?; let children: [ImageMenuEntry]; var id: String }
nonisolated struct ImageMenuContext {
    var surface: ImageMenuSurface; var count: Int; var hasPrompt, hasSeed, canReplay, hasLog, canAdjustBoxes: Bool
    var sourceTitle: String?; var boards: [String]; var movingBoards: Set<String>; var flag: PickFlag?; var rating: Int
}
nonisolated enum ImageMenuModel { static func sections(for context: ImageMenuContext) -> [[ImageMenuEntry]] }
```

Surface contents (the spec leaves the subsets to the builder; these are decided here):

| Surface | Sections |
|---|---|
| grid | [View Full Size, Copy Image, Copy Info ▸, Share ▸, Export…] [Flag ▸, Rating ▸, Compare] [Apply Settings, Remix with New Seed, Use as Source, Upscale…] [Move To ▸, Show in Finder, Remove Prompt and Settings, Move to Trash] |
| detail | grid's, plus Adjust Boxes… in the replay section, and a last section [Show Log] |
| jobPreview | [Copy Image, Copy Info ▸, Share ▸, Export…] [Apply Settings, Remix with New Seed, Use as Source, Upscale…] [Show in Finder] [Show Log] |
| viewer | [Copy Image, Copy Info ▸, Share ▸, Export…] [Flag ▸, Rating ▸] [Show in Finder] [Close] |
| compareCandidate | [Flag ▸, Rating ▸, Make Select] [Copy Image, Share ▸, Show in Finder] [Close Compare] |
| compareSelect | [Copy Image, Share ▸, Show in Finder] [Close Compare] |

Rules:
- Copy Info ▸ holds Prompt, Seed, Relative Path and Absolute Path. Prompt and Seed are left out when the image lacks them.
- Apply Settings and Remix with New Seed are left out when `!canReplay`.
- Use as Source is left out when `sourceTitle == nil`, and it takes that title.
- A section left empty is dropped.
- With `count > 1`, the titles take counts: "Copy \(n) Images", "Show \(n) in Finder", "Move \(n) Images to Trash".
- Move To ▸ lists Default, a separator, the other boards (a board is left out when `movingBoards == [board]`), a separator, then New Folder….
- System images: Copy Image `doc.on.doc`, Share `square.and.arrow.up`, Move to Trash `trash`. No others.

- [ ] **Step 1: Failing tests:**
  - `gridMenuHasFourSectionsInOrder`, which asserts the titles exactly as in the table.
  - `eachSurfaceMatchesItsTable`, parameterized over the six surfaces.
  - `missingPromptSeedAndReplayAreLeftOut`.
  - `countsAppearInTitles`.
  - `moveToLeavesOutTheOnlyBoardBeingMoved`.
  - `onlyCopyShareAndTrashHaveSymbols`.
  - `removeDropsATerminalJobOnly`: a pending job is not removed.
- [ ] **Step 2: Run them. Expected: FAIL.**
- [ ] **Step 3: Implement** the model and both renderers, then replace each surface's menu. Every renderer maps `ImageMenuAction` to the surface's existing callbacks; no behaviour beyond the table changes. The jscpd budget is why both renderers read the one model.
- [ ] **Step 4: Run `ImageMenuModelTests`, the job-store suite and `GalleryCellAccessibilityTests`. Expected: PASS.** Then build the app. Expected: zero warnings.
- [ ] **Step 5: Lint gate, then commit** ("B12a: one image menu model on every surface; queue rows get Cancel and Remove").

---

### Task 12: The audit document, strings and the whole-branch check

**Files:**
- Modify: `docs/audits/2026-12-hig-audit.md`
- Modify: `Resources/Localizable.xcstrings` (through `scripts/sync-strings.sh`)

- [ ] **Step 1: Update the audit:**
  - Split B12 into B12a (HIG-W6-05, -06, -07, -08, -09, -17, -21, HIG-W9-10) and B12b (HIG-W6-10, -11, -15, -16, -19, -22, -23) in the batches table, with recalculated counts and days.
  - Prefix the B12a rows "**Fixed in #<PR>.**" (fill in once the PR exists).
  - Add a "B12a" line to "Decisions needed": originals keep embedding; the "Remove prompt and settings when sharing" toggle, off by default; Strip kept as Remove Prompt and Settings, because Export is a bulk-first action for this user; ComfyUI chunks kept while embedding is on, dropped when it's off; provenance only on app-made images.
  - Update Status and the "Open after" paragraph.
  - Correct runtime-checklist W6 items 7 and 13 and W9 item 4 to the new expected results.
- [ ] **Step 2: Run `scripts/sync-strings.sh` after a command-line build.** Check that every new string has an entry, and add `one`/`other` variants for the counted titles.
- [ ] **Step 3: Run the full suite:** `xcodebuild … test`. Expected: all pass. Build Debug. Expected: zero warnings.
- [ ] **Step 4: Run the lint gate (both commands). Expected: clean.**
- [ ] **Step 5: Commit** ("HIG audit: B12a done; split B12"). The PR body carries the spec's hand checks 1–8 as a checklist (see the `pr` skill).
