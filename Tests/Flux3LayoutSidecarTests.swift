import Foundation
@testable import MLXBits_Image_Studio
import Testing

@MainActor
struct Flux3LayoutSidecarTests {
    private func box(_ tag: String, desc: String = "a thing", text: String? = nil) -> Flux3LayoutElement {
        Flux3LayoutElement(tag: tag, desc: desc, text: text, bbox: [100, 100, 500, 500])
    }

    private func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private func decode(_ data: Data) throws -> GenerationMetadata {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(GenerationMetadata.self, from: data)
    }

    private func fields(_ elements: [Flux3LayoutElement]?) -> [String] {
        (elements ?? []).map { "\($0.tag)|\($0.desc)|\($0.text ?? "-")|\($0.bbox)" }
    }

    @Test func sidecarWritesLayoutOnlyWhenPresent() throws {
        let empty = try encoder().encode(GenerationMetadata.from(job: FluxJob(prompt: "a cat")))
        let object = try #require(JSONSerialization.jsonObject(with: empty) as? [String: Any])
        #expect(object["layout"] == nil)
        #expect(object["prompt"] as? String == "a cat")

        let full = try encoder().encode(GenerationMetadata.from(job: FluxJob(prompt: "a cat", layout: [box("cat")])))
        let withLayout = try #require(JSONSerialization.jsonObject(with: full) as? [String: Any])
        #expect(withLayout["layout"] != nil)
        #expect(withLayout["prompt"] as? String == "a cat")
    }

    @Test func sidecarRoundTripsLayout() throws {
        let layout = [box("cat", text: "MEOW"), box("dog")]
        let meta = GenerationMetadata.from(job: FluxJob(prompt: "x", layout: layout))
        let back = try decode(encoder().encode(meta))
        #expect(fields(back.layout) == fields(layout))
    }

    @Test func oldSidecarDecodesNilLayout() throws {
        let data = try encoder().encode(GenerationMetadata.from(job: FluxJob(prompt: "x")))
        #expect(try decode(data).layout == nil)
    }

    @Test func replayRestoresIntoModeList() {
        let generate = [box("g")]
        let edit = [box("e")]
        let form = ParamsPanelState()
        form.layout = generate
        form.editLayout = edit

        var meta = GenerationMetadata.from(job: FluxJob(prompt: "x", layout: [box("new")]))
        form.apply(metadata: meta, newSeed: false)
        #expect(fields(form.layout) == fields([box("new")]))
        #expect(fields(form.editLayout) == fields(edit))

        form.layout = generate
        meta = GenerationMetadata.from(job: FluxJob(
            prompt: "x", isEditMode: true, editImagePaths: ["/a.png"], layout: [box("new")]
        ))
        form.apply(metadata: meta, newSeed: false)
        #expect(fields(form.editLayout) == fields([box("new")]))
        #expect(fields(form.layout) == fields(generate))

        meta = GenerationMetadata.from(job: FluxJob(prompt: "x"))
        form.apply(metadata: meta, newSeed: false)
        #expect(form.layout.isEmpty)
        #expect(fields(form.editLayout) == fields([box("new")]))
    }

    @Test func gallerySearchFindsLayoutText() {
        let meta = GenerationMetadata.from(job: FluxJob(
            prompt: "x", layout: [box("zebratag", desc: "striped mammal", text: "HELLOSIGN")]
        ))
        let haystack = GallerySearch.haystack(filename: "a.png", sidecar: .flux(meta))
        #expect(haystack.contains("zebratag"))
        #expect(haystack.contains("striped mammal"))
        #expect(haystack.contains("hellosign"))
    }

    @Test func metadataInfoCountsBoxes() {
        let none = ImageMetadataInfo(flux: GenerationMetadata.from(job: FluxJob()), path: "/a.png")
        #expect(none.layoutBoxCount == nil)
        let two = ImageMetadataInfo(
            flux: GenerationMetadata.from(job: FluxJob(layout: [box("a"), box("b")])), path: "/a.png"
        )
        #expect(two.layoutBoxCount == 2)
    }
}
