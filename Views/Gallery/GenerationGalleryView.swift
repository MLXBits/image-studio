// swiftlint:disable file_length
import AppKit
import SwiftUI

struct GenerationGalleryView: View {
    @Environment(GalleryStore.self) private var gallery
    @Environment(AppSettings.self) private var settings
    @Environment(\.undoManager) private var undoManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Binding var selectedItem: GalleryItem?
    /// Only images produced by this model family are shown.
    var modelFilter: ModelFamily = .flux
    /// Remix or Apply Settings, for an image of any family.
    let onReplay: (AnySidecar, ReplayMode) -> Void
    /// The active family's source-image item, or nil when it has no source input.
    let sourceImage: SourceImageAction?
    var onUpscale: (([String]) -> Void)?
    var onSelectBoard: ((String) -> Void)?
    var onClearPreview: (() -> Void)?
    var onCompare: ((GalleryItem, GalleryItem) -> Void)?
    /// Double-click, Space or Return on an image: the full-size viewer.
    var onOpenFullSize: ((GalleryItem) -> Void)?
    var isFullSizeShowing: Bool = false

    @State private var renamingBoard: String?
    @State private var renameNameDraft: String = ""
    @State private var showingRenameAlert: Bool = false
    @State private var deletingBoard: String?
    @State private var showingBoardDeleteConfirm: Bool = false
    @State private var showingNewGroup: Bool = false
    /// What the New Folder dialog does with the folder: set as it opens.
    @State private var newFolderTarget = NewFolderTarget.selection
    @State private var newGroupName: String = ""
    // Inverted: we store collapsed boards. New boards are not in the set → auto-expanded.
    @State private var collapsedBoards: Set<String> = []
    // Unified selection: all selected items live here (plain click and Cmd+click alike).
    // anchorItemId is the "preview" item shown in the right pane.
    @State private var selection: Set<UUID> = []
    @State private var anchorItemId: UUID?
    /// The last ⇧-click range, so the next one from the same anchor replaces it.
    @State private var lastRange: GalleryRangeSelection?
    /// Set just before a deletion clears the preview, so the preview observer
    /// keeps the surviving selection instead of treating it as an external clear.
    @State private var previewClearedByDeletion = false
    /// Images to select once the rescan lists them: what an undo put back (images,
    /// and those in folders), or images a move just took to their new paths. A
    /// selection made by hand before the rescan lands cancels it.
    @State private var reselectAfterScan: TrashedPaths?
    /// Images whose originals couldn't go to the Trash, so Remove Prompt and
    /// Settings asks before cleaning them with no undo.
    @State private var unkeptStrip: [GalleryItem] = []
    /// Scrolls the grid to images an undo put back.
    @State private var scrollRequest: GalleryScrollRequest?
    // Transient toast: a confirmation (after removing the prompt and settings),
    // or a warning when the store left images alone on purpose (HIG-W4-14).
    @State private var statusMessage: String?
    @State private var statusIsWarning = false
    @State private var statusDismissTask: Task<Void, Never>?
    // Culling filter bar state.
    @State private var searchText: String = ""
    @State private var flagFilter: FlagFilter = .all
    @State private var minRating: Int = 0
    /// Edit ▸ Find (⌘F) sets this to put the cursor in the search field.
    @State private var searchFocused = false
    /// The order inside each folder, kept across launches (HIG-W6-19).
    @AppStorage("gallerySort") private var sortOrder: GallerySort = .newest
    /// Thumbnail size: View ▸ Zoom In and Zoom Out, or a pinch (HIG-W6-19).
    @AppStorage("galleryThumbnailSize") private var thumbnailSize = GalleryThumbnailSize.standard
    /// The grid's width, so a zoom step is one column at the width it is now.
    @State private var gridZoom = GalleryGridZoom()

    /// Store items limited to the selected model family — the source of truth for
    /// everything the gallery displays and navigates (sections, board counts,
    /// adjacency, range selection). Mutating operations still address the full
    /// store by id, so they are unaffected by this filter.
    private var modelItems: [GalleryItem] {
        let items = GallerySearch.filter(
            gallery.items, family: modelFilter, query: searchText,
            flag: flagFilter, minRating: minRating
        )
        // The store keeps newest first, so the default order needs no sort.
        return sortOrder == .newest ? items : GallerySearch.sorted(items, by: sortOrder)
    }

    /// How many images this model family has before the search and filters.
    private var familyItemCount: Int {
        GallerySearch.filter(gallery.items, family: modelFilter, query: "", flag: .all, minRating: 0).count
    }

