@testable import MLXBits_Image_Studio
import Testing

/// ``comfyAddReferences(_:names:loadNode:wiring:)``: one LoadImage per extra reference, wired into every
/// consumer under the input name each consumer gives for that reference's 0-based index.
struct ComfyAddReferencesTests {
    private static func graph() -> [String: Any] {
        [
            "L": ["class_type": "LoadImage", "inputs": ["image": "first.png"]],
            "A": ["class_type": "ReferenceMultiLatent", "inputs": ["images.image0": ["L", 0]]],
            "B": ["class_type": "TextGenerateV2", "inputs": ["images.image1": ["L", 0]]],
        ]
    }

    private static func inputs(_ graph: [String: Any], _ id: String) -> [String: Any] {
        (graph[id] as? [String: Any])?["inputs"] as? [String: Any] ?? [:]
    }

    private static func ref(_ value: Any?) -> String? {
        guard let pair = value as? [Any], pair.count == 2, pair[1] as? Int == 0 else { return nil }
        return pair[0] as? String
    }

    @Test func addsOneLoadImagePerExtraName() throws {
        var graph = Self.graph()
        try comfyAddReferences(
            &graph, names: ["x.png", "y.png"], loadNode: "L",
            wiring: [("A", { "images.image\($0)" }), ("B", { "images.image\($0 + 1)" })]
        )
        #expect(Self.inputs(graph, "ref_2")["image"] as? String == "x.png")
        #expect(Self.inputs(graph, "ref_3")["image"] as? String == "y.png")
        #expect((graph["ref_2"] as? [String: Any])?["class_type"] as? String == "LoadImage")
        #expect(Self.ref(Self.inputs(graph, "A")["images.image1"]) == "ref_2")
        #expect(Self.ref(Self.inputs(graph, "A")["images.image2"]) == "ref_3")
        #expect(Self.ref(Self.inputs(graph, "B")["images.image2"]) == "ref_2")
        #expect(Self.ref(Self.inputs(graph, "B")["images.image3"]) == "ref_3")
        #expect(Self.ref(Self.inputs(graph, "A")["images.image0"]) == "L")
    }

    @Test func noExtraNamesLeavesTheGraph() throws {
        var graph = Self.graph()
        try comfyAddReferences(&graph, names: [String](), loadNode: "L", wiring: [("A", { "images.image\($0)" })])
        #expect(graph.count == 3)
        #expect(Self.inputs(graph, "A").count == 1)
    }

    @Test func aMissingLoadNodeThrows() {
        var graph = Self.graph()
        #expect(throws: ComfyTemplateError.missingNode("Z")) {
            try comfyAddReferences(&graph, names: ["x.png"], loadNode: "Z", wiring: [])
        }
    }
}
