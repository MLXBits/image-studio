import AppKit
import SwiftUI

/// The FLUX panel's Layout section: the bbox canvas over the active mode's boxes
/// and, below it, their cards. In Edit the canvas draws the first reference image.
struct Flux3LayoutSection: View {
    private static let info = "Draw boxes to place elements. Cite a box in the prompt by its tag, like <cat_1>. "
        + "In Edit, the boxes sit on the first reference image, cited as <ref_image_0>: New adds an element, "
        + "Remove takes one out (name its shadow or anything it leaves behind in the prompt), Move shifts one, "
        + "and Keep pins one in place."

    @Bindable var params: ParamsPanelState

    @AppStorage("flux3.layout.boxesExpanded") private var boxesExpanded = true
    /// The last first reference read, kept off the view body. Shown only while its
    /// path is still the first reference.
    @State private var reference: LoadedReference?

    /// The image the Edit canvas draws behind the boxes; nil in Generate.
    private var referencePath: String? {
        params.isEditMode ? params.editImagePaths.first : nil
    }

    private var shownReference: LoadedReference? {
        guard let reference, reference.path == referencePath else { return nil }
        return reference
    }

    var body: some View {
        SectionContainerView(title: "Layout", info: Self.info) {
            VStack(alignment: .leading, spacing: 8) {
                if params.isEditMode, referencePath == nil {
                    Text("Add a reference image to draw edit boxes.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    canvas
                    if !params.activeLayout.isEmpty {
                        CollapsibleSectionCard(
                            title: "Boxes",
                            isExpanded: $boxesExpanded,
                            trailing: {
                                Text(params.activeLayout.count == 1 ? "1 box" : "\(params.activeLayout.count) boxes")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            },
                            content: { boxList }
                        )
                    }
                }
            }
        }
        .task(id: referencePath) { await loadReference() }
    }

    private var canvas: some View {
        let isEdit = params.isEditMode
        let shown = shownReference
        return BBoxEditorView(
            elements: $params.activeLayout,
            outputWidth: shown?.width ?? params.width,
            outputHeight: shown?.height ?? params.height,
            backgroundImage: shown?.image,
            templates: isEdit ? [] : BBoxTemplate.library,
            makeFromTemplate: { box, joined in
                Flux3LayoutElement(tag: Flux3Layout.nextTag(in: joined), desc: box.desc, bbox: box.bbox)
            },
            createForm: { bbox, commit, cancel in
                Flux3CreateForm(
                    isEdit: isEdit, bbox: bbox, existing: params.activeLayout, commit: commit, cancel: cancel
                )
            },
            card: { elementCard($0, context: $1) }
        )
        // Generate and Edit edit different lists: a mode switch starts with no selection.
        .id(isEdit)
        .frame(height: 200)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(Color.secondary.opacity(0.2), lineWidth: 1)
        )
    }

    private var boxList: some View {
        let layout = params.activeLayout
        return VStack(spacing: 6) {
            ForEach(Array(layout.enumerated()), id: \.element.id) { index, element in
                elementCard($params.activeLayout.element(element), context: BBoxCardContext(
                    accentColor: BBoxGeometry.boxColor(at: index, tint: element.canvasTint),
                    isSelected: false,
                    onSelect: {},
                    onTextFocus: {},
                    onRemove: { params.activeLayout.removeAll { $0.id == element.id } },
                    onMoveForward: index < layout.count - 1 ? { swap(element.id, by: 1) } : nil,
                    onMoveBackward: index > 0 ? { swap(element.id, by: -1) } : nil
                ))
            }
        }
    }

    private func elementCard(
        _ element: Binding<Flux3LayoutElement>, context: BBoxCardContext
    ) -> Flux3LayoutElementCard {
        let id = element.wrappedValue.id
        return Flux3LayoutElementCard(
            element: element,
            context: context,
            isEdit: params.isEditMode,
            otherTags: params.activeLayout.filter { $0.id != id }.map(\.tag),
            caption: params.prompt
        ) {
            params.prompt = Flux3Layout.appendingCitation(of: element.wrappedValue.tag, to: params.prompt)
        }
    }

    /// Moves a box one place toward the front (+1) or the back (-1) of the list.
    private func swap(_ id: UUID, by offset: Int) {
        guard let index = params.activeLayout.firstIndex(where: { $0.id == id }),
              params.activeLayout.indices.contains(index + offset) else { return }
        params.activeLayout.swapAt(index, index + offset)
    }

    private func loadReference() async {
        guard let path = referencePath, reference?.path != path else { return }
        let loaded = await LoadedReference.load(path)
        guard !Task.isCancelled else { return }
        reference = loaded
    }
}

/// A reference image and its pixel size, read off the main actor.
nonisolated private struct LoadedReference: Sendable {
    static func load(_ path: String) async -> Self? {
        await Task.detached(priority: .userInitiated) {
            guard let image = NSImage(contentsOfFile: path),
                  let (width, height) = imagePixelSize(at: path), width > 0, height > 0 else { return nil }
            return Self(path: path, image: image, width: width, height: height)
        }.value
    }

    let path: String
    let image: NSImage
    let width: Int
    let height: Int
}