    /// Whether any culling filter is narrowing the gallery (drives the "clear" affordance).
    private var isFiltering: Bool {
        flagFilter != .all || minRating > 0 || !searchText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// All reject-flagged images in the current model family, across every board —
    /// the target set for "delete all rejects in one pass".
    private var allRejects: [GalleryItem] {
        gallery.rejectedItems(modelFamily: modelFilter)
    }

    /// The same set as `allRejects`, counted without building the array — `body` asks
    /// "how many" in several places and only the delete action needs the items.
    private var rejectCount: Int {
        gallery.rejectedCount(modelFamily: modelFilter)
    }

    private var gallerySections: [GallerySection] {
        GallerySearch.sections(modelItems, boards: gallery.boards, collapsed: collapsedBoards)
    }

    /// The New Group popover, a folder alert or dialog, or Remove Prompt and Settings'
    /// no-undo dialog is up.
    private var isAskingSomething: Bool {
        showingNewGroup || showingRenameAlert || showingBoardDeleteConfirm || !unkeptStrip.isEmpty
    }

    /// Remove Prompt and Settings' no-undo dialog is up while it has targets.
    private var unkeptStripShown: Binding<Bool> {
        Binding(get: { !unkeptStrip.isEmpty }, set: {
            if !$0 {
                unkeptStrip = []
            }
        })
    }

    /// Why the New Folder popover's name can't be created, or nil when it can.
    private var newGroupProblem: String? {
        let trimmed = newGroupName.trimmingCharacters(in: .whitespaces)
        if BoardName.isReserved(trimmed) {
            return String(localized: "“Default” is the library's own folder.", comment: "New Folder popover: reserved name")
        }
        return BoardName.problem(trimmed)
    }

    var body: some View {
        // Two expressions, so the type checker takes the dialogs apart from the gallery.
        galleryContent
            .alert("Rename Folder", isPresented: $showingRenameAlert) {
                TextField("Folder name", text: $renameNameDraft)
                Button("Rename") {
                    let trimmed = renameNameDraft.trimmingCharacters(in: .whitespaces)
                    if let old = renamingBoard,
                       gallery.renameBoard(old, to: trimmed, outputDir: settings.outputDir),
                       collapsedBoards.contains(old) {
                        collapsedBoards.remove(old)
                        collapsedBoards.insert(trimmed)
                    }
                    renamingBoard = nil
                }
                .disabled(!isValidRename(renameNameDraft))
                Button("Cancel", role: .cancel) { renamingBoard = nil }
            } message: {
                Text("Enter a new name for \"\(renamingBoard ?? "")\".")
            }
            // Images go to the Trash at once and ⌘Z brings them back, as in Finder. A
            // folder can hold many images out of sight, so it still asks first.
            .confirmationDialog(
                "Move “\(deletingBoard ?? "")” to the Trash?",
                isPresented: $showingBoardDeleteConfirm,
                titleVisibility: .visible
            ) {
                Button("Move to Trash") {
                    if let board = deletingBoard {
                        if collapsedBoards.contains(board) {
                            collapsedBoards.remove(board)
                        }
                        registerTrashUndo(
                            gallery.deleteBoard(board, outputDir: settings.outputDir),
                            name: String(localized: "Move Folder to Trash", comment: "Edit ▸ Undo action name for a folder trashed")
                        )
                    }
                    deletingBoard = nil
                }
                Button("Cancel", role: .cancel) { deletingBoard = nil }
            } message: {
                let count = boardImageCount(deletingBoard)
                if count == 0 {
                    Text("The empty folder moves to the Trash. You can undo this with ⌘Z.")
                } else {
                    // One literal, so it stays one localizable key.
                    Text("""
                    The folder and its \(count) images, with their settings files, move to the Trash. \
                    You can undo this with ⌘Z.
                    """)
                }
            }
            .confirmationDialog(
                "Remove the prompt and settings without keeping the originals?",
                isPresented: unkeptStripShown,
                titleVisibility: .visible
            ) {
                Button("Remove Prompt and Settings", role: .destructive) {
                    let targets = unkeptStrip
                    unkeptStrip = []
                    stripMetadata(of: targets, keepingOriginals: false)
                }
                Button("Cancel", role: .cancel) { unkeptStrip = [] }
            } message: {
                Text("The originals of \(unkeptStrip.count) images can't go to the Trash on this volume, so this can't be undone.")
            }
    }

    private var galleryContent: some View {
        let sections = gallerySections
        return VStack(spacing: 0) {
            headerRow
                .padding(.horizontal, 8)
                .padding(.vertical, 6)

            filterBar
                .padding(.horizontal, 8)
                .padding(.bottom, 6)

            Divider()

            if selection.count > 1 {
                batchActionBar(boards: sections.map(\.board))
                Divider()
            }

            // Named folders stay listed even when they hold none of this model's
            // images, so the check is on the images: with none to show, the empty
            // state says why (still reading, filtered out, or none yet).
            if sections.isEmpty || modelItems.isEmpty {
                // Fills the column: ContentUnavailableView sizes to its content,
                // and the column would then centre the header with it.
                emptyState
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GalleryCollectionView(
                    sections: sections,
                    selectedItemId: anchorItemId,
                    multiSelectionIds: selection,
                    anchorItemId: anchorItemId,
                    rangeEndId: lastRange?.targetId,
                    scrollRequest: scrollRequest,
                    removeSettings: settings.removeSettingsWhenSharing,
                    thumbnailSize: thumbnailSize,
                    zoom: gridZoom,
                    onSelect: { item in
                        reselectAfterScan = nil
                        lastRange = nil
                        selection = [item.id]
                        anchorItemId = item.id
                        selectedItem = item
                    },
                    onMultiToggle: { item in
                        reselectAfterScan = nil
                        lastRange = nil
                        if selection.contains(item.id) {
                            selection.remove(item.id)
                            if anchorItemId == item.id {
                                let next = GallerySelectionState.nearestSelected(
                                    to: item.id, in: sections.flatMap(\.visibleItems).map(\.id), selection: selection
                                )
                                anchorItemId = next
                                selectedItem = next.flatMap { id in gallery.items.first { $0.id == id } }
                            }
                        } else {
                            selection.insert(item.id)
                            anchorItemId = item.id
                            selectedItem = item
                        }
                    },
                    onRangeSelect: { item in
                        reselectAfterScan = nil
                        rangeSelect(to: item, order: sections.flatMap(\.visibleItems).map(\.id))
                    },
                    onMarquee: { ids, finished in
                        reselectAfterScan = nil
                        marquee(ids, finished: finished)
                    },
                    onSelectAll: {
                        reselectAfterScan = nil
                        selectAll(sections.flatMap(\.visibleItems))
                    },
                    onOpen: { item in onOpenFullSize?(item) },
                    onItemAppear: { item in gallery.loadThumbnail(for: item) },
                    onDeleteRequest: { requestDelete($0) },
                    onDeleteSelection: { deleteSelection() },
                    onCopySelection: { copyImages(selectionInGridOrder()) },
                    onCullFlag: { flag in cullCurrent(flag: flag) },
                    onCullRating: { rating in cullCurrent(rating: rating) },
                    onCompareKey: { startCompare() },
                    onCompareItem: { item in compareItem(item) },
                    onSetFlagItem: { item, flag in setMenuFlag(flag, on: item) },
                    onSetRatingItem: { item, rating in setMenuRating(rating, on: item) },
                    menuActions: { item in menuActions(for: item, scope: .selection, boards: sections.map(\.board)) },
                    onMoveToBoard: { moveToBoard($0, $1) },
                    onMoveItems: { items, board in move(items, to: board) },
                    onNewFolder: { askForNewFolder(.empty) },
                    onToggleSection: { board, all in
                        let expand = collapsedBoards.contains(board)
                        if all {
                            setAllExpanded(expand, boards: sections.map(\.board))
                        } else {
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                                if expand {
                                    collapsedBoards.remove(board)
                                } else {
                                    collapsedBoards.insert(board)
                                }
                            }
                        }
                    },
                    onSetAllExpanded: { expand in setAllExpanded(expand, boards: sections.map(\.board)) },
                    onRenameBoard: { renameFolder($0) },
                    onDeleteBoard: { trashFolder($0) },
                    onEscape: {
                        reselectAfterScan = nil
                        clearSelection(nextItem: nil)
                        onClearPreview?()
                    },
                    onThumbnailStep: { stepThumbnails($0) }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onDisappear { gridZoom.clear() }
            }
        }
        .overlay(alignment: .bottom) { statusToast }
        // Image ▸ Move Rejected Images to Trash (⌘⌫) reads this; nil disables it.
        .focusedSceneValue(\.deleteRejects, rejectCount > 0 ? DeleteRejectsAction(perform: deleteAllRejects) : nil)
        .focusedSceneValue(\.findInGallery, FindInGalleryAction { searchFocused = true })
        .focusedSceneValue(\.galleryZoom, GalleryZoomActions(
            larger: gridZoom.canZoomIn ? { stepThumbnails(1) } : nil,
            smaller: gridZoom.canZoomOut ? { stepThumbnails(-1) } : nil
        ))
        .focusedSceneValue(\.galleryMenu, menuActions(boards: sections.map(\.board)))
        .focusedSceneValue(\.newGroup, isAskingSomething ? nil : MenuBarAction { askForNewFolder(.selection) })
        .focusedSceneValue(\.galleryItemMenu, isAskingSomething ? nil : GalleryItemMenu { item in
            menuActions(for: item, scope: .item, boards: sections.map(\.board))
        })
        .onAppear { loadCollapsedBoards() }
        .onChange(of: selectedItem?.id) { _, newId in
            guard let id = newId else {
                let cleared = GallerySelectionState(
                    selection: selection,
                    anchorId: anchorItemId,
                    selectedId: nil
                ).previewCleared(byDeletion: previewClearedByDeletion)
                previewClearedByDeletion = false
                selection = cleared.selection
                anchorItemId = cleared.anchorId
                return
            }
            guard anchorItemId != id else { return }
            selection = [id]
            anchorItemId = id
        }
        .onChange(of: gallery.isScanning) { _, scanning in
            guard !scanning, let restored = reselectAfterScan else { return }
            reselectAfterScan = nil
            reselect(restored)
        }
        .onChange(of: collapsedBoards) { _, newValue in
            settings.galleryCollapsedBoards = newValue.sorted()
        }
        .modifier(GalleryErrorAlerts())
        // Images left alone on purpose: a toast, not a modal (HIG-W4-14).
        .onChange(of: gallery.refusal) { _, refusal in
            guard let refusal else { return }
            showStatus(refusal, warning: true)
            gallery.refusal = nil
        }
    }

    // MARK: - Header

    private var headerRow: some View {
        HStack {
            // The gallery and its search cover only the active model (HIG-W6-16).
            Text("\(modelFilter.displayName) Gallery")
                .font(.caption).fontWeight(.medium).foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer()
            Button { askForNewFolder(.selection) } label: {
                Image(systemName: "plus").font(.caption)
            }
            .buttonStyle(.iconButtonCompact)
            .help("New folder")
            .accessibilityLabel("New folder")
            .popover(isPresented: $showingNewGroup) { newGroupPopover }
        }
    }

    // MARK: - Filter / culling bar

    private var filterBar: some View {
        HStack(spacing: 6) {
            // The model's name is in the header just above; in the placeholder it was cut off.
            SearchField(
                String(localized: "Search", comment: "Gallery search placeholder"),
                text: $searchText, isFocused: $searchFocused, recentsAutosaveName: "GallerySearch"
            )

            flagFilterMenu
            ratingFilterMenu
            sortMenu
            if isFiltering {
                Button { clearFilters() } label: {
                    Image(systemName: "line.3.horizontal.decrease.circle.fill")
                        .font(.caption)
                }
                .buttonStyle(.iconButtonCompact).foregroundStyle(.secondary)
                .help("Clear filters")
                .accessibilityLabel("Clear filters")
            }
            if rejectCount > 0 {
                Button(role: .destructive) { deleteAllRejects() } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "trash")
                        Text("\(rejectCount)")
                    }
                    .font(.caption)
                    .frame(height: IconButtonMetrics.compact)
                    .padding(.horizontal, 7)
                    .contentShape(Rectangle())
                    .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
                }
                .buttonStyle(.plain).foregroundStyle(.red)
                .help("Move the \(rejectCount) rejected images to the Trash (\(KeyboardShortcutCatalog.deleteRejected.symbols))")
                .accessibilityLabel("Move \(rejectCount) rejected images to the Trash")
            }
        }
        // No box of its own: the search field draws the system's, and an active
        // filter shows in its menu's accent glyph and the Clear Filters button.
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sort", selection: $sortOrder) {
                ForEach(GallerySort.allCases) { order in
                    Text(order.label).tag(order)
                }
            }
            .pickerStyle(.inline)
        } label: {
            Image(systemName: "arrow.up.arrow.down")
                .font(.caption)
                .foregroundStyle(sortOrder == .newest ? Color.secondary : Color.accentColor)
                .iconMenuLabel(IconButtonMetrics.compact)
        }
        .menuStyle(.borderlessButton).fixedSize()
        .help("Sort images")
        .accessibilityLabel("Sort: \(Text(sortOrder.label))")
    }

    private var flagFilterMenu: some View {
        Menu {
            Picker("Flag", selection: $flagFilter) {
                ForEach(FlagFilter.allCases) { option in
                    Label(option.label, systemImage: option.systemImage).tag(option)
                }
            }
            .pickerStyle(.inline)
        } label: {
            Image(systemName: flagFilter.systemImage)
                .font(.caption)
                .foregroundStyle(flagFilter == .all ? Color.secondary : Color.accentColor)
                .iconMenuLabel(IconButtonMetrics.compact)
        }
        .menuStyle(.borderlessButton).fixedSize()
        .help("Filter by pick/reject flag")
        .accessibilityLabel("Flag filter: \(flagFilter.label)")
    }

    private var ratingFilterMenu: some View {
        Menu {
            Picker("Minimum rating", selection: $minRating) {
                Text("Any rating").tag(0)
                ForEach(1 ... 5, id: \.self) { stars in
                    Text(String(repeating: "★", count: stars) + " & up").tag(stars)
                }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 1) {
                Image(systemName: minRating > 0 ? "star.fill" : "star")
                    .font(.caption)
                if minRating > 0 {
                    Text("\(minRating)+").font(.caption2)
                }
            }
            .foregroundStyle(minRating > 0 ? Color.accentColor : Color.secondary)
            // Width is content-driven (icon, or icon + "3+"), so only the height is
            // pinned to the compact metric.
            .frame(minWidth: IconButtonMetrics.compact, minHeight: IconButtonMetrics.compact)
            .padding(.horizontal, 3)
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton).fixedSize()
        .help("Filter by minimum star rating")
        .accessibilityLabel(minRating > 0 ? "Rating filter: \(minRating) stars and up" : "Rating filter: any")
    }

    // MARK: - Status toast

    @ViewBuilder
    private var statusToast: some View {
        if let statusMessage {
            HStack(spacing: 6) {
                Image(systemName: statusIsWarning ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(statusIsWarning ? .yellow : .green)
                    .accessibilityHidden(true)
                Text(statusMessage)
                    .font(.caption)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            // A warning wraps to a few lines in a narrow gallery: a capsule's ends would cut its corners.
            .background(.regularMaterial, in: toastShape)
            .overlay(toastShape.strokeBorder(Color.secondary.opacity(0.2)))
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
        }
    }

    /// A one-line confirmation keeps its capsule look (half its ~32pt height); a
    /// warning gets corners its wrapped lines fit inside.
    private var toastShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: statusIsWarning ? 10 : 16, style: .continuous)
    }

    // MARK: - New group popover

    private var newGroupPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("New Folder").font(.headline)
            TextField("Folder name", text: $newGroupName)
                .textFieldStyle(.roundedBorder)
                .frame(width: 200)
                .onSubmit { confirmNewGroup() }
            if let problem = newGroupProblem {
                Text(problem)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .frame(width: 200, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("Cancel") { showingNewGroup = false; newGroupName = "" }
                Spacer()
                Button("Create") { confirmNewGroup() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!isValidNewGroup(newGroupName))
            }
        }
        .padding()
    }

    // MARK: - Empty state

    /// "Reading library…" while the first scan runs, "No results" with a way out
    /// when the filters hide every image, and "No images yet" only when this
    /// model really has none (HIG-W5-07, HIG-W5-08).
    @ViewBuilder private var emptyState: some View {
        if gallery.isScanning, gallery.items.isEmpty {
            // A large library, or one on a slow drive, takes a while to read.
            VStack(spacing: 12) {
                ProgressView()
                Text("Reading library…")
                    .font(.callout).foregroundStyle(.secondary)
            }
        } else if isFiltering, familyItemCount > 0 {
            ContentUnavailableView {
                Label("No Matching Images", systemImage: "line.3.horizontal.decrease.circle")
            } description: {
                Text(familyItemCount == 1
                    ? "The search or filters hide the only image."
                    : "The search or filters hide all \(familyItemCount) images.")
            } actions: {
                Button("Clear Filters") { clearFilters() }
            }
        } else {
            ContentUnavailableView(
                "No Images Yet", systemImage: "photo.stack",
                description: Text("Images you make with this model appear here.")
            )
        }
    }

    // MARK: - Helpers

    /// Batch action bar (shown only when 2+ items selected). The Move menu's board
    /// list arrives from `body` as `sections.map(\.board)`, so the bar doesn't
    /// trigger another filtered `modelItems` pass.
    private func batchActionBar(boards: [String]) -> some View {
        // One set of share items for both layouts.
        let shared = shareItems(of: gallery.items.filter { selection.contains($0.id) })
        // Prefer the labelled layout; fall back to icon-only when the pane is too
        // narrow to fit the labels without wrapping.
        return ViewThatFits(in: .horizontal) {
            batchActionBarContent(showLabels: true, boards: boards, shareItems: shared)
            batchActionBarContent(showLabels: false, boards: boards, shareItems: shared)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.accentColor.opacity(0.06))
    }

    private func batchActionBarContent(showLabels: Bool, boards: [String], shareItems: [OutgoingImage]) -> some View {
        let labelStyle = AdaptiveLabelStyle(showTitle: showLabels)

        // AdaptiveLabelStyle drops the titles when the bar is narrow, turning these into
        // icon-only buttons — so the label needs a real target in both states.
        let minWidth: CGFloat? = showLabels ? nil : IconButtonMetrics.size

        return HStack(spacing: 8) {
            Text("\(selection.count) selected")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize()
                .layoutPriority(showLabels ? 0 : 1)
            Spacer(minLength: 8)
            Button { startCompare() } label: {
                Label("Compare", systemImage: "rectangle.split.2x1")
                    .font(.caption).labelStyle(labelStyle)
                    .frame(minWidth: minWidth, minHeight: IconButtonMetrics.size)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless).help("Compare two images side by side (c)")

            Button {
                let paths = gallery.items
                    .filter { selection.contains($0.id) }
                    .map(\.path)
                onUpscale?(paths)
            } label: {
                Label("Upscale", systemImage: "arrow.up.left.and.arrow.down.right")
                    .font(.caption).labelStyle(labelStyle)
                    .frame(minWidth: minWidth, minHeight: IconButtonMetrics.size)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless).help("Upscale all selected images with SeedVR2")

            Menu {
                ForEach(boards, id: \.self) { board in
                    Button(board) { batchMove(to: board) }
                }
                Divider()
                Button("New Folder…") { askForNewFolder(.selection) }
            } label: {
                Label("Move", systemImage: "folder")
                    .font(.caption).labelStyle(labelStyle)
                    .frame(minWidth: minWidth, minHeight: IconButtonMetrics.size)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton).fixedSize()
            .help("Move the selected images to a folder")

            Button {
                stripMetadata(of: gallery.items.filter { selection.contains($0.id) })
            } label: {
                Image(systemName: "tag.slash").font(.caption)
            }
            .buttonStyle(.iconButton).foregroundStyle(.secondary)
            .iconLabel(
                "Remove Prompt and Settings",
                help: "Remove the prompt and settings from the selected images. The AI-generated tag stays."
            )

            Button {
                exportImages(gallery.items.filter { selection.contains($0.id) })
            } label: {
                Image(systemName: "square.and.arrow.up.on.square").font(.caption)
            }
            .buttonStyle(.iconButton).foregroundStyle(.secondary)
            .iconLabel("Export", help: "Export the selected images")

            ShareLink(items: shareItems) {
                SharePreview($0.previewName)
            } label: {
                Image(systemName: "square.and.arrow.up").font(.caption)
            }
            .buttonStyle(.iconButton).foregroundStyle(.secondary)
            .iconLabel("Share", help: "Share the selected images")

            Button(role: .destructive) { deleteSelection() } label: {
                Image(systemName: "trash").font(.caption)
            }
            .buttonStyle(.iconButton).foregroundStyle(.red)
            .help("Move the selected images to the Trash")
            .accessibilityLabel("Move to Trash")

            Button { clearSelection(nextItem: nil) } label: {
                Image(systemName: "xmark").font(.caption)
            }
            .buttonStyle(.iconButton).foregroundStyle(.secondary)
            .help("Clear selection")
            .accessibilityLabel("Clear selection")
        }
        .lineLimit(1)
    }

    /// One column fewer (+1) or more (−1) at the grid's width now (HIG-W6-19).
    private func stepThumbnails(_ step: Int) {
        let width = gridZoom.gridWidth
        let next = step > 0
            ? GalleryThumbnailSize.larger(than: thumbnailSize, gridWidth: width)
            : GalleryThumbnailSize.smaller(than: thumbnailSize, gridWidth: width)
        if let next {
            thumbnailSize = next
        }
    }

    private func boardImageCount(_ board: String?) -> Int {
        guard let board else { return 0 }
        return gallery.items.filter { $0.board == board }.count
    }

    private func batchMove(to board: String) {
        move(gallery.items.filter { selection.contains($0.id) }, to: board)
    }

    /// Moves `items` to `board`. They stay selected at their new paths once the
    /// rescan lists them, with the folder open and scrolled to (HIG-W6-12).
    private func move(_ items: [GalleryItem], to board: String) {
        let moves = gallery.moveItems(items, toBoard: board, outputDir: settings.outputDir)
        registerMoveUndo(moves)
        reselectMoved(moves)
    }

    /// Selects the images `moves` took, at their new paths, once the rescan lists them.
    private func reselectMoved(_ moves: [GalleryMove]) {
        guard !moves.isEmpty else { return }
        reselectAfterScan = TrashedPaths(images: moves.map(\.to.path))
    }

    /// Opens or closes every folder the gallery lists.
    private func setAllExpanded(_ expand: Bool, boards: [String]) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            if expand {
                collapsedBoards.subtract(boards)
            } else {
                collapsedBoards.formUnion(boards)
            }
        }
    }

    /// A rubber-band selection: the images it covers, previewing the anchor when
    /// it is one of them, otherwise the first. A click on empty space selects
    /// nothing and clears the preview, as Escape does.
    private func marquee(_ ids: [UUID], finished: Bool) {
        lastRange = nil
        selection = Set(ids)
        // The preview waits for the drag to end: each change would load an image.
        guard finished else { return }
        guard let first = ids.first else {
            clearSelection(nextItem: nil)
            onClearPreview?()
            return
        }
        let anchor = anchorItemId.flatMap { selection.contains($0) ? $0 : nil } ?? first
        anchorItemId = anchor
        selectedItem = gallery.items.first { $0.id == anchor }
    }

    /// Edit ▸ Select All: every image the grid shows, keeping the preview when
    /// it is one of them.
    private func selectAll(_ items: [GalleryItem]) {
        guard let first = items.first else { return }
        lastRange = nil
        selection = Set(items.map(\.id))
        if anchorItemId.map({ !selection.contains($0) }) ?? true {
            anchorItemId = first.id
            selectedItem = first
        }
    }

    /// Lets Edit ▸ Undo move images back, and Redo move them again. Each undo
    /// registers the reverse of the moves it made, so either way only images that
    /// moved are moved back.
    private func registerMoveUndo(_ moves: [GalleryMove]) {
        guard !moves.isEmpty, let undoManager else { return }
        let outputDir = settings.outputDir
        undoManager.registerUndo(withTarget: gallery) { gallery in
            // Undo and Redo keep the images selected where they land, as the move did.
            let back = gallery.perform(moves.map(\.reversed), outputDir: outputDir)
            reselectMoved(back)
            registerMoveUndo(back)
        }
        undoManager.setActionName(String(localized: "Move", comment: "Undo action name: moving images to another folder"))
    }

    private func stripMetadata(of targets: [GalleryItem], keepingOriginals: Bool = true) {
        guard !targets.isEmpty else { return }
        let result = gallery.stripMetadata(from: targets, keepingOriginals: keepingOriginals)
        registerStripUndo(result.stripped)
        // Failures surface in the gallery's alert; confirm success with a toast.
        if !result.stripped.isEmpty {
            showStatus(String(
                localized: "Removed the prompt and settings from \(result.stripped.count) images. The originals are in the Trash.",
                comment: "Toast after Remove Prompt and Settings"
            ))
        } else if result.strippedCount > 0 {
            showStatus(String(
                localized: "Removed the prompt and settings from \(result.strippedCount) images.",
                comment: "Toast after Remove Prompt and Settings when the originals could not be kept"
            ))
        }
        // A volume without a Trash: ask before cleaning with no way back.
        unkeptStrip = result.unkept
    }

    /// Lets Edit ▸ Undo put the originals back from the Trash, and Redo clean
    /// them again.
    private func registerStripUndo(_ stripped: [StrippedImage]) {
        guard !stripped.isEmpty, let undoManager else { return }
        let outputDir = settings.outputDir
        let name = String(localized: "Remove Prompt and Settings", comment: "Undo action name, and the gallery command")
        // Weak: the manager owns these actions, so a strong capture is a cycle.
        undoManager.registerUndo(withTarget: gallery) { [weak undoManager] gallery in
            let restored = gallery.unstrip(stripped, outputDir: outputDir)
            guard !restored.isEmpty, let undoManager else { return }
            undoManager.registerUndo(withTarget: gallery) { gallery in
                let paths = Set(restored.map(\.path))
                registerStripUndo(gallery.stripMetadata(from: gallery.items.filter { paths.contains($0.path) }).stripped)
            }
            undoManager.setActionName(name)
        }
        undoManager.setActionName(name)
    }

    /// A warning stays up longer: it is a sentence to read, with a next step.
    private func showStatus(_ message: String, warning: Bool = false) {
        statusDismissTask?.cancel()
        withAnimation(.easeInOut(duration: 0.2)) {
            statusMessage = message
            statusIsWarning = warning
        }
        // The toast goes away on a timer, so VoiceOver says it as it appears.
        AccessibilityNotification.Announcement(message).post()
        statusDismissTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(warning ? 5 : 2.5))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.2)) { statusMessage = nil }
        }
    }

    /// Whether Rename can take `name`: the store refuses the rest (HIG-W6-24).
    private func isValidRename(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        return !trimmed.isEmpty && !BoardName.isReserved(trimmed) && BoardName.problem(trimmed) == nil
    }

    private func clearSelection(nextItem: GalleryItem?) {
        lastRange = nil
        selection = nextItem.map { [$0.id] } ?? []
        anchorItemId = nextItem?.id
        selectedItem = nextItem
    }

    private func deleteAllRejects() {
        let rejects = allRejects
        guard !rejects.isEmpty else { return }
        let trashed = gallery.deleteItems(rejects, outputDir: settings.outputDir)
        // Only what reached the Trash: a reject in use as a source image stays.
        dropFromSelection(trashedIds(trashed))
        registerTrashUndo(
            trashed,
            name: String(localized: "Move Rejected Images to Trash", comment: "Image menu command (⌘⌫), also its Edit ▸ Undo action name")
        )
    }

    /// Takes `ids` out of the selection, keeping the rest selected.
    private func dropFromSelection(_ ids: Set<UUID>) {
        let pruned = GallerySelectionState(
            selection: selection,
            anchorId: anchorItemId,
            selectedId: selectedItem?.id
        ).removing(ids)
        selection = pruned.selection
        anchorItemId = pruned.anchorId
        if pruned.selectedId == nil, selectedItem != nil {
            // The preview observer must keep the surviving selection for this clear.
            previewClearedByDeletion = true
            selectedItem = nil
        }
    }

    /// Lets Edit ▸ Undo put trashed images or folders back and select the images
    /// again, and Redo move them back to the Trash. Redo can only trash what the
    /// undo put back, and each trash gives new Trash locations, so every step
    /// registers the next one with what it actually moved.
    private func registerTrashUndo(_ trashed: [TrashedItem], name: String = GalleryUndoName.trash) {
        guard !trashed.isEmpty, let undoManager else { return }
        let outputDir = settings.outputDir
        // Weak: the manager owns these actions, so a strong capture is a cycle.
        undoManager.registerUndo(withTarget: gallery) { [weak undoManager] gallery in
            let restored = gallery.restore(trashed, outputDir: outputDir)
            guard !restored.isEmpty, let undoManager else { return }
            reselectAfterScan = TrashedPaths(restored)
            undoManager.registerUndo(withTarget: gallery) { gallery in
                let again = gallery.trashAgain(restored, outputDir: outputDir)
                dropFromSelection(trashedIds(again))
                registerTrashUndo(again, name: name)
            }
            undoManager.setActionName(name)
        }
        undoManager.setActionName(name)
    }

    /// The listed images that `trashed` took: its images, and every image under its folders.
    private func trashedIds(_ trashed: [TrashedItem]) -> Set<UUID> {
        let paths = TrashedPaths(trashed)
        return Set(gallery.items.filter { paths.covers($0.path) }.map(\.id))
    }

    /// Selects the images `paths` covers that this gallery shows, the first as the
    /// preview: the images put back, and those in the folders put back. Expands
    /// their boards and scrolls the first into view. An empty folder selects nothing.
    private func reselect(_ paths: TrashedPaths) {
        let restored = modelItems.filter { paths.covers($0.path) }
        guard let first = restored.first else { return }
        collapsedBoards.subtract(restored.map(\.board))
        lastRange = nil
        selection = Set(restored.map(\.id))
        anchorItemId = first.id
        selectedItem = first
        scrollRequest = GalleryScrollRequest(itemId: first.id)
    }

    // MARK: - Range select (shift+click)

    /// Selects from the anchor to `item` over `order`, the visible cells in grid
    /// order: never images in collapsed or filtered boards (HIG-W6-01).
    private func rangeSelect(to item: GalleryItem, order: [UUID]) {
        if let anchorId = anchorItemId,
           let range = GalleryRangeSelection.extend(
               selection: selection, anchorId: anchorId, targetId: item.id, order: order, previous: lastRange
           ) {
            selection = range.result
            lastRange = range
        } else {
            selection = [item.id]
            anchorItemId = item.id
            selectedItem = item
        }
    }

    /// The popover creates the trimmed name, so that is the one checked. "Default"
    /// is refused whether or not images are selected: it is the library's own folder.
    private func isValidNewGroup(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        return !trimmed.isEmpty && !BoardName.isReserved(trimmed) && BoardName.problem(trimmed) == nil
    }

    /// Opens the New Folder dialog for `target`. A reselect still waiting on a
    /// scan is dropped, so it can't change what `.selection` moves in.
    private func askForNewFolder(_ target: NewFolderTarget) {
        reselectAfterScan = nil
        newFolderTarget = target
        showingNewGroup = true
    }

    private func confirmNewGroup() {
        let name = newGroupName.trimmingCharacters(in: .whitespaces)
        guard isValidNewGroup(name) else { return }
        let moving = newFolderTarget.imagesToMove(selection: selection)
        if moving.isEmpty {
            // Nothing to move in: just make the empty folder.
            guard gallery.createBoard(name, outputDir: settings.outputDir) else { return }
        } else {
            move(gallery.items.filter { moving.contains($0.id) }, to: name)
        }
        onSelectBoard?(name)
        showingNewGroup = false
        newGroupName = ""
    }

    // MARK: - Persist collapsed state

    /// Collapsed boards are per profile (board names are library content).
    private func loadCollapsedBoards() {
        collapsedBoards = Set(settings.galleryCollapsedBoards)
    }

    /// Trashes the selection (or `ids`, the images a menu was opened on) and
    /// selects the nearest image in the anchor's board that survives it, never
    /// one that was just deleted. Picks and images in use as a source are
    /// skipped by the store, so they count as survivors.
    private func deleteSelection(_ ids: Set<UUID>? = nil) {
        // A reselect still waiting on a scan would undo the selection made below.
        reselectAfterScan = nil
        let ids = ids ?? selection
        let toDelete = gallery.items.filter { ids.contains($0.id) }
        let anchor = gallery.items.first { $0.id == anchorItemId }
        let boardItems = anchor.map { anchor in modelItems.filter { $0.board == anchor.board } } ?? []
        let trashed = gallery.deleteItems(toDelete, outputDir: settings.outputDir)
        registerTrashUndo(trashed)
        let trashedPaths = Set(trashed.map(\.original.path))
        let deletedIds = Set(boardItems.filter { trashedPaths.contains($0.path) }.map(\.id))
        let nextId = anchor.flatMap { anchor in
            GallerySelectionState.nearestSurvivor(to: anchor.id, in: boardItems.map(\.id), deleting: deletedIds)
        }
        clearSelection(nextItem: boardItems.first { $0.id == nextId })
    }

    /// Trashes one image and, when it was the preview, selects its neighbour.
    private func trash(_ item: GalleryItem) {
        let adjacent = adjacentItem(to: item)
        let trashed = gallery.delete(item, outputDir: settings.outputDir)
        guard !trashed.isEmpty else { return }
        registerTrashUndo(trashed)
        selection.remove(item.id)
        if anchorItemId == item.id {
            anchorItemId = adjacent?.id
            selectedItem = adjacent
            if selection.isEmpty, let adjacent {
                selection.insert(adjacent.id)
            }
        }
    }

    private func adjacentItem(to item: GalleryItem) -> GalleryItem? {
        let boardItems = modelItems.filter { $0.board == item.board }
        guard let idx = boardItems.firstIndex(where: { $0.id == item.id }) else { return nil }
        let nextIdx = idx + 1 < boardItems.count ? idx + 1 : idx - 1
        return nextIdx >= 0 ? boardItems[nextIdx] : nil
    }

    private func clearFilters() {
        searchText = ""
        flagFilter = .all
        minRating = 0
    }

    // MARK: - Culling (keyboard-driven pick/reject + ratings)

    /// The images a cull key acts on: the whole selection when several are selected
    /// (group triage), otherwise just the anchor item.
    private func cullTargets() -> [GalleryItem] {
        if selection.count > 1 {
            return gallery.items.filter { selection.contains($0.id) }
        }
        guard let id = anchorItemId, let item = gallery.items.first(where: { $0.id == id }) else { return [] }
        return [item]
    }

    /// Applies a pick/reject flag. With one image selected it toggles the anchor and
    /// auto-advances so the board can be culled from the keyboard. With several selected
    /// it flags the whole group at once (clearing only when every one already has that
    /// flag) and keeps the selection — no auto-advance. The `u` key passes `nil` to unflag.
    private func cullCurrent(flag: PickFlag?) {
        let targets = cullTargets()
        guard !targets.isEmpty else { return }
        if targets.count > 1 {
            let allHaveIt = flag != nil && targets.allSatisfy { $0.flag == flag }
            gallery.setFlag(allHaveIt ? nil : flag, for: targets, undoManager: undoManager)
        } else {
            let item = targets[0]
            let newFlag = item.flag == flag ? nil : flag
            // Snapshot the filtered board ordering *before* mutating: setting the flag
            // can drop the culled item out of a flag-filtered view (e.g. "unflagged"),
            // and the post-mutation list would no longer contain it to advance from.
            let boardItems = modelItems.filter { $0.board == item.board }
            let idx = boardItems.firstIndex { $0.id == item.id }
            gallery.setFlag(newFlag, for: [item], undoManager: undoManager)
            advanceAnchorAfterCull(item: item, boardItems: boardItems, idx: idx)
        }
    }

    /// Sets the star rating on the selected image(s). Applies to the whole selection for
    /// group triage. Unlike flags, ratings never auto-advance — you often adjust a rating
    /// in place before moving on.
    private func cullCurrent(rating: Int) {
        let targets = cullTargets()
        guard !targets.isEmpty else { return }
        gallery.setRating(rating, for: targets, undoManager: undoManager)
    }

    /// Sets a flag from the context menu — no auto-advance. Applies to the whole
    /// selection when the right-clicked item is part of a multi-selection, otherwise
    /// just that item (mirrors the strip/delete context actions).
    private func setMenuFlag(_ flag: PickFlag?, on item: GalleryItem) {
        gallery.setFlag(flag, for: menuTargets(for: item), undoManager: undoManager)
    }

    private func setMenuRating(_ rating: Int, on item: GalleryItem) {
        gallery.setRating(rating, for: menuTargets(for: item), undoManager: undoManager)
    }

    private func menuTargets(for item: GalleryItem) -> [GalleryItem] {
        if selection.count > 1, selection.contains(item.id) {
            return gallery.items.filter { selection.contains($0.id) }
        }
        return [item]
    }

    /// The selection in the order the grid shows it: board by board, as
    /// `gallerySections` lays them out, so a paste lands in the order you see.
    /// Covers selected images in collapsed boards and ones the filters now hide.
    private func selectionInGridOrder() -> [GalleryItem] {
        inGridOrder(gallery.items.filter { selection.contains($0.id) })
    }

    /// `items` board by board, as `gallerySections` lays them out, each board in
    /// the grid's sort order.
    private func inGridOrder(_ items: [GalleryItem]) -> [GalleryItem] {
        let sorted = sortOrder == .newest ? items : GallerySearch.sorted(items, by: sortOrder)
        let byBoard = Dictionary(grouping: sorted, by: \.board)
        let boards = GallerySearch.orderedBoards(for: gallery.items, boards: gallery.boards)
        let unlisted = byBoard.keys.filter { !boards.contains($0) }.sorted(using: .localizedStandard)
        return (boards + unlisted).flatMap { byBoard[$0] ?? [] }
    }

    private func exportImages(_ items: [GalleryItem]) {
        ImageFileCommands.export(items.map(\.path), settings: settings, gallery: gallery)
    }

    private func shareItems(of items: [GalleryItem]) -> [OutgoingImage] {
        items.map { OutgoingImage(path: $0.path, removeSettings: settings.removeSettingsWhenSharing) }
    }

    private func copyImages(_ items: [GalleryItem]) {
        ImageFileCommands.copy(items.map(\.path), settings: settings, gallery: gallery)
    }

    // MARK: - Selection commands (the context menu and the Image menu)

    /// One path per line.
    private func copyPaths(of items: [GalleryItem], relative: Bool) {
        PathCopy.copy(items.map {
            relative ? PathCopy.relative($0.path, to: settings.outputDir) : $0.path
        }.joined(separator: "\n"))
    }

    private func revealInFinder(_ items: [GalleryItem]) {
        NSWorkspace.shared.activateFileViewerSelecting(items.map { URL(fileURLWithPath: $0.path) })
    }

    private func moveToBoard(_ item: GalleryItem, _ board: String) {
        if selection.contains(item.id) {
            batchMove(to: board)
        } else {
            move([item], to: board)
        }
    }

    /// Asks for the folder's new name.
    private func renameFolder(_ board: String) {
        renamingBoard = board
        renameNameDraft = board
        showingRenameAlert = true
    }

    /// Asks before moving the folder to the Trash.
    private func trashFolder(_ board: String) {
        deletingBoard = board
        showingBoardDeleteConfirm = true
    }

    private func requestDelete(_ item: GalleryItem) {
        if selection.contains(item.id), selection.count > 1 {
            deleteSelection()
        } else {
            trash(item)
        }
    }

    /// The Image menu's commands, acting on the selection through its anchor,
    /// the previewed image. Nil while nothing is selected, and while one of the
    /// gallery's own popovers, alerts or dialogs is up.
    private func menuActions(boards: [String]) -> GalleryMenuActions? {
        guard !isAskingSomething, let id = anchorItemId, selection.contains(id),
              let item = gallery.items.first(where: { $0.id == id }) else { return nil }
        return menuActions(for: item, scope: .selection, boards: boards)
    }

    /// The commands on `item`, for the Image menu and the context menus. In
    /// `.selection` scope they act on the whole selection when `item` is in it
    /// (the grid and the Image menu); in `.item` scope on `item` alone (the detail
    /// pane).
    private func menuActions(for item: GalleryItem, scope: GalleryMenuScope, boards: [String]) -> GalleryMenuActions {
        // What the commands act on: in `.selection` scope the whole selection when
        // `item` is in it, otherwise `item` alone (HIG-W6-04). Taken now, as a
        // scan's reselect may change the selection before a command runs; put in
        // grid order, and made into share items, only when one does.
        let takesSelection = scope.takesSelection(item.id, selection: selection)
        let picked = takesSelection ? gallery.items.filter { selection.contains($0.id) } : [item]
        let targets = { takesSelection ? inGridOrder(picked) : picked }
        let folder = item.board == "Default" ? nil : item.board
        let info = ImageMetadataInfo(galleryItem: item)
        let sidecar = item.replaySidecar
        let candidate = GalleryCompare.candidate(for: item, selection: selection, scope: scope, shown: modelItems)
        return GalleryMenuActions(
            item: item,
            targetCount: picked.count,
            setFlag: { gallery.setFlag($0, for: picked, undoManager: undoManager) },
            setRating: { gallery.setRating($0, for: picked, undoManager: undoManager) },
            compare: candidate.map { candidate in { onCompare?(item, candidate) } },
            copyImages: { copyImages(targets()) },
            copyPrompt: info.prompt.isEmpty ? nil : { PathCopy.copy(info.prompt) },
            copySeed: info.seed.map { seed in { PathCopy.copy(String(seed)) } },
            copyPaths: { copyPaths(of: targets(), relative: $0) },
            export: { exportImages(targets()) },
            shareItems: { shareItems(of: targets()) },
            revealInFinder: { revealInFinder(targets()) },
            applySettings: sidecar.map { sidecar in { onReplay(sidecar, .applySettings) } },
            remix: sidecar.map { sidecar in { onReplay(sidecar, .remix) } },
            sourceImage: sourceImage,
            // References in grid order, as the other commands take the selection.
            useAsSource: sourceImage.map { source in
                { source.useAll(source.input == .editReference ? targets().map(\.path) : [item.path]) }
            },
            upscale: { onUpscale?(targets().map(\.path)) },
            boards: ["Default"] + boards.filter { $0 != "Default" },
            selectedBoards: Set(picked.map(\.board)),
            moveTo: { move(targets(), to: $0) },
            newFolder: { newFolder(for: item, scope: scope) },
            stripMetadata: { stripMetadata(of: targets()) },
            // Several are the selection: they go, and the preview moves on as ⌫ does.
            // The menu's own images, as a scan's reselect may change the selection.
            moveToTrash: { picked.count > 1 ? deleteSelection(Set(picked.map(\.id))) : trash(item) },
            renameFolder: folder.map { board in { renameFolder(board) } },
            trashFolder: folder.map { board in { trashFolder(board) } }
        )
    }

    /// Move To ▸ New Folder… on `item`. In `.selection` scope the clicked image
    /// becomes the selection unless it is in it, and the selection moves in; in
    /// `.item` scope the image alone moves in.
    private func newFolder(for item: GalleryItem, scope: GalleryMenuScope) {
        guard scope == .selection else {
            askForNewFolder(.images([item.id]))
            return
        }
        if !selection.contains(item.id) {
            selection = [item.id]
            anchorItemId = item.id
            selectedItem = item
        }
        askForNewFolder(.selection)
    }

    // MARK: - Compare

    /// Opens Compare from the anchor (the C key): pins it as the select, and pairs
    /// it as the Image menu does (``GalleryCompare``).
    private func startCompare() {
        guard let id = anchorItemId, let anchor = gallery.items.first(where: { $0.id == id }),
              let candidate = GalleryCompare.candidate(
                  for: anchor, selection: selection, scope: .selection, shown: modelItems
              ) else { return }
        onCompare?(anchor, candidate)
    }

    /// VoiceOver's Compare on one image: the image and its neighbour, whatever is
    /// selected, since VoiceOver acts on the image it is on.
    private func compareItem(_ item: GalleryItem) {
        guard let candidate = GalleryCompare.candidate(for: item, selection: [], scope: .item, shown: modelItems)
        else { return }
        onCompare?(item, candidate)
    }

    /// Moves the anchor (and the previewed item) to the next image after a cull, using the
    /// pre-mutation board ordering (`boardItems`/`idx`) so it works even when setting the
    /// flag just removed the culled item from a flag-filtered view. Prefers the following
    /// sibling; if the culled item left the active filter and was last, falls back to the
    /// previous sibling (or clears when the board is now empty); if it is still visible and
    /// last, stays put.
    private func advanceAnchorAfterCull(item: GalleryItem, boardItems: [GalleryItem], idx: Int?) {
        guard let idx else { return }
        let stillVisible = modelItems.contains { $0.id == item.id }
        if idx + 1 < boardItems.count {
            clearSelection(nextItem: boardItems[idx + 1])
        } else if !stillVisible {
            clearSelection(nextItem: idx - 1 >= 0 ? boardItems[idx - 1] : nil)
        }
        // else: still visible and at the end — keep it selected.
    }
}

/// Shows a label's icon always and its title only when there is room, so the
/// batch action bar can drop to icon-only in a narrow gallery pane.
private struct AdaptiveLabelStyle: LabelStyle {
    let showTitle: Bool

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon
            if showTitle {
                configuration.title
            }
        }
    }
}

/// Edit ▸ Undo names for the gallery's Trash moves.
private enum GalleryUndoName {
    static var trash: String {
        String(localized: "Move to Trash", comment: "Moves images to the Trash: menu item and undo action name")
    }
}
