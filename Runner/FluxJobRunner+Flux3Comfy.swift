import Foundation

// MARK: - ComfyUI remote routing (FLUX 3)

extension FluxRunnerSpec {
    /// FLUX 3 edits take up to 10 references, as local mflux does (`MAX_REFERENCES`).
    static let flux3MaxEditRefs = 10
    /// The `comfyClip` key of the FLUX 3 prompt upsampler's CLIP file, shared by both FLUX 3 variants.
    static let flux3UpsamplerClipKey = "flux3.upsampler"

    /// The bundled ComfyUI flow key for a variant + mode, FLUX.2 or FLUX 3, or nil when the variant has none.
    static func comfyFlowKey(variant: FluxModelVariant, hasRefs: Bool) -> String? {
        flux2FlowKey(variant: variant, hasRefs: hasRefs) ?? flux3FlowKey(variant: variant, hasRefs: hasRefs)
    }

    /// The FLUX 3 prompt upsampler's CLIP file is set, so Upsample prompt can run.
    static func flux3UpsamplerReady(settings: AppSettings) -> Bool {
        !(settings.comfyClip[flux3UpsamplerClipKey] ?? "").isEmpty
    }

    /// The FLUX 3 ComfyUI flow key — `flux3/<t2i|i2e>-<base|distilled>` — or nil for any other variant.
    static func flux3FlowKey(variant: FluxModelVariant, hasRefs: Bool) -> String? {
        guard variant.isFlux3 else { return nil }
        return "flux3/\(hasRefs ? "i2e" : "t2i")-\(variant.isDistilled ? "distilled" : "base")"
    }

    /// Writes the job's layout note, if any, to its log.
    static func noteLayout(job: FluxJob) {
        if let note = job.layoutNote {
            job.log += note + "\n"
        }
    }

    /// Remote FLUX 3 graph from the bundled templates. The variant's UNet, CLIP and VAE files must all be set in
    /// Settings, else the job runs on local mflux. With Upsample prompt on, the server's prompt upsampler rewrites
    /// the prompt (an edit's upsampler also sees every reference) before encoding; off, the upsampler branch is
    /// pruned and the prompt goes straight to the encoder. LoRAs chain model-only after the UNet, as mflux applies
    /// them to the transformer only. The negative prompt, img2img and PiD stay off, as on local mflux. A missing
    /// upsampler file, too many references or a failed upload fails the job.
    static func flux3ComfyGraph(job: FluxJob, settings: AppSettings, client: ComfyUIClient) async throws -> ComfyGraph? {
        let variant = job.loadsAs
        let refs = job.isEditMode ? job.editImagePaths : []
        guard let key = flux3FlowKey(variant: variant, hasRefs: !refs.isEmpty),
              let files = settings.comfyFiles(key: variant.rawValue)
        else { return nil }
        noteLayout(job: job)
        // `makeJob` already turns the upsampler off with a layout. A job from elsewhere (a hand-edited
        // history file) can still have both: the upsampler would drop the table, so the layout wins and the
        // log and sidecar record what ran.
        if job.upsamplePrompt, !job.layout.isEmpty {
            job.upsamplePrompt = false
            job.log += "Upsample prompt skipped: layout boxes are on.\n"
        }
        if job.upsamplePrompt, !flux3UpsamplerReady(settings: settings) {
            throw FluxComfyGraphError.noUpsamplerClip
        }
        if refs.count > flux3MaxEditRefs {
            throw FluxComfyGraphError.tooManyReferences(
                model: variant.displayName, got: refs.count, max: flux3MaxEditRefs
            )
        }

        let template = try ComfyTemplate.load(familyFlowKey: key)
        let map = try ComfyParamMap.load(familyFlowKey: key)
        var params: [String: Any] = [
            "seed": 0, // set per seed by the render closure
            "steps": job.steps,
            // Distilled has no CFG branch; Base guides with the job's guidance.
            "cfg": variant.isDistilled ? 1.0 : job.guidance,
            "unet_name": files[0],
            "clip_name": files[1],
            "vae_name": files[2],
            // SaveImage's prefix must be `mlxbits/<family>`: ComfyUI splits it into subfolder + filename.
            "save_subfolder": "mlxbits/flux3",
        ]
        // An edit takes its first reference's size (`FluxJob.followsReferenceSize`): its template samples
        // ReferenceMultiLatent's latent, so only text-to-image has a size.
        if refs.isEmpty {
            params["width"] = job.width
            params["height"] = job.height
        }
        if job.upsamplePrompt {
            params["upsample_prompt"] = job.prompt
            params["upsampler_clip_name"] = settings.comfyClip[flux3UpsamplerClipKey] ?? ""
        } else {
            // A literal replaces the encoder's link to the upsampler, which the prune below then removes.
            params["encoder_prompt"] = job.encodedPrompt
        }
        // Upload once and reuse the server filenames across seeds. A failed upload fails the job.
        var uploaded: [String] = []
        for path in refs {
            try await uploaded.append(client.uploadImage(localPath: path))
        }
        if let first = uploaded.first {
            params["source_image"] = first
        }
        var graph = try template.render(
            map: map, params: params, loras: fluxLoras(job.loras), loraKind: .modelOnly
        )
        try addFlux3References(&graph, names: uploaded.dropFirst(), map: map)
        comfyPruneUnreachable(&graph)
        return .seeded(graph, map: map, totalSteps: job.steps)
    }

    /// Edit references 2…N: a LoadImage each, wired into `ReferenceMultiLatent`'s `images.image<n>` (counted
    /// from 0) and the upsampler's separate `images.image<n>` inputs (counted from 1). Separate upsampler inputs,
    /// not a batch: batching crops every image to the first one's shape.
    private static func addFlux3References(
        _ graph: inout [String: Any],
        names: ArraySlice<String>,
        map: ComfyParamMap
    ) throws {
        guard !names.isEmpty else { return }
        let refLatent = graph.first { ($0.value as? [String: Any])?["class_type"] as? String == "ReferenceMultiLatent" }
        guard let load = map.params["source_image"]?.node, let refLatent = refLatent?.key,
              let upsampler = map.params["upsample_prompt"]?.node
        else { throw ComfyTemplateError.missingNode("LoadImage/ReferenceMultiLatent/TextGenerateV2") }
        try comfyAddReferences(&graph, names: names, loadNode: load, wiring: [
            (refLatent, { "images.image\($0)" }),
            (upsampler, { "images.image\($0 + 1)" }),
        ])
    }
}
