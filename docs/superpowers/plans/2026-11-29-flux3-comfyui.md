# FLUX 3 on ComfyUI Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Route FLUX 3 Image Klein (distilled and Base) text-to-image and edit jobs to ComfyUI, with an optional per-job prompt upsampler.

**Architecture:** The four staged BFL exports become clean API graphs with parammaps. A new `FluxJobRunner+Flux3Comfy.swift` builds the graph: it renders the template, adds reference slots, and removes the upsampler branch when it's off. This follows the Qwen 2.1 enhancer pattern. `runsOnComfy` and the FLUX Settings form open up to the two FLUX 3 variants. A `FluxJob.upsamplePrompt` flag carries the toggle from the panel to the graph and the sidecar.

**Tech Stack:** Swift 6 (default MainActor isolation), SwiftUI, Swift Testing, ComfyUI API-format JSON.

**Spec:** `docs/superpowers/specs/2026-11-29-flux3-comfyui-design.md`

## Global Constraints

- Work on a new branch `feat/flux3-comfyui` cut from `flux3-staging`. Never delete or rewrite `flux3-staging`.
- `project.yml` needs no change: `Resources/comfy_templates` is already a folder reference.
- No LoRAs, no negative prompt, no img2img and no PiD on FLUX 3, on either backend (`appliedLoras`, `initImagePath` and `usesPidDecode` already decide this; reuse them).
- Edit references: at most **10** (mflux `MAX_REFERENCES`). FLUX.2 keeps its 6.
- Distilled cfg is **1.0**. Base cfg is the job's `guidance`.
- Edit output size is the first reference's size (amended after the end-to-end run; see the spec). Local omits `--width`/`--height` on FLUX 3 edits, and ComfyUI samples `ReferenceMultiLatent`'s third output (`empty_latent`).
- Upsampler is **off by default**. When on with no upsampler file set, the job fails. It never falls back to local after the routing gate passes.
- SaveImage prefix: `mlxbits/flux3` (it must be `mlxbits/<family>`, with exactly one slash).
- Upsampler CLIP Settings key: `"flux3.upsampler"`, stored in `settings.comfyClip`.
- Before every commit, both lint commands from AGENTS.md must pass: `swiftformat --lint --config .swiftformat .` and `swiftlint lint --config .swiftlint.yml --baseline .swiftlint-baseline.json --strict`.
- Run tests with `xcodebuild -project "MLXBits Image Studio.xcodeproj" -scheme "MLXBits Image Studio" test -only-testing:"MLXBits Image StudioTests/<Suite>"`. The full suite runs in Task 6.
- No change to FLUX.2 routing, templates or behavior.

## Review Focus

1. **An edit with the upsampler on and references of different aspect ratios.** The upsampler must see every reference uncropped. That is why the templates use TextGenerateV2's separate `images.imageN` inputs and not `BatchImagesNode`, which crops to the first image. Tested in Task 4 (`upsamplerSeesEveryReferenceSeparately`).
2. **The FLUX backend set to ComfyUI with only FLUX.2 files configured, and a FLUX 3 job submitted.** It must run locally, with no error. Tested in Task 4 (`flux3WithoutFilesRunsLocally`).
3. **The upsampler toggled on, then the backend switched to local before the job runs.** The job runs locally, the flag is cleared and logged, and the sidecar doesn't claim an upsample. Tested in Task 3 (`willRunLocallyClearsUpsample`).
4. **Upsampler off.** The 9B upsampler CLIP must not be in the submitted graph, because ComfyUI would load all 18.8 GB of it. Tested in Task 4 (`upsamplerOffPrunesItsBranch`).
5. **The progress bar while the upsampler generates text.** TextGenerate may emit its own `progress` events. This is a manual check in Task 6: the bar must not read the text generation as denoise steps.

---

### Task 1: Clean FLUX 3 templates and their parammaps

**Files:**
- Modify: `Resources/comfy_templates/flux3/{t2i-base,t2i-distilled,i2e-base,i2e-distilled}.json`
- Create: `Resources/comfy_templates/flux3/{t2i-base,t2i-distilled,i2e-base,i2e-distilled}.parammap.json`
- Test: `Tests/Flux3ComfyTemplateTests.swift`

