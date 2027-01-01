# Kandinsky ImageSR 2.0 upscaling: design

Date: 2027-01-01.

## Context

mflux 0.26.0 adds `mflux-upscale-kandinsky-imagesr`, a prompt-free, one-step upscaler at 1× (detail enhance, same size), 2× and 4×. The app only has SeedVR2 (2×/3×/4×). The goal is to offer both from the same Upscale sheet, on local mflux and on ComfyUI, and to remember the last upscaler used plus each one's own settings.

**Decided with the user**
- Local sizes: 4B and Flash 2B, starting on 4B. ComfyUI runs the 4B only.
- Kandinsky is its own model family, beside SeedVR2: own queue, file prefix, timings and mflux/ComfyUI switch.

**Findings that shape the work**
- **Creativity is not Softness.** Softness blurs the input (higher = smoother). Creativity (whole numbers 0–8, default 4) sets how much new detail is invented (higher = more). Each upscaler keeps its own slider, wording and saved value; nothing is mapped between them.
- **Tiling must be on for ComfyUI.** The exported workflows have it off, so the 4B sees the whole image at once. That gives a visible wave pattern on large outputs (ComfyUI issue #18566), and Kandinsky's team says to use 1024 px tiles with 256 px overlap. mflux's 4B always tiles this way.
- The "2x" export is identical to the 1x one (scale is still 1). The graph takes scale as an input, so this doesn't block anything.
- No seed: the same input and settings always give the same image. The sheet has no Seed row for Kandinsky.
- Until the bump the app bundled mflux 0.24.0. mflux 0.26 needs transformers ≥5.25, and the app caps it at <5.13. A trial resolve succeeds with transformers 5.27.1, mlx 0.32.5 and mlx-lm 0.32.2, with mlx-vlm at either 0.6.3 or 0.8.6.
- All 12 `mflux-community/kandinsky-imagesr-2.0[-flash]-mflux-*` repos are public. ComfyUI 0.50.0 has every node the graph uses.

The mflux 0.26 bump is its own PR (`build: bump mflux to 0.26.0`); this work branches from it.

## Approaches

1. **Kandinsky as its own model family beside SeedVR2 (chosen).** Its own queue, history file, file prefix,
   timings and mflux/ComfyUI switch. Costs more touchpoints, kept down by sharing the upscale job store,
   sidecar source and display code first.
2. **One "upscaler" family with two engines.** Fewer touchpoints, but both would share one ComfyUI switch and one
   history file, and SeedVR2's on-disk jobs and sidecars would need a migration.
3. **ComfyUI only.** Smallest, but leaves out the local run mflux 0.26 adds.

## Design

Follow the AGENTS.md "add a model family" recipe with these specifics.

### Shared upscale pieces (refactor first, no behaviour change)
CI fails a PR that raises duplication by more than 0.1 points, so share before adding:
- Rename `SeedVR2Source` / `SeedVR2DisplayFields` to `UpscaleSource` / `UpscaleDisplayFields`, and `seedVR2PixelSize` to `orientedPixelSize`. These names are not on disk.
- Add an `UpscaleMetadata` protocol for the `source…` fields. `AnySidecar.replayTarget`, source carry-forward and `ImageMetadataInfo` read it, so upscaling a Kandinsky result with SeedVR2, or the reverse, keeps the original prompt.
- Make `SeedVR2JobStore` a generic `UpscaleJobStore<Job>`. `seedvr2-jobs.json` keeps its name.
- `ModelFamily.upscalers = [.seedvr2, .kandinsky]` and `isUpscaler` replace the single-family checks in `GalleryStore`, `ModelFamily.init(galleryFileName:)`, `GenerationCoordinator.runOrder`, `EmbeddedMetadata` and `ContentView`.

### Model and local run
- `Models/KandinskyJob.swift`: source path, scale (1/2/4), creativity, `isFlash`, quantize (0/8/4), board and output size. Seed is fixed at 0; `uniqueOutputPath` already handles name clashes.
- `Runner/KandinskyJobRunner.swift`, tool `mflux-upscale-kandinsky-imagesr`:
  `--model mflux-community/<stem>-mflux-<bf16|q8|q4> --base-model <stem> --image-path … --upscale-factor N --creativity N --output …`, plus the MLX cache limit when set. It sends no `--quantize`, `--seed` or stepwise folder.
- On disk: family and sidecar tag `kandinsky`, file prefix `kandinsky_`, history `kandinsky-jobs.json`. Results stay with their source image's family and board, as SeedVR2's do.
- Add the tool to `PythonTool` and `Runtime/tools.txt`.

### ComfyUI run
New `Utilities/ComfyUIClient+Kandinsky.swift`, modelled on `ComfyUIClient+SeedVR2.swift` and reusing `uploadImage` and `loaderOptions`:
- Graph: LoadImage → ImageScaleBy (bicubic) → SplitImageToTileList → VAEEncode → SamplerCustomAdvanced (euler, DisableNoise, KandinskyImageSRScheduler) → VAEDecode → ImageMergeTileList → ColorTransfer (wavelet, strength 1, source as reference) → SaveImage. Tiling is always on, with no switch node.
- Tile size per side is `min(1024, side rounded down to a multiple of 16)`, overlap 256. Otherwise a side under 1024 that isn't a multiple of 8 comes back from the VAE smaller, and the merge misplaces it.
- File picking: match `kandinsky` and `imagesr` (one word) in the file's own name. Skip `flash` and `prune`, prefer `int8`. Core ComfyUI can't load the ComfyUI-KandinskySR custom node's `kandinsky_image_sr_…` files ("Could not detect model type"), nor its `kandinsky6_vsr` video ones. VAE: `ae.safetensors`, then a FLUX.1-named file, never FLUX.2.
- A missing model, VAE or scheduler node fails the job with a message saying what to install (ComfyUI 0.50 or later). It never falls back to local.

### Upscale sheet
Replace `SeedVR2UpscaleSheet` with `Views/PreviewPane/UpscaleSheet.swift`, using the segmented control style from Settings:

```
 Upscale                       krea2_1798782750.png
 ───────────────────────────────────────────────────
 [      SeedVR2      |  Kandinsky ImageSR  ]
 Scale                      1024×1024 → 2048×2048
 [ 1× Enhance |     2×     |     4×     ]
 Creativity                                   [ 4 ]
 ──────────●──────────
 Lower stays closer to the original; higher invents more detail.
 Model      [ Flash 2B — fast | 4B — quality ]
 Precision  [ BF16 | 8-bit | 4-bit ]
 ───────────────────────────────────────────────────
                                 Cancel   Upscale
```

- SeedVR2's pane keeps its current rows. Switching panes keeps both panes' edits.
- When Kandinsky is set to ComfyUI, Model and Precision are replaced by a "Runs on ComfyUI (4B)" note.
- New `AppSettings` values, saved on confirm like SeedVR2's: `lastUpscaler` (starts as SeedVR2), `kandinskyScale` (2), `kandinskyCreativity` (4), `kandinskyUseFlash` (false), `kandinskyQuantize` (8). Cancel saves nothing. If 1× was last used, the button reads "Enhance".
- Generalise `ContentView.startUpscale` and the queue inspector: show the upscale queue that is running or previewed.
- Change "Upscale with SeedVR2" tooltips to "Upscale".

### Settings and Models window
- Settings ▸ Models ▸ Upscale: a Kandinsky row whose form has the mflux/ComfyUI picker, server row, matched server files, defaults and reset.
- Models window ▸ Tools: a Kandinsky pane with Flash and 4B at BF16/Q8/Q4, each with Download and Delete. Add `DownloadTarget.kandinsky(isFlash:quantize:)`. Each repo is separate, so there is no shared-VAE handling. Sizes in GB, BF16/Q8/Q4: 4B 8.1/4.4/2.4; Flash 4.2/2.4/1.4.
- "Downloaded" state: add `kandinsky` and `kandinsky-flash` to `DEFINITIONS` in `hf_cache_probe.py` and to `HFCacheVerdictStore`'s requests. `hasCachedWeights` only looks at a repo's root folder, so it can't be used. Count these repos in the disk total.

### Words and docs
Add new strings to `Localizable.xcstrings`; put the brand name in `Terms`. Update `GLOSSARY.md`, `README.md`, `ROADMAP.md` and the SeedVR2-only notes in `AGENTS.md`.

## Verification

**Unit tests (written first)**
- CLI arguments for both sizes and all three precisions; the ComfyUI graph at 1×/2×/4×, including tiling and the creativity value.
- Tile size for sides of 500, 1023, 1024 and 4096; file picking against a real server's list, including the VSR files.
- Job and sidecar round trips, pinned history name, gallery family, and replay through mixed upscale chains.
- Settings: last upscaler and both sets of values survive a reload; old settings files still load.
- Update the existing pinned lists: run order, tools, registry, families.

**Gates:** SwiftFormat and SwiftLint exactly as in AGENTS.md, Python script tests, the full `xcodebuild test`, and a jscpd comparison against `main`.

**Real runs**
- Local: run the bundled CLI on a copy of one image at 1×, 2× and 4× for both sizes; check output size and look for seams. Record peak memory.
- ComfyUI: the same image at 1×, 2× and 4× on the server, checking smooth areas at 4× for the wave pattern, plus one image with odd dimensions. Repeat an identical upscale to confirm a fully cached server run still returns its image.
## Not included
Flash on ComfyUI, adjustable tile size or colour strength, 3× for Kandinsky, and Kandinsky's video upscaler.
