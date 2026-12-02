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
        let json = """
        {"prompt": "x", "negativePrompt": "", "model": "flux2-klein-9b", "customModelRepo": "",
         "customBaseModel": "flux2-klein-9b", "seed": 1, "steps": 4, "guidance": 1.0,
         "width": 1024, "height": 1024, "quantize": 8, "lowRam": false, "imagePath": "",
         "imageStrength": 0.75, "loras": [], "generatedAt": "2026-01-01T00:00:00Z"}
        """
        #expect(try decode(Data(json.utf8)).layout == nil)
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

    @Test func replayDropsBoxesTheSerializerWouldDrop() {
        let good = box("good")
        let outOfGrid = Flux3LayoutElement(tag: "big", desc: "x", bbox: [0, 0, 1200, 500])
        let zeroArea = Flux3LayoutElement(tag: "flat", desc: "x", bbox: [100, 100, 100, 500])
        let form = ParamsPanelState()

        let generate = GenerationMetadata.from(job: FluxJob(prompt: "x", layout: [good, outOfGrid, zeroArea]))
        form.apply(metadata: generate, newSeed: false)
        #expect(fields(form.layout) == fields([good]))

        let move = Flux3LayoutElement(
            tag: "cup", desc: "x", action: .move, bbox: [100, 100, 300, 300], sourceBBox: [500, 500, 700, 700]
        )
        var badSource = move
        badSource.tag = "bad"
        badSource.sourceBBox = [500, 500, 400, 700]
        var noSource = move
        noSource.tag = "none"
        noSource.sourceBBox = nil
        let edit = [good, move, badSource, noSource, outOfGrid]
        form.apply(metadata: GenerationMetadata.from(job: FluxJob(
            prompt: "x", isEditMode: true, editImagePaths: ["/a.png"], layout: edit
        )), newSeed: false)
        #expect(form.editLayout.map(\.tag) == ["good", "cup"])
        // The canvas holds exactly the rows the prompt sends.
        let caption = "x"
        #expect(Flux3Layout.prompt(caption: caption, elements: form.editLayout, isEdit: true)
            == Flux3Layout.prompt(caption: caption, elements: edit, isEdit: true))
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

    @Test func layoutTextReadsOneBoxOrMany() {
        func text(_ count: Int) -> String? {
            let layout = (0 ..< count).map { box("t\($0)") }
            return ImageMetadataInfo(flux: GenerationMetadata.from(job: FluxJob(layout: layout)), path: "/a.png").layoutText
        }
        #expect(text(0) == nil)
        #expect(text(1) == "1 box")
        #expect(text(3) == "3 boxes")
    }
}
