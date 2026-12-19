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
    /// a copy that is then discarded would be wasted. Duplicates (by adopted path) are skipped,
    /// and an image already listed stays where it is. Returns how many sources the cap left out.
    @discardableResult
    static func appendAdopted(
        _ sources: [String],
        to paths: inout [String],
        maxCount: Int?,
        adopt: (String) -> String
    ) -> Int {
        let listed = paths
        return place(sources.filter { !listed.contains($0) }, at: paths.count, in: &paths, maxCount: maxCount, adopt: adopt)
    }

    /// Puts `sources` at `index`, in order: a drop on a row. A source already in the list
    /// (the row's own drag) moves there and never counts against the cap; a new one is
    /// adopted and inserted while there is room, and a duplicate by adopted path is
    /// skipped. `index` counts before any move, as `move(fromOffsets:toOffset:)` does.
    /// Returns how many sources the cap left out.
    @discardableResult
    static func place(
        _ sources: [String],
        at index: Int,
        in paths: inout [String],
        maxCount: Int?,
        adopt: (String) -> String
    ) -> Int {
        var index = min(max(0, index), paths.count)
        var leftOut = 0
        for source in sources {
            if let from = paths.firstIndex(of: source) {
                paths.move(fromOffsets: [from], toOffset: index)
                index = from < index ? index : index + 1
                continue
            }
            if let maxCount, paths.count >= maxCount {
                leftOut += 1
                continue
            }
            let adopted = adopt(source)
            if !paths.contains(adopted) {
                paths.insert(adopted, at: index)
                index += 1
            }
        }
        return leftOut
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
    /// The row a drag hovers over, which shows where the image will land.
    @State private var rowDropTarget: Int?
    /// The last add that the cap cut short, shown while the list is as it left it.
    @State private var overflow: EditReferenceOverflow?
    /// An add from outside the list (Use as Edit Reference) that the cap cut short. The
    /// list clears it, as its own, at its next add or change.
    var adoptedOverflow: Binding<EditReferenceOverflow?> = .constant(nil)

    private var isFull: Bool {
        maxCount.map { paths.count >= $0 } ?? false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !paths.isEmpty {
                HStack(spacing: 4) {
                    if let maxCount {
                        Text("\(paths.count) of \(maxCount)")
                            .font(.caption2).monospacedDigit().foregroundStyle(.secondary)
                    }
                    Spacer()
                    // As the prompt pickers' Clear. The visible word is the label, so Voice Control can say it.
                    Button("Clear") { paths = [] }
                        .font(.caption2)
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .help("Remove all images")
                }

                VStack(spacing: 4) {
                    ForEach(Array(paths.enumerated()), id: \.offset) { idx, path in
                        row(path: path, index: idx)
                    }
                }
            }

            // At most one is set: each add clears the other's note.
            if let overflow = overflow ?? adoptedOverflow.wrappedValue, overflow.paths == paths, let maxCount {
                capNote(Text("\(overflow.added) of \(overflow.offered) added. Maximum \(maxCount) images."))
            } else if let maxCount, isFull {
                capNote(Text("Maximum \(maxCount) images"))
            }
            if !isFull {
                addButtons
            }
        }
        .imageDropTarget(
            isTargeted: $isDropTargeted, allowsMultiple: true, acceptsNew: !isFull, contains: isListed
        ) { dropped in
            append(dropped)
        } onFailure: {
            pasteError = ImagePasteboard.dropFailed()
        }
        .dropHighlight(isDropTargeted)
        // A note lasts until the list next changes: a removal or a move, then a re-add,
        // could otherwise bring the same list, and an old note, back.
        .onChange(of: paths) { _, now in
            if overflow?.paths != now {
                overflow = nil
            }
            if adoptedOverflow.wrappedValue.map({ $0.paths != now }) == true {
                adoptedOverflow.wrappedValue = nil
            }
        }
        .onChange(of: adoptedOverflow.wrappedValue) { _, new in
            if new != nil {
                overflow = nil
            }
        }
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

    private func capNote(_ text: Text) -> some View {
        text.font(.caption2).foregroundStyle(.secondary)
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
                    .clipShape(RoundedRectangle(cornerRadius: Radius.nestedMinimum))
                    .thumbnailPreview(imagePath: path)
                    .dragsOut(path: path, removeSettings: settings.removeSettingsWhenSharing)
                    .wellThumbnailCommands(
                        path: path, removeSettings: settings.removeSettingsWhenSharing,
                        label: Text("Image \(index + 1): \(URL(fileURLWithPath: path).lastPathComponent)"),
                        onPaste: clipboardHasImage && !isFull ? { paste() } : nil
                    ) { paths.remove(at: index) }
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
        .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: Radius.nestedMinimum))
        // A drop on a row lands there: a row dragged by its thumbnail moves, a new
        // image is inserted before it (HIG-W6-11).
        .imageDropTarget(isTargeted: Binding(
            get: { rowDropTarget == index },
            set: { rowDropTarget = $0 ? index : (rowDropTarget == index ? nil : rowDropTarget) }
        ), allowsMultiple: true, acceptsNew: !isFull, contains: isListed) { dropped in
            add(dropped) { Self.place($0, at: index, in: &paths, maxCount: maxCount, adopt: $1) }
        } onFailure: {
            pasteError = ImagePasteboard.dropFailed()
        }
        .overlay(alignment: .top) {
            if rowDropTarget == index {
                Capsule().fill(Color.accentColor).frame(height: 2).offset(y: -3).allowsHitTesting(false)
            }
        }
    }

    /// Up/down for the row: the way to reorder from the keyboard and VoiceOver.
    /// A mouse can also drag a row's thumbnail onto another row.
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
        add(added) { Self.appendAdopted($0, to: &paths, maxCount: maxCount, adopt: $1) }
    }

    /// Whether the list already holds the image at `path`: a drag of it is a reorder.
    private func isListed(_ path: String) -> Bool {
        paths.contains(path)
    }

    /// Runs one add and, when the cap left images out, says so under the list.
    /// `unconverted` counts images the cap left out before they were converted.
    private func add(_ added: [String], unconverted: Int = 0, _ apply: ([String], (String) -> String) -> Int) {
        let before = paths
        let leftOut = apply(added) { settings.adoptSourceImage($0) } + unconverted
        overflow = EditReferenceOverflow(before: before, after: paths, offered: added.count + unconverted, leftOut: leftOut)
        adoptedOverflow.wrappedValue = nil
    }

    private func browse() async {
        let urls = await SourceImagePanel.choose(
            message: String(localized: "Add reference images for Edit mode.", comment: "Open panel message: Edit references"),
            prompt: String(localized: "Add", comment: "Open panel button"),
            allowsMultiple: true,
            library: settings.outputDir
        )
        // Only as many as there is room for are converted: the rest would be temp files for nothing.
        let room = maxCount.map { max(0, $0 - paths.count) } ?? urls.count
        do {
            let usable = try urls.prefix(room).compactMap { try SourceImageFormat.usablePath(for: $0.path, tempPrefix: pastePrefix) }
            add(usable, unconverted: urls.count - min(room, urls.count)) {
                Self.appendAdopted($0, to: &paths, maxCount: maxCount, adopt: $1)
            }
            if usable.count < min(room, urls.count) {
                pasteError = ImagePasteboard.unreadable()
            }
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

/// An add that the reference cap cut short.
nonisolated struct EditReferenceOverflow: Equatable {
    /// The list as the add left it: the note shows only until it next changes.
    let paths: [String]
    let added: Int
    let offered: Int

    /// The note for an add of `offered` images that took the list from `before` to
    /// `paths`; nil when the cap left none out. Added is counted from the list, so a
    /// duplicate skipped on the way isn't called added.
    init?(before: [String], after paths: [String], offered: Int, leftOut: Int) {
        guard leftOut > 0 else { return nil }
        let listed = Set(before)
        self.paths = paths
        added = paths.count { !listed.contains($0) }
        self.offered = offered
    }
}