**Interfaces:**
- Produces: four flow keys, `flux3/t2i-base`, `flux3/t2i-distilled`, `flux3/i2e-base` and `flux3/i2e-distilled`, loadable with `ComfyTemplate.load(familyFlowKey:)` / `ComfyParamMap.load(familyFlowKey:)`.
- Parammap keys (all four files): `encoder_prompt` (positive `CLIPTextEncode.text`), `upsample_prompt` (`TextGenerateV2.prompt`), `upsampler_clip_name` (the upsampler `CLIPLoader.clip_name`), `seed` (`KSampler.seed`), `steps` (`KSampler.steps`), `cfg` (`KSampler.cfg`), `width` and `height` (`EmptyFlux2LatentImage`, text-to-image files only), `unet_name`, `clip_name`, `vae_name`, and `save_subfolder` (`SaveImage.filename_prefix`). Edit files only: `source_image` (`LoadImage.image`).

Edit the JSON with a short Python script in the scratchpad (`json.load`/`json.dump`, indent 2). Node IDs stay as exported.

- [ ] **Step 1: Write the failing tests** in `Tests/Flux3ComfyTemplateTests.swift`, a `@Suite("FLUX 3 ComfyUI templates")`. Parameterize the tests over the four keys:
  - `everyParamTargetExists`: every parammap entry names a node in the template, and that node already has the input.
  - `onlyRunnableNodesRemain`: no node has a `class_type` in `["CreateBoundingBoxes", "Flux3LayoutPrompt", "PreviewAny", "ComfySwitchNode", "ImageCompare", "BatchImagesNode", "TextGenerate"]`.
  - `encoderReadsTheUpsampler`: the `encoder_prompt` node's `text` input is the ref `[<upsample_prompt node>, 0]`.
  - `upsamplerThinkingIsOff`: TextGenerateV2's `thinking == false`.
  - `systemPromptHasNoEscapedNewlines`: the upsampler's `system_prompt` source string contains no literal two-character `\n` and no `\"`.
  - `saveSubfolderParamExists`: `save_subfolder` is in the map.
  - Edit keys only, `editSamplesTheFirstReferencesLatent`: `KSampler.latent_image` is `[<ReferenceMultiLatent>, 2]` and no `EmptyFlux2LatentImage` remains; `ReferenceMultiLatent` has `images.image0` → `[<source_image node>, 0]`; TextGenerateV2 has `images.image1` → the same LoadImage.
  - Base keys only, `baseKeepsARealNegative`: the KSampler's `negative` traces to a `CLIPTextEncode` (through `ReferenceMultiLatent` output 1 on edits).
  - Distilled edit only: the negative traces to `ConditioningZeroOut`.

- [ ] **Step 2: Run the suite and confirm it fails.** Expected: FAIL with `notFound("flux3/t2i-base.parammap.json")`.

- [ ] **Step 3: Clean the t2i templates.**
  - Delete `25`, `26`, `27`, `18:13`, `18:16` and `18:17`.
  - Change `18:11` to `TextGenerateV2`, keeping its inputs. Set `prompt: ""`, keep `clip ← 18:12` and `system_prompt ← 18:14`, and set `thinking: false`.
  - Set `18:4.text ← ["18:11", 0]`.
  - Write each parammap. The targets are `18:4`, `18:11`, `18:12`, `18:7`, `18:6`, `18:1`, `18:2`, `18:3` and `9`.

- [ ] **Step 4: Clean the edit templates.**
  - Delete `18`, `34`, `49`, `50`, `51` and `52`, plus the bbox node (`55` in base, `33` in distilled).
  - Change `47` to `TextGenerateV2` with `prompt: ""` and `images.image1 ← <LoadImage>`. Drop its `image` input.
  - Set `4.text ← ["47", 0]` and `7.latent_image ← ["17", 2]`, and delete node `44` (`EmptyFlux2LatentImage`).
  - In `48.value`, undo one level of escaping, so `\\n` becomes a newline and `\"` becomes `"`. Decode it with `json.loads('"' + s + '"')` and check the result by eye.
  - In `i2e-base`, set KSampler `cfg` to 3.5 and `steps` to 50 (the Base defaults), and set the `9` prefix to anything. The param overrides it.
  - LoadImage is `54` in base and `11` in distilled. UNET is `59` in base and `1` in distilled.

