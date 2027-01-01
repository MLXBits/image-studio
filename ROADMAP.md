# MLXBits Image Studio — Roadmap

## In progress

### Ideogram 4 — prototype, pending end-to-end validation

The Ideogram 4 UI is complete and shipping: structured-caption editor,
Gemma-assisted caption generation, regional bounding-box layout editor, color
palettes with hex entry, and an FP8/Q8/Q4 precision selector. Generation drives
the `mflux-generate-ideogram4` CLI, which **now ships in released mflux** —
0.18.0 added the CLI, 0.18.1 its stepwise progress — so the upstream blocker is
cleared and jobs no longer fail with "binary not found". What remains before the
prototype label comes off is an end-to-end pass over generation, quantization,
and progress reporting.

## Planned

### Additional mflux models (ERNIE-Image-Turbo)

**Analysis:** [`.claude/plans/one-of-my-image-logical-zephyr.md`](.claude/plans/one-of-my-image-logical-zephyr.md)

mflux supports several image models beyond those we ship. After a value÷effort review, the approved batch was three; **Z-Image and Z-Image Turbo have now shipped** (see below), leaving ERNIE-Image-Turbo next. Qwen-Image-Edit and FIBO are deferred, and FLUX.1-legacy is out of scope (deprecation risk upstream).

Structural note: none of these can use the cheap `FluxModelVariant`-case path — that only works for more **Flux.2** sizes. Every other mflux model uses a different architecture/CLI/encoder, so each is a full "new family" (new `JobRunnerSpec`, `mflux_driver.py` branch, params panel, settings form, `ContentView` wiring). Effort differences come down to how exotic each one's params/modes are.

Next up:

1. **ERNIE-Image-Turbo** — same Krea-2/Z-Image-shaped effort; **smallest footprint of all candidates (q4 ~6.2 GB, q8 ~12 GB)** — the "runs on any Mac" win. Reuses the twin-panel plumbing proven out by Z-Image. CLI `mflux-generate-ernie-image-turbo`.

Deferred: **Qwen-Image-Edit** (~58 GB + net-new multi-image edit UI) and **FIBO** (JSON-native caption editor + ~8 GB companion VLM + multiple modes incl. RMBG background removal).

## Shipped

### FLUX 3 layout boxes

FLUX 3 Generate and Edit take bounding boxes drawn on a canvas shared with the Ideogram 4 editor. Generate places described elements; Edit makes targeted, inpaint-style edits on the first reference (New, Remove, Move, Keep). The app appends BFL's layout table to the prompt, so the same prompt goes to local mflux and to ComfyUI with no template changes. Boxes are tagged (`<cat_1>`) for the caption to cite, saved in the sidecar for Remix, and searchable in the gallery. The prompt upsampler is turned off while boxes are present. Design: `docs/superpowers/specs/2026-11-30-flux3-layout-boxes-design.md`.

### Z-Image & Z-Image Turbo

Alibaba Tongyi's single-stream DiT text-to-image model, shipped as a new
`.zimage` family with **both variants**: the distilled, guidance-free **Z-Image
Turbo** (9-step) and the classifier-free-guidance **base Z-Image** (~50-step,
negative prompt). Full Krea 2 parity — one-shot CLI + warm persistent driver,
LoRA, img2img (image-strength), a BF16/Q8/Q4 precision selector, metadata
sidecars with remix/apply, and a Settings → Models form per variant. Every
precision loads its `mflux-community/z-image-{turbo,base}-mflux-*` repo directly. Drives
`mflux-generate-z-image-turbo` / `mflux-generate-z-image`.

### SeedVR2 upscaler

Diffusion super-resolution as an **"Upscale…" action** on gallery / preview / thumbnail images (not a model-picker family). Scale-factor sheet (2×/3×/4× with live target-dims), softness, 3B/7B, quantize, and a seed control matching the generation panels. Runs the native-MLX `mflux-upscale-seedvr2` via a 4th `JobRunner` family (CLI path, gate-serialized against the generative families). Outputs inherit their source image's family/board so they sit next to the original in the gallery. Settings → Models → Upscale ▸ SeedVR2 holds the remembered defaults.

Known limitation: no on-disk quantized-weights cache — `mflux-save` doesn't support SeedVR2 upstream (no `save_model`), so each run cold-loads fp16 and quantizes in memory. Revisit with an upstream mflux PR if 7B's per-run load proves too heavy.

### Kandinsky ImageSR 2.0 upscaler

A second upscaler, in its own pane of the Upscale sheet: prompt-free, one step, at 1× (adds detail at the same size), 2× or 4×, with Creativity (0–8) setting how much new detail it invents. Runs `mflux-upscale-kandinsky-imagesr` on the pre-quantized `mflux-community/kandinsky-imagesr-2.0[-flash]-mflux-*` repos (4B or Flash 2B), or the 4B on ComfyUI with the nodes ComfyUI 0.50 ships. The 4B runs in 1024 px tiles with 256 px overlap on both paths; Flash sees the whole image. The sheet remembers the last upscaler used and each one's settings.
