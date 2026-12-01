import AppKit
import SwiftUI

// MARK: - IdeogramCaptionElement + BBoxCanvasElement

extension IdeogramCaptionElement: @MainActor BBoxCanvasElement {
    /// A text element shows its quoted text (`T` while it has none); an object a dot.
    var canvasLabel: String {
        type == .text ? (text.map { "\"\($0)\"" } ?? "T") : "•"
    }

    var canvasTint: BBoxTint {
        type == .text ? .text : .object
    }
}

// MARK: - BBoxEditorView + Ideogram 4

extension BBoxEditorView
    where Element == IdeogramCaptionElement, CreateForm == IdeogramCreateForm, Card == IdeogramElementCard {
    /// The Ideogram 4 canvas: the composition layout library, the type/text/desc
    /// create form, and the caption element card.
    init(
        elements: Binding<[IdeogramCaptionElement]>,
        outputWidth: Int,
        outputHeight: Int,
        isExpanded: Bool = false,
        backgroundImage: NSImage? = nil,
        cameraStyle: Binding<IdeogramCaptionStyle?>? = nil
    ) {
        self.init(
            elements: elements,
            outputWidth: outputWidth,
            outputHeight: outputHeight,
            isExpanded: isExpanded,
            backgroundImage: backgroundImage,
            cameraStyle: cameraStyle,
            templates: BBoxTemplate.library,
            makeFromTemplate: { box, _ in
                IdeogramCaptionElement(type: .obj, bbox: box.bbox, desc: box.desc)
            },
            createForm: { bbox, commit, cancel in
                IdeogramCreateForm(bbox: bbox, commit: commit, cancel: cancel)
            },
            card: { element, context in
                IdeogramElementCard(element: element, context: context)
            }
        )
    }
}
