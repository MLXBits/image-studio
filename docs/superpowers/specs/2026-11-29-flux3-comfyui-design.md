# FLUX 3 on ComfyUI — design

Date: 2026-11-29. Status: approved.

## Intent

FLUX 3 Image Klein (distilled and Base) runs locally and on the warm driver
(#142). This change routes it to ComfyUI too, for text-to-image and edits,
the way FLUX.2 already routes. It also brings the ComfyUI prompt upsampler
that the BFL reference workflow uses, as a per-job option.

## Goals

- A FLUX 3 job runs on ComfyUI when the FLUX backend is set to ComfyUI, a
  server URL is set, and the variant's UNet, CLIP and VAE files are set.
  Otherwise it runs locally, as today.
- Both modes: text-to-image (`t2i`) and edit (`i2e`), with 1 to 10
  references.
- Output on ComfyUI matches local where the two can match: size, steps,
  guidance (Base only), seed.
- A per-job **Upsample prompt** toggle, off by default, that runs the FLUX 3
  prompt upsampler (Qwen3.5 9B through ComfyUI's `TextGenerate`) before
  encoding.

## Non-goals (follow-up PRs)

- **LoRAs.** mflux (`Flux3LoRAMapping`, `--lora`) and ComfyUI
  (`comfy/lora.py`, `Flux3`) both support FLUX 3 LoRAs, but the app drops them
  (`FluxRunnerSpec.appliedLoras`). A later PR adds them to both backends
  together. This PR drops them on ComfyUI as well.
- **Bounding-box layout** (`Flux3LayoutPrompt` + `CreateBoundingBoxes`). This is
  a feature-level change with its own PR. This PR removes those nodes.
- **Local upsampler.** mflux has not ported it (its FLUX 3 README lists it under
  "Not ported": `black-forest-labs/flux-3-image-klein-pup`, 18.8 GB). An mflux
  issue will be raised for it. The toggle is hidden when FLUX 3 runs locally.

## Anti-goals

- A FLUX 3 job set to ComfyUI must never fall back to local silently after the
  routing gate passes. A failed upload, an over-limit reference count, or the
  upsampler turned on with no file set fails the job with a clear message.
- No change to FLUX.2 routing or its templates.
- No per-family store, queue or preview views (the jscpd budget).

## Constraints

- No negative prompt (`sendsNegativePrompt` excludes FLUX 3), no img2img, no
  PiD: the same rules as local.
- mflux allows at most 10 edit references (`MAX_REFERENCES`).
- **FLUX 3 edits take the first reference's size, on both backends.**
  (Revised 2026-11-29 after the end-to-end run.) FLUX 3 builds the edit on
  the reference whose grid matches the output canvas. With the job's size,
  an edit whose size matched another reference copied that reference
  unchanged. BFL's pipeline and mflux default the canvas to the first
  reference. So local runs send no `--width`/`--height` for a FLUX 3 edit,
  ComfyUI samples `ReferenceMultiLatent`'s latent (the first reference at
  about 1 MP), and the panel hides the size picker for FLUX 3 edits. A large
  single reference can come out bigger locally, because mflux keeps up to
  4 MP.
- Base has a CFG branch (guidance defaults to 3.5). Distilled has none (cfg 1).

## Approaches considered

- **A. Plain parity:** remove the upsampler and the layout nodes. This is the
  smallest change, but it gives up a feature the reference workflow relies on.
- **B. Parity plus the upsampler as a per-job toggle (chosen).** This follows
  the Qwen 2.1 enhancer pattern: off by default, its branch is removed from
  the graph when off, and its file is set in Settings.
- **C. B plus bounding-box layout,** reusing the Ideogram bbox editor. This is
  a large UI job, deferred to its own PR.

## Design

1. **Templates:** clean up the four committed exports in
   `Resources/comfy_templates/flux3/` (`t2i-base`, `t2i-distilled`,
   `i2e-base`, `i2e-distilled`).
   - Remove the bbox and layout nodes, `ImageCompare`, the `PreviewAny`
     nodes, the `ComfySwitchNode` and `BatchImagesNode`, and the prompt's
     `PrimitiveStringMultiline`.
   - The deprecated `TextGenerate` becomes `TextGenerateV2`. Its `prompt` is
     a literal and its `thinking` is off. The positive encoder's `text`
     links to its output. (As built: this follows the Qwen enhancer
     template. The plan replaced the switch design.)
   - The edit upsampler's system prompt loses the export's double escaping.
   - Add a `.parammap.json` beside each template.
   - Edits sample `ReferenceMultiLatent`'s third output: the first
     reference's latent, zeroed. This is BFL's own wiring. The unused
     `EmptyFlux2LatentImage` is removed, and edit parammaps carry no size.
   - Base takes cfg from the job's guidance. Distilled stays at cfg 1.
   - The edit templates keep one reference slot: a `LoadImage` going into
     `ReferenceMultiLatent`'s `images.image0` and the upsampler's
     `images.image1`.
2. **Routing:** a FLUX 3 flow key, `flux3/<t2i|i2e>-<base|distilled>`.
   - `AppSettings.runsOnComfy` and `FluxRunnerSpec.comfyGraph` accept FLUX 3.
   - Model files are per variant (`comfyUNet/Clip/Vae[variant.rawValue]`).
   - A custom checkpoint follows its `loadsAs` variant.
   - The Settings FLUX form shows the three file rows for the FLUX 3 variants
     too.
3. **Upsampler:** a new `FluxJob.upsamplePrompt: Bool`, off by default.
   - It is decoded leniently and recorded in the image's sidecar.
   - A toggle in the FLUX params panel shows only when the job is FLUX 3 and
     runs on ComfyUI.
   - Off: the prompt is set as a literal on the encoder's `text`, which
     replaces its link to the upsampler, and `comfyPruneUnreachable` removes
     the upsampler's nodes and its 9B CLIP.
   - On: the edit upsampler also sees every reference, each on its own
     `TextGenerateV2` `images.imageN` input. A batch would crop them all to
     the first reference's shape.
   - Both FLUX 3 variants share one Settings row for the upsampler CLIP file.
   - On with no file set: the job fails with a clear message. The panel
     disables the toggle until the file is set.
4. **References:** the graph builder adds `LoadImage` slots, plus the matching
   `ReferenceMultiLatent` inputs (counted from 0) and upsampler inputs
   (counted from 1), for references 2 to 10. Each reference is uploaded once and reused across seeds. More than 10
   fails the job with `tooManyReferences`.
5. **Tests (Swift Testing, pure logic):**
   - Every parammap target exists in its template.
   - No bbox, layout or preview nodes are left in the templates.
   - The flow key and `runsOnComfy` for each variant and mode, including
     custom checkpoints.
   - The graph with the upsampler on and off, including its nodes being
     removed.
   - Reference slots being added.
   - Base cfg comes from guidance; distilled cfg is 1.
   - Edits sample the first reference's latent, and the job's size is
     never sent.

## Left to the builder

- The parammap keys and the template node IDs, the Settings key for the
  upsampler file, the toggle's label and help text, and the error wording.
- Whether the upsampler's sampling settings stay as exported (they do unless a
  test run shows a problem).
