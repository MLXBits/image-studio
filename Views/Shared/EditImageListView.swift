import AppKit
import SwiftUI

/// The Edit mode reference list: an ordered, reorderable set of images added by
/// browsing, dropping, or pasting. Order matters to the models (the first image
/// is the primary subject; prompts say "image 1", "image 2"). Shared by the
/// FLUX.2 and Qwen-Image 2.1 panels. Every path goes through
/// `settings.adoptSourceImage(_:)`.
struct EditImageListView: View {
    /// The one adopt-dedupe-cap path for an edit-reference list. Capacity is checked before
    /// each adoption: in the App Store build, adoption copies the file into the library, and
    /// a copy that is then discarded would be wasted. Duplicates (by adopted path) are skipped.
    static func appendAdopted(
        _ sources: [String],
        to paths: inout [String],
        maxCount: Int?,
        adopt: (String) -> String
    ) {
        for source in sources {
            if let maxCount, paths.count >= maxCount {
                break
            }
            let adopted = adopt(source)
            if !paths.contains(adopted) {
                paths.append(adopted)
            }
        }
    }

    @Binding var paths: [String]
    /// Most images the model accepts; nil = no cap.
    var maxCount: Int?
    /// Whether the clipboard holds an image, from the params panel's monitor.
    var clipboardHasImage: Bool
    /// Temp-file prefix for pasted images.
    var pastePrefix: String = "pasted-edit"

    @Environment(AppSettings.self) private var settings
    @State private var isDropTargeted: Bool = false
    @State private var pasteError: AppAlert?

    private var isFull: Bool {
        maxCount.map { paths.count >= $0 } ?? false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                if let maxCount, !paths.isEmpty {
                    Text("\(paths.count) of \(maxCount)")
                        .font(.caption2).monospacedDigit().foregroundStyle(.secondary)
                }
                if !paths.isEmpty {
                    Button {
                        paths = []
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.iconButton)
                    .accessibilityLabel("Remove all images")
                }
            }

            if !paths.isEmpty {
                VStack(spacing: 4) {
                    ForEach(Array(paths.enumerated()), id: \.offset) { idx, path in
                        row(path: path, index: idx)
                    }
                }
            }

            if !isFull {
                addButtons
            }
        }
        .imageDropTarget(isTargeted: $isDropTargeted, allowsMultiple: true, acceptsNew: !isFull) { dropped in
            append(dropped)
        } onFailure: {
            pasteError = ImagePasteboard.dropFailed()
        }
        .dropHighlight(isDropTargeted)
        .errorAlert($pasteError)
        // File ▸ Add Reference Images… and Edit ▸ Paste as Reference Image (HIG-W2-07, HIG-W2-14).
        .focusedSceneValue(\.inputImage, isFull ? nil : InputImageActions(
            chooseTitle: "Add Reference Images…",
            choose: { Task { await browse() } },
            pasteTitle: "Paste as Reference Image",
            paste: clipboardHasImage ? { paste() } : nil
        ))
    }

    private var addButtons: some View {
        HStack(spacing: 6) {
            Button {
                Task { await browse() }
            } label: {
                HStack {
                    Image(systemName: "photo.badge.plus")
                    Text(paths.isEmpty ? "Choose Image…" : "Add Image…")
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .accessibilityLabel("Add reference image")

            if clipboardHasImage {
                Button { paste() } label: {
                    Image(systemName: "doc.on.clipboard")
                        .padding(.vertical, 6)
                        .padding(.horizontal, 4)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                // No key of its own: ⌘V stays Edit ▸ Paste. Edit ▸ Paste as Reference Image has ⇧⌘V.
                .accessibilityLabel("Paste image from clipboard")
                .help("Paste image from clipboard (\(KeyboardShortcutCatalog.pasteImage.symbols))")
            }
        }
    }

    private func row(path: String, index: Int) -> some View {
        HStack(spacing: 8) {
            if paths.count > 1 {
                reorderButtons(index: index)
            }
            if let img = NSImage(contentsOfFile: path) {
                Image(nsImage: img)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 36, height: 36)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .thumbnailPreview(imagePath: path)
                    .dragsOut(path: path, removeSettings: settings.removeSettingsWhenSharing)
            }
            Text(URL(fileURLWithPath: path).lastPathComponent)
                .font(.caption).lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                paths.remove(at: index)
            } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            }
            .buttonStyle(.iconButton)
            .accessibilityLabel("Remove image")
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 6))
    }

    /// Up/down for the row. `onMove` only reorders inside a `List`, which this
    /// compact panel isn't, so a drag handle here did nothing.
    private func reorderButtons(index: Int) -> some View {
        VStack(spacing: 0) {
            Button {
                paths.swapAt(index, index - 1)
            } label: {
                Image(systemName: "chevron.up").font(.caption2)
            }
            .buttonStyle(.iconButtonCompact)
            .disabled(index == 0)
            .accessibilityLabel("Move image \(index + 1) up")
            Button {
                paths.swapAt(index, index + 1)
            } label: {
                Image(systemName: "chevron.down").font(.caption2)
            }
            .buttonStyle(.iconButtonCompact)
            .disabled(index == paths.count - 1)
            .accessibilityLabel("Move image \(index + 1) down")
        }
    }

    /// Adopts and appends new images, skipping duplicates and anything past `maxCount`.
    private func append(_ added: [String]) {
        Self.appendAdopted(added, to: &paths, maxCount: maxCount, adopt: settings.adoptSourceImage)
    }

    private func browse() async {
        let urls = await SourceImagePanel.choose(
            message: String(localized: "Add reference images for Edit mode.", comment: "Open panel message: Edit references"),
            prompt: String(localized: "Add", comment: "Open panel button"),
            allowsMultiple: true,
            library: settings.outputDir
        )
        do {
            try append(urls.compactMap { try SourceImageFormat.usablePath(for: $0.path, tempPrefix: pastePrefix) })
        } catch {
            pasteError = ImagePasteboard.addFailed(error)
        }
    }

    private func paste() {
        do {
            if let path = try ImagePasteboard.pastedImagePath(tempPrefix: pastePrefix) {
                append([path])
            }
        } catch {
            pasteError = ImagePasteboard.pasteFailed(error)
        }
    }
}