- [ ] **Step 5: Run the suite and confirm it passes.**

- [ ] **Step 6: Lint, then commit** with `feat(comfy): runnable FLUX 3 templates and parammaps`.

### Task 2: Shared reference-slot helper

**Files:**
- Modify: `Utilities/ComfyTemplateExcision.swift` (the "Shared graph edits" section)
- Modify: `Runner/Qwen21JobRunner.swift:222-238` (`addReferences`)
- Test: `Tests/ComfyInsertLorasTests.swift` or a new `Tests/ComfyAddReferencesTests.swift`

**Interfaces:**
- Produces: `func comfyAddReferences(_ graph: inout [String: Any], names: some Collection<String>, loadNode: String, wiring: [(node: String, input: (Int) -> String)]) throws`.
  - For each name at 0-based offset `k`, it adds the node `"ref_\(k + 2)"`, which copies `loadNode` with `inputs = ["image": name]`.
  - For each wiring entry, it sets `entry.input(k + 1)` on `entry.node` to `["ref_\(k + 2)", 0]`. The argument is the reference's 0-based index: the template's own LoadImage is reference 0.
  - It throws `ComfyTemplateError.missingNode(loadNode)` when `loadNode` is absent.

- [ ] **Step 1: Write the failing test** `addsOneLoadImagePerExtraName`. On a three-node graph (LoadImage `L`, consumers `A` and `B`), call it with `names: ["x.png", "y.png"]` and the wiring `[("A", { "images.image\($0)" }), ("B", { "images.image\($0 + 1)" })]`. Expect:
  - `ref_2.inputs.image == "x.png"` and `ref_3.inputs.image == "y.png"`.
  - `A.images.image1 == ["ref_2", 0]` and `A.images.image2 == ["ref_3", 0]`.
  - `B.images.image2 == ["ref_2", 0]`.
  - A call with an empty `names` leaves the graph unchanged.
