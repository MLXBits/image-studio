# FLUX 3 LoRAs, local and ComfyUI

## Intent

The FLUX params panel already lists LoRAs for FLUX.3 Klein and Klein Base, but
`FluxRunnerSpec.appliedLoras` drops every one of them. The user picks a LoRA
and the run ignores it. This change sends the enabled LoRAs to FLUX 3 runs on
both backends, as FLUX.2 does.

## Goals

- **Local:** the CLI, the warm driver, and custom FLUX 3 checkpoints all apply
  the enabled, valid `.flux` LoRAs.
- **ComfyUI:** all four FLUX 3 templates (`t2i`/`i2e` × `base`/`distilled`)
  chain those LoRAs between the UNETLoader and the KSampler.
- **Settings:** the FLUX 3 ComfyUI note no longer says LoRAs aren't sent.

## Non-goals

- LoRAs carry no FLUX version (FLUX.2 or FLUX 3). The user picks the right one.
  - **Locally,** mflux usually stops on a mismatched LoRA (no layers applied,
    or a shape mismatch). Layer names that FLUX.2 and FLUX 3 share can still
    apply with only a warning.
  - **On ComfyUI,** a mismatched LoRA renders without it.
  - This is the user's decision, and the same rule already holds between the
    FLUX.2 4B and 9B models.
- Bounding-box layout and a local prompt upsampler are separate work.

## Approaches

1. **Send what's enabled (chosen).** Remove FLUX 3's exclusion. The tagging
   question stays out.
2. **Tag each LoRA as FLUX.2 or FLUX 3, and filter the panel by the
   selected model.** Declined: it changes the library format and the editor
   for a mismatch the user owns.

## Design

- **`appliedLoras(job:)`:** drop the `isFlux3` guard. The filter is enabled,
  valid, and `.flux`, as for FLUX.2. This one function feeds `buildArgs`
  (`--lora-paths`/`--lora-scales`), `driverRequest` (`loraPaths`,
  `loraScales` and the fingerprint) and `accessPaths`. No Python change is
  needed: the driver already passes `lora_paths` to every FLUX family.
- **`flux3ComfyGraph`:** render with `loras: fluxLoras(job.loras)` and
  `loraKind: .modelOnly`. That gives `LoraLoaderModelOnly` nodes chained after
  the UNETLoader, with the tail feeding `KSampler.model`.
  - `flux2Loras` becomes `fluxLoras`, since both generations use it.
  - FLUX.2 keeps `.full`.
- **Settings note:** `comfyPerJobNote(panel: "FLUX")` for every FLUX model.
  The `sendsLoras` parameter goes away: the FLUX form was its only caller
  that passed false.

## Calls I made (yours to correct)

- **Model-only on ComfyUI, not `.full`.**
  - mflux applies FLUX 3 LoRAs to the transformer only, so ComfyUI does the
    same.
  - With the upsampler on, the FLUX 3 graph has two CLIPLoaders, and `.full`
    would have to pick one.
  - Cost if wrong: a LoRA that also trains the text encoder loses that part
    on ComfyUI, as it already does locally.
- **Server LoRA classification gains FLUX 3 tokens.** `flux3`, `flux-3`,
  `flux_3` and `flux.3` go into the `.flux` signature in
  `LoraBaseModelHeuristic`. Without them, a server file such as
  `FLUX-3-Image-Klein-Outpaint.safetensors` lands in "Unclassified" and never
  shows in the FLUX panel on ComfyUI. `klein` stays out, because FLUX.2 Klein
  shares it.

## Tests

- `appliedLoras` keeps FLUX 3 LoRAs for registry and custom FLUX 3 models.
  It still drops disabled, invalid and non-`.flux` LoRAs.
- `buildArgs` for a FLUX 3 job (t2i and edit) carries `--lora-paths` and
  `--lora-scales`. `driverRequest` carries the paths and scales, and its
  fingerprint changes with the LoRA stack.
- For each of the 4 FLUX 3 templates, a rendered graph has `lora_ins_0…N`
  as `LoraLoaderModelOnly`, chained from the UNETLoader, with
  `KSampler.model` reading the tail. With no LoRAs, the graph is unchanged.
- The heuristic matches the FLUX 3 names to `.flux`, and a bare `klein` name
  still doesn't match.
- One end-to-end run on the real ComfyUI server with a FLUX 3 LoRA. The
  outpaint LoRA is a candidate if it's on the server. Never a download.
