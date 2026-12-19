import SwiftUI

/// Editable card for a single Ideogram caption element: a type-specific text
/// field, a description field (both growing/expanding), a remove button, a
/// type tag, and a bounding-box coordinate tooltip.
///
/// Shared by the structured caption editor's element list and the expanded bbox
/// viewer's side panel so both present elements identically. The bbox viewer
/// additionally passes `accentColor` (the box's canvas shade), `isSelected`, and
/// `onSelect` to tie each card to its rectangle.
struct IdeogramElementCard: View {
    @Binding var element: IdeogramCaptionElement
    var accentColor: Color?
    var isSelected: Bool = false
    var onSelect: (() -> Void)?
    /// Called when one of the card's text editors gains focus. Lets the bbox
    /// viewer select the matching rectangle when the user clicks into a field
    /// (the embedded NSTextView swallows the tap that drives `onSelect`).
    var onTextFocus: (() -> Void)?
    var onRemove: () -> Void
    /// Stacking-order controls (bbox side panel only). Array order is the front/back
    /// order the model reads on overlap. Nil hides the buttons (e.g. single element).
    var onMoveForward: (() -> Void)?
    var onMoveBackward: (() -> Void)?

    @State private var showPalette = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Tints the type tag. The bbox viewer passes the box's per-rectangle shade;
    /// otherwise the letter says the type, in a label colour (HIG-W8-25).
    private var tagColor: Color {
        accentColor ?? .secondary
    }

    /// The tag's backing: a wash of the box's shade, or the neutral chip fill.
    private var tagBackground: AnyShapeStyle {
        accentColor.map { AnyShapeStyle($0.opacity(0.12)) } ?? AnyShapeStyle(.fill.tertiary)
    }

    /// The selection chrome: the box's shade in the bbox viewer, else the accent.
    private var chromeTint: Color {
        accentColor ?? ColorRole.accent
    }

    /// Hex strings for this element's optional color palette (`[]` when unset).
    private var paletteColors: [String] {
        element.colorPalette ?? []
    }

    var body: some View {
        card
            .bboxCardChrome(
                tint: chromeTint, isSelected: isSelected,
                name: element.type == .text ? Text("Text Element") : Text("Object Element"), onSelect: onSelect
            )
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 8) {
            elementRow
            if showPalette {
                Divider()
                elementPaletteSection
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private var elementRow: some View {
        let el = element
        HStack(alignment: .top, spacing: 2) {
            if el.type == .text {
                GrowingPromptField(
                    text: Binding(
                        get: { element.text ?? "" },
                        set: { element.text = $0.isEmpty ? nil : $0 }
                    ),
                    placeholder: "text…",
                    label: "Element text",
                    hint: "The literal text this element renders",
                    minHeight: 38,
                    onFocus: onTextFocus
                )
            }
            GrowingPromptField(
                text: $element.desc,
                placeholder: "description…",
                label: "Element description",
                hint: "Describe this element",
                minHeight: 38,
                onFocus: onTextFocus
            )

            // Fixed spacing + a uniform `IconButtonMetrics.size` slot per row so the
            // action buttons, the type chip, and the bbox icon are evenly distributed.
            VStack(spacing: 4) {
                Button(action: onRemove) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.body)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.iconButton)
                .iconLabel("Remove Element")

                if onMoveForward != nil || onMoveBackward != nil {
                    BBoxZOrderMenu(onMoveForward: onMoveForward, onMoveBackward: onMoveBackward)
                }

                paletteButton

                Text(el.type == .text ? "T" : "O")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(tagColor)
                    .frame(width: 18, height: 18)
                    .background(tagBackground)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.nestedMinimum))
                    .frame(width: IconButtonMetrics.size, height: IconButtonMetrics.size)
                    .help(el.type == .text ? "Text" : "Object")

                if el.bbox.count == 4 {
                    // Coordinates are noise in the list — surface them in a tooltip
                    // on a bounding-box icon instead of a cryptic numeric label.
                    Image(systemName: "viewfinder")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .frame(width: IconButtonMetrics.size, height: IconButtonMetrics.size)
                        .help("Bounding box (0–1000): "
                            + "x \(el.bbox[1])–\(el.bbox[3]), y \(el.bbox[0])–\(el.bbox[2])")
                }
            }
        }
    }

    /// Colour-wheel toggle for the element's palette. Translucent when no colours
    /// are set, full-colour once the element carries a palette. Expands an inline
    /// editor rather than a popover — a popover presented from the bbox overlay
    /// sheet is dismissed the moment the system colour panel becomes key.
    private var paletteButton: some View {
        let hasColors = !paletteColors.isEmpty
        return Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.15)) { showPalette.toggle() }
        } label: {
            Image(systemName: "paintpalette.fill")
                .symbolRenderingMode(hasColors ? .multicolor : .monochrome)
                .font(.body)
                .foregroundStyle(.secondary)
                .opacity(hasColors || showPalette ? 1 : 0.35)
                .frame(width: IconButtonMetrics.size, height: IconButtonMetrics.size)
                .background(
                    RoundedRectangle(cornerRadius: IconButtonMetrics.cornerRadius)
                        .fill(showPalette ? AnyShapeStyle(.fill.secondary) : AnyShapeStyle(.clear))
                )
        }
        .buttonStyle(.iconButton)
        .iconLabel(
            "Element Colors",
            help: hasColors ? "Edit element colors (\(paletteColors.count))" : "Add element colors"
        )
        .accessibilitySelected(showPalette)
    }

    private var elementPaletteSection: some View {
        let binding = Binding<[String]>(
            get: { element.colorPalette ?? [] },
            set: { element.colorPalette = $0.isEmpty ? nil : $0 }
        )
        return VStack(alignment: .leading, spacing: 6) {
            Text("Element Colors")
                .font(.caption)
                .foregroundStyle(.secondary)
            ColorPaletteEditor(colors: binding)
        }
    }
}

extension IdeogramElementCard {
    /// The card as the bbox canvas's side panel builds it.
    init(element: Binding<IdeogramCaptionElement>, context: BBoxCardContext) {
        self.init(
            element: element,
            accentColor: context.accentColor,
            isSelected: context.isSelected,
            onSelect: context.onSelect,
            onTextFocus: context.onTextFocus,
            onRemove: context.onRemove,
            onMoveForward: context.onMoveForward,
            onMoveBackward: context.onMoveBackward
        )
    }
}
