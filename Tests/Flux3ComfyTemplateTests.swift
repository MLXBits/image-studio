import Foundation
@testable import MLXBits_Image_Studio
import Testing

/// The four bundled FLUX 3 templates, cleaned from BFL's exports into runnable API graphs: no layout,
/// preview or switch nodes, the encoder fed by the upsampler (pruned when it's off), and edits that sample an
/// empty latent at the job's size.
@Suite("FLUX 3 ComfyUI templates")
struct Flux3ComfyTemplateTests {
    nonisolated static let keys = ["flux3/t2i-base", "flux3/t2i-distilled", "flux3/i2e-base", "flux3/i2e-distilled"]
    nonisolated static let editKeys = ["flux3/i2e-base", "flux3/i2e-distilled"]

    private static func load(_ key: String) throws -> (ComfyTemplate, ComfyParamMap) {
        try (ComfyTemplate.load(familyFlowKey: key), ComfyParamMap.load(familyFlowKey: key))
    }

    private static func target(_ map: ComfyParamMap, _ name: String) throws -> ParamTarget {
        try #require(map.params[name], "\(name) missing from the param map")
    }

    private static func node(_ template: ComfyTemplate, _ id: String) throws -> ComfyNode {
        try #require(template.nodes[id], "node \(id) missing")
    }

    private static func ref(_ value: ComfyInputValue?) -> (String, Int)? {
        guard case let .ref(id, slot) = value else { return nil }
        return (id, slot)
    }

    /// The class of the node a ref input points at, following `ReferenceMultiLatent`'s negative output (1) to its
    /// own `negative` input.
    private static func negativeSourceClass(_ template: ComfyTemplate) throws -> String? {
        let sampler = try #require(template.nodes.values.first { $0.classType == "KSampler" })
        guard var (id, slot) = ref(sampler.inputs["negative"]) else { return nil }
        if let refLatent = template.nodes[id], refLatent.classType == "ReferenceMultiLatent", slot == 1 {
            guard let next = ref(refLatent.inputs["negative"]) else { return nil }
            (id, slot) = next
        }
        return template.nodes[id]?.classType
    }

    @Test(arguments: keys)
    func everyParamTargetExists(key: String) throws {
        let (template, map) = try Self.load(key)
        for (name, target) in map.params {
            let node = try Self.node(template, target.node)
            #expect(node.inputs[target.input] != nil, "\(key): \(name) → \(target.node).\(target.input)")
        }
    }

    @Test(arguments: keys)
    func onlyRunnableNodesRemain(key: String) throws {
        let (template, _) = try Self.load(key)
        let banned: Set = [
            "CreateBoundingBoxes", "Flux3LayoutPrompt", "PreviewAny", "ComfySwitchNode", "ImageCompare",
            "BatchImagesNode", "TextGenerate",
        ]
        for (id, node) in template.nodes {
            #expect(!banned.contains(node.classType), "\(key): \(id) is \(node.classType)")
        }
    }

    @Test(arguments: keys)
    func encoderReadsTheUpsampler(key: String) throws {
        let (template, map) = try Self.load(key)
        let encoder = try Self.target(map, "encoder_prompt")
        let upsampler = try Self.target(map, "upsample_prompt")
        #expect(encoder.input == "text")
        #expect(try Self.node(template, upsampler.node).classType == "TextGenerateV2")
        let source = try Self.ref(Self.node(template, encoder.node).inputs["text"])
        #expect(source?.0 == upsampler.node && source?.1 == 0)
    }

    @Test(arguments: keys)
    func upsamplerThinkingIsOff(key: String) throws {
        let (template, map) = try Self.load(key)
        let upsampler = try Self.node(template, Self.target(map, "upsample_prompt").node)
        #expect(upsampler.inputs["thinking"] == .scalar(.bool(false)))
    }

    @Test(arguments: keys)
    func systemPromptHasNoEscapedNewlines(key: String) throws {
        let (template, map) = try Self.load(key)
        let upsampler = try Self.node(template, Self.target(map, "upsample_prompt").node)
        let (sourceID, _) = try #require(Self.ref(upsampler.inputs["system_prompt"]))
        guard case let .scalar(.string(text)) = try Self.node(template, sourceID).inputs["value"] else {
            Issue.record("\(key): system prompt source has no string value")
            return
        }
        // One literal `\n` is intended: the edit prompt tells the model to write on-image line breaks as `\n`.
        // An escaped paragraph break is the double-escaping bug from the export.
        #expect(!text.contains("\\n\\n"), "\(key): escaped paragraph break")
        #expect(!text.contains("\\\""), "\(key): literal \\\"")
        #expect(text.contains("\n"))
    }

    @Test(arguments: keys)
    func paramMapCoversTheJob(key: String) throws {
        let (_, map) = try Self.load(key)
        for name in [
            "encoder_prompt", "upsample_prompt", "upsampler_clip_name", "seed", "steps", "cfg",
            "unet_name", "clip_name", "vae_name", "save_subfolder",
        ] {
            #expect(map.params[name] != nil, "\(key): \(name)")
        }
        let isEdit = Self.editKeys.contains(key)
        #expect((map.params["source_image"] != nil) == isEdit)
        // An edit takes its first reference's size, so only text-to-image has a size.
        #expect((map.params["width"] != nil) == !isEdit)
        #expect((map.params["height"] != nil) == !isEdit)
    }

    @Test(arguments: editKeys)
    func editSamplesTheFirstReferencesLatent(key: String) throws {
        let (template, map) = try Self.load(key)
        // FLUX 3 edits the reference whose grid matches the canvas: the canvas is the first reference's
        // (ReferenceMultiLatent's third output), as in BFL's template and mflux.
        let refLatentID = try #require(template.nodes.first { $0.value.classType == "ReferenceMultiLatent" }?.key)
        let sampler = try #require(template.nodes.values.first { $0.classType == "KSampler" })
        let latent = Self.ref(sampler.inputs["latent_image"])
        #expect(latent?.0 == refLatentID && latent?.1 == 2)
        #expect(!template.nodes.values.contains { $0.classType == "EmptyFlux2LatentImage" })

        let load = try Self.target(map, "source_image").node
        let refLatent = try Self.node(template, refLatentID)
        #expect(Self.ref(refLatent.inputs["images.image0"])?.0 == load)
        let upsampler = try Self.node(template, Self.target(map, "upsample_prompt").node)
        #expect(Self.ref(upsampler.inputs["images.image1"])?.0 == load)
        #expect(upsampler.inputs["image"] == nil)
    }

    @Test(arguments: ["flux3/t2i-base", "flux3/i2e-base"])
    func baseKeepsARealNegative(key: String) throws {
        let (template, _) = try Self.load(key)
        #expect(try Self.negativeSourceClass(template) == "CLIPTextEncode")
    }

    @Test func distilledEditZeroesTheNegative() throws {
        let (template, _) = try Self.load("flux3/i2e-distilled")
        #expect(try Self.negativeSourceClass(template) == "ConditioningZeroOut")
    }
}
