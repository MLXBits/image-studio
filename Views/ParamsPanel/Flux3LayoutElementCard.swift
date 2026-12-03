import SwiftUI

/// One FLUX 3 layout box's card, in the Layout section's list and in the expanded
/// canvas's side panel: the tag with a button that cites it in the prompt, the
/// description, the text to render and, in Edit, the action.
struct Flux3LayoutElementCard: View {
    @Binding var element: Flux3LayoutElement
    let context: BBoxCardContext
    let isEdit: Bool
    /// The other boxes' tags, which a renamed tag must not repeat.
    let otherTags: [String]
    /// The prompt, checked for this box's `<tag>`.
    let caption: String
    let onInsertTag: () -> Void
    /// Called with the old and new tag when a commit renames the box, so the prompt's
    /// citation can follow.
    let onRename: (_ old: String, _ new: String) -> Void

    /// The tag field's text, written to the element (normalized) on Return or when
    /// the field loses focus.
    @State private var tagDraft = ""
    @FocusState private var isTagFocused: Bool

    private var textBinding: Binding<String> {
        Binding(
            get: { element.text ?? "" },
            set: { element.text = $0.isEmpty ? nil : $0 }
        )
    }

    /// The tag the field commits to, including a rename still being typed.
    private var pendingTag: String {
        Flux3Layout.normalizedTag(tagDraft, among: otherTags)
    }

    /// The tag button has nothing to add once the prompt cites the tag being committed.
    private var isPendingTagCited: Bool {
        Flux3Layout.citesTag(pendingTag, in: caption)
    }

    private var actionBinding: Binding<Flux3EditAction> {
        Binding(
            get: { element.action ?? .new },
            set: { element = Flux3Layout.changingAction(of: element, to: $0) }
        )
    }

    var body: some View {
        HStack(alignment: .top, spacing: 4) {
            VStack(alignment: .leading, spacing: 6) {
                tagRow
                GrowingPromptField(
                    text: $element.desc,
                    placeholder: "description…",
                    label: "Box description",
                    hint: "Describe the element in this box",
                    minHeight: 38,
                    onFocus: context.onTextFocus
                )
                GrowingPromptField(
                    text: textBinding,
                    placeholder: "text to render…",
                    label: "Text to render",
                    hint: "Text the element shows, if any",
                    minHeight: 22,
                    onFocus: context.onTextFocus
                )
                if !Flux3Layout.citesTag(element.tag, in: caption) {
                    Text("not in prompt")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            VStack(spacing: 4) {
                Button(action: context.onRemove) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.body)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.iconButton)
                .iconLabel("Remove Box")

                if context.onMoveForward != nil || context.onMoveBackward != nil {
                    BBoxZOrderMenu(onMoveForward: context.onMoveForward, onMoveBackward: context.onMoveBackward)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .bboxCardChrome(
            tint: context.accentColor, isSelected: context.isSelected,
            name: Text("Box \(element.tag)"), onSelect: context.onSelect
        )
        .onAppear { tagDraft = element.tag }
        .onChange(of: element.tag) { _, tag in tagDraft = tag }
        .onChange(of: isTagFocused) { _, focused in
            if focused {
                context.onTextFocus()
            } else {
                commitTag()
            }
        }
    }

    private var tagRow: some View {
        HStack(spacing: 4) {
            TextField("Tag", text: $tagDraft)
                .textFieldStyle(.roundedBorder)
                .font(.system(.caption, design: .monospaced))
                .controlSize(.small)
                .focused($isTagFocused)
                .onSubmit { commitTag() }
                .help("The prompt cites this box as <\(element.tag)>.")

            // The button takes no focus, so a rename still in the field is committed first.
            Button {
                commitTag()
                onInsertTag()
            } label: {
                Image(systemName: "text.append")
                    .font(.caption)
            }
            .buttonStyle(.iconButtonCompact)
            .disabled(isPendingTagCited)
            .iconLabel(
                "Add Tag to Prompt",
                help: isPendingTagCited ? "Already in the prompt" : "Add <\(pendingTag)> to the prompt"
            )

            if isEdit {
                Flux3ActionPicker(action: actionBinding)
                    .pickerStyle(.menu)
                    .controlSize(.small)
                    .fixedSize()
            }
        }
    }

    private func commitTag() {
        let tag = pendingTag
        let old = element.tag
        if tag != old {
            element.tag = tag
            onRename(old, tag)
        }
        tagDraft = tag
    }
}