- [ ] **Step 2: Run it and confirm it fails** (the function isn't defined yet).
- [ ] **Step 3: Implement it, and rewrite Qwen's `addReferences` on top of it.** Qwen's wiring is the encoder `images.image_\(n + 1)` and the enhancer `images.image\(n + 1)`, which keeps today's names `image_2…` and `image2…`. Keep Qwen's own guard and its error message.
- [ ] **Step 4: Run the helper test and `Qwen21ComfyGraphTests`.** Both must pass.
- [ ] **Step 5: Lint, then commit** with `refactor(comfy): share reference-slot insertion`.

### Task 3: `upsamplePrompt` on the job, the sidecar and the local fallback

**Files:**
- Modify: `Models/FluxJob.swift` (the stored property, `init`, `CodingKeys`, the lenient decode, encode, and the copy if there is one)
- Modify: `Utilities/MetadataSidecar.swift` (`GenerationMetadata`: the field and `from(job:)`)
- Modify: `Runner/FluxJobRunner.swift` (add `willRunLocally(job:)`)
- Test: `Tests/Flux3RouteTests.swift` (new) and the existing `Tests/JobCodableTests.swift`

**Interfaces:**
- Produces: `FluxJob.upsamplePrompt: Bool`. Its init parameter is `upsamplePrompt: Bool = false`, and it decodes as `c.lenient(.upsamplePrompt) ?? false`.
- Produces: `GenerationMetadata.upsamplePrompt: Bool?`, written as `job.upsamplePrompt ? true : nil`.
- Produces: `FluxRunnerSpec.willRunLocally(job: FluxJob)`. When `job.upsamplePrompt` is true, it sets the flag to false and appends `"Upsample prompt skipped: local mflux has no FLUX 3 prompt upsampler.\n"` to `job.log`.

- [ ] **Step 1: Write the failing tests.**
  - `upsamplePromptRoundTrips` in JobCodableTests: encode, then decode, and the flag is still `true`. A job JSON without the key decodes as `false`.
  - `willRunLocallyClearsUpsample`: after the hook runs, the flag is `false` and the log contains `"Upsample prompt skipped"`.
  - `sidecarRecordsUpsampleOnlyWhenOn`: `GenerationMetadata.from(job:).upsamplePrompt` is `true` or `nil`.
- [ ] **Step 2: Run them and confirm they fail.**
- [ ] **Step 3: Implement the three changes.**
- [ ] **Step 4: Run them and confirm they pass.**
- [ ] **Step 5: Lint, then commit** with `feat(flux): upsamplePrompt flag on FLUX jobs`.

### Task 4: FLUX 3 graph builder and routing

**Files:**
- Create: `Runner/FluxJobRunner+Flux3Comfy.swift`
- Modify: `Runner/FluxJobRunner.swift:358-488` (dispatch from `comfyGraph`, generalize the error, and the flow-key helper)
- Modify: `Runner/ComfyRoute.swift` (the `.flux` case of `runsOnComfy`)
- Test: `Tests/Flux3ComfyGraphTests.swift` (new), and update `Tests/FluxComfyGraphTests.swift` / `Tests/ComfyRouteTests.swift` where they assert that FLUX 3 stays local

**Interfaces:**
- Consumes: the Task 1 flow keys and parammap keys, Task 2's `comfyAddReferences`, and Task 3's `FluxJob.upsamplePrompt`.
- Produces:
  - `static let flux3MaxEditRefs = 10`
  - `static let flux3UpsamplerClipKey = "flux3.upsampler"`
  - `static func flux3FlowKey(variant: FluxModelVariant, hasRefs: Bool) -> String?`, which returns `"flux3/\(hasRefs ? "i2e" : "t2i")-\(variant.isDistilled ? "distilled" : "base")"` for an `isFlux3` variant and nil otherwise.
  - `static func comfyFlowKey(variant: FluxModelVariant, hasRefs: Bool) -> String?`, which is `flux2FlowKey(...) ?? flux3FlowKey(...)`.
  - `static func flux3ComfyGraph(job: FluxJob, settings: AppSettings, client: ComfyUIClient) async throws -> ComfyGraph?`
- Produces: `FluxComfyGraphError.noUpsamplerClip`, with the text `"Upsample prompt needs the FLUX 3 prompt upsampler's CLIP file, set in Settings ▸ Models ▸ FLUX 3 Image Klein."` `tooManyReferences` gains the model name: `case tooManyReferences(model: String, got: Int, max: Int)` → `"\(model) remote editing supports at most \(max) reference images; this job has \(got)."`

`comfyGraph(job:settings:client:)` hands off to `flux3ComfyGraph` when `job.loadsAs.isFlux3`. `flux3ComfyGraph` runs in this order:
1. The refs are `job.isEditMode ? job.editImagePaths : []`.
2. The files gate returns nil (local).
3. The upsampler-file check throws.
4. The ref-count check throws.
5. Each ref is uploaded once.
6. Render the params, with `cfg = variant.isDistilled ? 1.0 : job.guidance`, `save_subfolder = "mlxbits/flux3"`, width and height only when there are no references, and `source_image` set to the first upload. With the upsampler on, set `upsample_prompt` and `upsampler_clip_name`; with it off, set `encoder_prompt`. Pass `loras: []`.
7. `comfyAddReferences` for uploads 2…N, wired to the `ReferenceMultiLatent` node (`{ "images.image\($0)" }`) and the `TextGenerateV2` node (`{ "images.image\($0 + 1)" }`). Get both node IDs from the parammap's `encoder_prompt` and `upsample_prompt` targets, or look them up by class.
8. `comfyPruneUnreachable`.
9. Return `.seeded(graph, map: map, totalSteps: job.steps)`.

`runsOnComfy`'s `.flux` case becomes `FluxRunnerSpec.comfyFlowKey(variant: variant, hasRefs: false) != nil && comfyFiles(key: variant.rawValue) != nil`.

- [ ] **Step 1: Write the failing tests** in `Flux3ComfyGraphTests`. Copy Qwen's `settings`, `stubClient`, `graph`, `ids(ofClass:)` and `expectNoDanglingRefs` helpers, and use a private `QuietUploadProtocol`.
  - `flowKeys`: `flux3FlowKey(.flux3Klein, false) == "flux3/t2i-distilled"` and `(.flux3KleinBase, true) == "flux3/i2e-base"`; a FLUX.2 variant gives nil; `comfyFlowKey` gives FLUX.2 keys unchanged.
  - `runsOnComfyForFlux3`: with the backend, URL and the three files set for `flux3Klein`, it is true; with no files it is false; a custom job with `loadsAs == .flux3KleinBase` follows the base's files.
  - `flux3WithoutFilesRunsLocally`: with only FLUX.2 files set, `comfyGraph` returns nil.
  - `distilledCfgIsOne` and `baseCfgIsGuidance`: with guidance 4.0, the KSampler `cfg` is 1.0 and 4.0.
  - `t2iSizeAndSteps`: the EmptyFlux2LatentImage is 1344×768, the KSampler steps are 20, and SaveImage `filename_prefix == "mlxbits/flux3"`.
  - `upsamplerOffPrunesItsBranch`: there is no TextGenerateV2 or upsampler CLIPLoader, the encoder `text` is the job prompt, and `expectNoDanglingRefs` passes.
  - `upsamplerOnFeedsTheEncoder`: the TextGenerateV2 `prompt` is the job prompt, its upsampler `clip_name` is the Settings value, and the encoder `text` is a ref to it.
  - `upsamplerOnWithoutFileThrows`: it throws `.noUpsamplerClip`.
  - `editFollowsTheFirstReferencesSize`: an edit job at 896×1152 sends no size, and KSampler `latent_image` refs `ReferenceMultiLatent`'s output 2.
  - `upsamplerSeesEveryReferenceSeparately`: with 3 refs and the upsampler on, there are 3 LoadImage nodes; `ReferenceMultiLatent` has `images.image0…image2`; TextGenerateV2 has `images.image1…image3`; there is no `BatchImagesNode`; there are no dangling refs.
  - `elevenReferencesThrow`: it throws `.tooManyReferences(model: FluxModelVariant.flux3Klein.displayName, got: 11, max: 10)`.
  - `lorasNeverReachTheGraph`: with an enabled `.flux` LoRA on the job, there are no `LoraLoader*` nodes.
- [ ] **Step 2: Run them and confirm they fail.**
- [ ] **Step 3: Implement it.** Update the doc comments that call FLUX 3 "a separate workstream" (`FluxJobRunner.swift` around lines 358–375 and `ComfyRoute.swift`). Fix the FLUX.2 call site and the FLUX.2 tests for the new `tooManyReferences` shape (`model: variant.displayName`).
- [ ] **Step 4: Run the new suite, `FluxComfyGraphTests`, `ComfyRouteTests` and `Flux3ModelRouteTests`.** All must pass.
- [ ] **Step 5: Lint, then commit** with `feat(comfy): FLUX 3 routes to ComfyUI, with an optional prompt upsampler`.

### Task 5: Panel toggle, saved form and replay

**Files:**
- Modify: `Stores/ParamsPanelState.swift` (the property, `routesToComfy`, `snapshot()`, the restore from `settings.lastForms.flux` around line 82, `apply(metadata:newSeed:)`, and `makeJob`)
- Modify: `Stores/LastForms.swift` (`FluxFormState.upsamplePrompt: Bool?`, its init parameter and decode)
- Modify: `App/GenerateAction.swift` (the FLUX generate: set `forms.flux.routesToComfy = settings.runsOnComfy(forms.flux.loadsAs)` before minting jobs, as Qwen does at line 173)
- Modify: `Views/ParamsPanel/ParamsPanelView.swift` (the Prompt section, after `promptEditor`)
- Test: `Tests/LastFormsMigrationTests.swift` and `Tests/Flux3RouteTests.swift`

**Interfaces:**
- Consumes: `FluxJob.upsamplePrompt` and `GenerationMetadata.upsamplePrompt` (Task 3), and `AppSettings.runsOnComfy` (Task 4).
- Produces: `ParamsPanelState.upsamplePrompt: Bool = false` and `ParamsPanelState.routesToComfy: Bool = false`. `makeJob` passes `upsamplePrompt: upsamplePrompt && loadsAs.isFlux3 && routesToComfy`.

- [ ] **Step 1: Write the failing tests.**
  - `makeJobUpsamplesOnlyFlux3OnComfy`: the job flag is true only for FLUX 3 with `routesToComfy`. It is false for FLUX.2, and false for FLUX 3 locally.
  - `replayRestoresUpsample`: `apply(metadata:)` with `upsamplePrompt: true` sets the panel flag; with `nil` it sets `false`.
  - `fluxFormStateDecodesWithoutUpsample`: a saved `FluxFormState` JSON without the key decodes, with `upsamplePrompt == nil`.
- [ ] **Step 2: Run them and confirm they fail.**
- [ ] **Step 3: Implement the state, the saved form, the GenerateAction line, and the toggle.**
  - The toggle reads `Toggle("Upsample prompt", isOn: $params.upsamplePrompt).font(.caption)`.
  - Its help text is `"The server's FLUX 3 prompt upsampler expands the prompt into a detailed caption before encoding. Slower."`
  - Show it only when `params.loadsAs.isFlux3 && settings.runsOnComfy(params.loadsAs)`.
- [ ] **Step 4: Run the tests and confirm they pass.** Build the app. A clean build has zero warnings.
- [ ] **Step 5: Lint, then commit** with `feat(flux): Upsample prompt toggle for FLUX 3 on ComfyUI`.

### Task 6: Settings form for FLUX 3, then the full verification

**Files:**
- Modify: `Views/Settings/ModelDefaultsView+FormKind.swift`: rename the `.flux2` case to `.fluxComfy`, and have `init` pick it for `FluxModelVariant.builtIn.contains(model) || model.isFlux3`. `discoversServerFiles` includes it.
- Modify: `Views/Settings/ModelDefaultsView.swift:254-257` (`formBody`)
- Modify: `Views/Settings/ModelDefaultsView+FluxForm.swift`:
  - Rename `flux2FormContent` → `fluxComfyFormContent`, and update the header comment.
  - Add `ComfyModelFiles` placeholders for FLUX 3: unet `flux3-image-klein-int8-convrot.safetensors` (Base: `flux3-image-klein-base-int8-convrot.safetensors`), clip `qwen3vl_4b_int8_convrot.safetensors`, vae `flux2-vae.safetensors`.
  - For FLUX 3 variants only, add a "Prompt upsampler" section: `comfyFileRow("Upsampler CLIP", \.comfyClip, options: models.clips, placeholder: "qwen3.5_9b_flux3_prompt_upsampler_w4a8.safetensors", key: FluxRunnerSpec.flux3UpsamplerClipKey)`. Its footer reads `"Needed only for Upsample prompt. Both FLUX 3 models share it."`
- Test: `Tests/ModelDefaultsFormKindTests.swift`

- [ ] **Step 1: Update the tests so they fail.** `Kind(.model(.flux3Klein)) == .fluxComfy(.flux3Klein)`, the same for Base, FLUX.2 maps to `.fluxComfy`, and `Kind(.model(.flux3Klein)).discoversServerFiles`. Rename `flux2ShowsTheComfyForm` → `fluxShowsTheComfyForm`.
- [ ] **Step 2: Run them and confirm they fail.**
- [ ] **Step 3: Implement it.** The local branch of the form keeps the same rows FLUX 3 shows today: steps, guidance, quantize, repo and low RAM.
- [ ] **Step 4: Run the full verification.**
  - Both lint commands.
  - `xcodebuild … build`: zero warnings.
  - `xcodebuild … test`: every suite passes.
  - `python3 -m unittest discover -s scripts/tests`: passes.
- [ ] **Step 5: Lint, then commit** with `feat(settings): ComfyUI files and upsampler for FLUX 3`.
- [ ] **Step 6: Hand the manual smoke test to the user.** Agents never quit or relaunch the running app. On the user's ComfyUI server, the user runs:
  - Distilled t2i with the upsampler off.
  - Base t2i with the upsampler on.
  - A distilled edit with 2 refs and the upsampler on.
  - A Base edit with 1 ref.

  Check that the progress bar stays on denoise steps while the upsampler runs (Review Focus 5).
