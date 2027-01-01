import Foundation
@testable import MLXBits_Image_Studio
import Testing

struct EmbeddedMetadataTests {
    private static func strings(in json: Any) -> [String] {
        switch json {
        case let string as String: [string]
        case let dict as [String: Any]: dict.values.flatMap { strings(in: $0) }
        case let array as [Any]: array.flatMap { strings(in: $0) }
        default: []
        }
    }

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
        #expect(out["prompt"] as? String == "a fox / in snow") // not a path: untouched
        #expect(out["model"] as? String == "mflux-community/flux2")
        #expect(out["url"] as? String == "https://example.com/a")
    }

    /// A sidecar made on another machine names folders this Mac doesn't have.
    @Test func pathsFromAnotherMachineAreRedactedToo() throws {
        let json: [String: Any] = [
            "imagePath": "/home/u/My Pictures/in.png", "customModelRepo": "/mnt/models/My Model",
            "loras": [["path": "~me/x.safetensors"]], "note": "/opt/x/y.png",
            "prompt": "/imagine a fox", "style": "/r", "repo": "mflux-community/flux2",
        ]
        let out = try #require(EmbeddedMetadata.redactingPaths(json) as? [String: Any])
        #expect(out["imagePath"] as? String == "in.png")
        #expect(out["customModelRepo"] as? String == "My Model")
        #expect((out["loras"] as? [[String: Any]])?.first?["path"] as? String == "x.safetensors")
        #expect(out["note"] as? String == "y.png")
        #expect(out["prompt"] as? String == "/imagine a fox")
        #expect(out["style"] as? String == "/r")
        #expect(out["repo"] as? String == "mflux-community/flux2")
    }

    @Test func sourceTypeIsCompositeWhenTheJobTookAnImage() {
        #expect(EmbeddedMetadata.sourceType(of: ["prompt": "x"]) == .trainedAlgorithmicMedia)
        #expect(EmbeddedMetadata.sourceType(of: ["imagePath": ""]) == .trainedAlgorithmicMedia)
        #expect(EmbeddedMetadata.sourceType(of: ["imagePath": "/a.png"]) == .compositeWithTrainedAlgorithmicMedia)
        #expect(EmbeddedMetadata.sourceType(of: ["editImagePaths": ["/a.png"]]) == .compositeWithTrainedAlgorithmicMedia)
        #expect(EmbeddedMetadata.sourceType(of: ["sourcePath": "/a.png"]) == .compositeWithTrainedAlgorithmicMedia)
        #expect(EmbeddedMetadata.sourceType(of: ["family": "seedvr2"]) == .compositeWithTrainedAlgorithmicMedia)
        #expect(EmbeddedMetadata.sourceType(of: ["family": "kandinsky"]) == .compositeWithTrainedAlgorithmicMedia)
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
        // Ten keys: an unsorted encoder matches sorted order by chance about once in 3.6 million.
        let data = try JSONSerialization.data(withJSONObject: [
            "prompt": prompt, "imagePath": "/Users/me/x.png", "a": 1, "z": 2, "m": 3,
            "b": 4, "y": 5, "c": 6, "x": 7, "k": 8,
        ])
        let block = try #require(EmbeddedMetadata.fromSidecar(data, includeSettings: true, creatorTool: "T"))
        let comment = try #require(block.userComment)
        #expect(!comment.contains("/Users/"))
        let back = try #require(JSONSerialization.jsonObject(with: Data(comment.utf8)) as? [String: Any])
        #expect(back["prompt"] as? String == prompt)
        #expect(!comment.contains("\\/"))
        #expect(comment.contains("a/b"))
        let keys = ["a", "b", "c", "imagePath", "k", "m", "prompt", "x", "y", "z"].map { "\"\($0)\":" }
        let positions = keys.compactMap { comment.range(of: $0)?.lowerBound }
        #expect(positions.count == keys.count && positions == positions.sorted())
    }

    @Test func slashLeadingTextThatIsNotAPathIsKept() throws {
        let json: [String: Any] = [
            "a": "/imagine a fox", "b": "/ a fox", "c": "/Users/me/x.png", "d": "/Volumes/Ext/src.png",
        ]
        let out = try #require(EmbeddedMetadata.redactingPaths(json) as? [String: Any])
        #expect(out["a"] as? String == "/imagine a fox")
        #expect(out["b"] as? String == "/ a fox")
        #expect(out["c"] as? String == "x.png")
        #expect(out["d"] as? String == "src.png")
    }

    @Test func logKeyIsDroppedAtEveryDepth() throws {
        let json: [String: Any] = [
            "prompt": "fox", "log": "loading /Users/me/m.safetensors",
            "sourceFlux": ["log": "x /Users/me/y", "seed": 1],
        ]
        let data = try JSONSerialization.data(withJSONObject: json)
        let block = try #require(EmbeddedMetadata.fromSidecar(data, includeSettings: true, creatorTool: "T"))
        let comment = try #require(block.userComment)
        #expect(!comment.contains("\"log\""))
        #expect(!comment.contains("/Users/"))
        #expect(comment.contains("\"seed\""))
    }

    @Test func notAnObjectGivesNil() {
        #expect(EmbeddedMetadata.fromSidecar(Data("[1]".utf8), includeSettings: true, creatorTool: "T") == nil)
    }

    @Test func realUpscaleSidecarLeaksNoAbsolutePath() throws {
        let t0 = Date(timeIntervalSince1970: 0)
        let lora = LoraEntry(path: "/Users/me/loras/x.safetensors")
        let flux = GenerationMetadata(
            prompt: "fox", negativePrompt: "", model: .flux2Klein9B, customModelRepo: "",
            customBaseModel: .flux2KleinBase9B, seed: 1, steps: 20, guidance: 3.5,
            width: 1024, height: 1024, quantize: 8, lowRam: false,
            imagePath: "/Users/me/in.png", imageStrength: 0.5,
            editImagePaths: ["/Users/me/e.png"], loras: [lora], board: nil,
            pidDecode: nil, pidDegradeSigma: nil, generatedAt: t0, startedAt: nil, log: "ran /Users/me/flux.py"
        )
        var upscale = SeedVR2Metadata(
            sourcePath: "/Users/me/out/src.png", model: "seedvr2-3b", scale: 2, softness: 0,
            quantize: 8, seed: 1, width: 2048, height: 2048, board: nil,
            generatedAt: t0, startedAt: nil, log: "ran /Users/me/up.py", sourceFlux: flux
        )
        upscale.family = "seedvr2"
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(upscale)

        let block = try #require(EmbeddedMetadata.fromSidecar(data, includeSettings: true, creatorTool: "T"))
        #expect(block.sourceType == .compositeWithTrainedAlgorithmicMedia)
        let comment = try #require(block.userComment)
        let back = try JSONSerialization.jsonObject(with: Data(comment.utf8))
        #expect(!Self.strings(in: back).contains { $0.hasPrefix("/") || $0.hasPrefix("~/") })
    }
}
