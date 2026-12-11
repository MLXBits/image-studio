// swiftlint:disable file_length
import AppKit
import SwiftUI

// MARK: - Closure-based NSMenuItem helper

private func menuItem(_ title: String, action: @escaping () -> Void) -> NSMenuItem {
    NSMenuItem(title: title, perform: action)
}

// MARK: - Cell SwiftUI content

private struct ThumbnailCellView: View, Equatable {
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.item.id == rhs.item.id &&
            (lhs.item.thumbnailImage == nil) == (rhs.item.thumbnailImage == nil) &&
            lhs.item.flag == rhs.item.flag &&
            lhs.item.rating == rhs.item.rating &&
            lhs.state == rhs.state
    }

    let item: GalleryItem
    let state: GalleryCellState
    /// Not key: the selection draws in grey, as Finder's does. Secondary label
    /// grey, not the unemphasized fill, which is too pale for a stroke in Light mode.
    @Environment(\.controlActiveState) private var activeState

    private var selectionColor: Color {
        activeState == .key ? .accentColor : Color(nsColor: .secondaryLabelColor)
    }

    var body: some View {
        Group {
            if let img = item.thumbnailImage {
                Image(nsImage: img).resizable().scaledToFit()
            } else {
                Color.secondary.opacity(0.15)
                    .overlay { Image(systemName: "photo").font(.title2).foregroundStyle(.tertiary) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay {
            Color.black.opacity(state.dimsUnselected && !state.isSelected && !state.isInMultiSelection ? 0.45 : 0)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .allowsHitTesting(false)
        }
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(selectionColor).blur(radius: 8)
                .opacity(state.isSelected && activeState == .key ? 0.7 : 0).padding(-3)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(state.isSelected || state.isInMultiSelection ? selectionColor : Color.clear, lineWidth: 3)
        )
        // The image a context menu acts on, when it isn't the selection (Finder's ring).
        .overlay {
            if state.isMenuTarget {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(Color.accentColor, lineWidth: 2)
            }
        }
        .overlay(alignment: .topLeading) {
            if state.isInMultiSelection {
                Image(systemName: "checkmark.circle.fill")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, selectionColor)
                    .font(.body).padding(4)
            }
        }
        .overlay(alignment: .topTrailing) { flagBadge }
        .overlay(alignment: .bottomLeading) { ratingBadge }
        // The cell's own view is the VoiceOver element (GalleryCellView).
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var flagBadge: some View {
        switch item.flag {
        case .pick:
            cullBadge(systemName: "flag.fill", tint: .green)
        case .reject:
            cullBadge(systemName: "xmark", tint: .red)
        case nil:
            EmptyView()
        }
    }

    @ViewBuilder
    private var ratingBadge: some View {
        if item.rating > 0 {
            HStack(spacing: 1) {
                ForEach(0 ..< item.rating, id: \.self) { _ in
                    Image(systemName: "star.fill")
                        .font(.system(size: 7))
                }
            }
            .foregroundStyle(.yellow)
            .padding(.horizontal, 4).padding(.vertical, 2)
            .background(.black.opacity(0.45), in: Capsule())
            .padding(4)
        }
    }

    private func cullBadge(systemName: String, tint: Color) -> some View {
        Image(systemName: systemName)
            .font(.caption2.weight(.bold))
            .foregroundStyle(.white)
            .padding(3)
            .background(tint, in: Circle())
            .overlay(Circle().strokeBorder(.white.opacity(0.85), lineWidth: 1))
            .padding(4)
    }
}

// MARK: - NSCollectionViewItem (cell)

private final class GalleryCell: NSCollectionViewItem {
    static let reuseID = NSUserInterfaceItemIdentifier("GalleryCell")
    private var hosting: NSHostingView<ThumbnailCellView>?

    var cellView: GalleryCellView? {
        view as? GalleryCellView
    }

    override func loadView() {
        view = GalleryCellView()
    }

    func configure(item: GalleryItem, state: GalleryCellState, actions: any GalleryCellActions) {
        cellView?.item = item
        cellView?.isChosen = state.isSelected || state.isInMultiSelection
        cellView?.isAnchor = state.isSelected
        cellView?.actions = actions
        let content = ThumbnailCellView(item: item, state: state)
        if let h = hosting {
            h.rootView = content
        } else {
            let h = NSHostingView(rootView: content)
            h.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(h)
            NSLayoutConstraint.activate([
                h.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                h.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                h.topAnchor.constraint(equalTo: view.topAnchor),
                h.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            ])
            hosting = h
        }
    }
}

// MARK: - Section header SwiftUI content

private struct SectionHeaderContent: View {
    /// An Option-click with the mouse. VoiceOver presses with ⌃⌥ held, which
    /// must open one folder, not all of them.
    private static var isOptionClick: Bool {
        guard let event = NSApp.currentEvent, event.type == .leftMouseUp || event.type == .leftMouseDown else { return false }
        return event.modifierFlags.contains(.option) && !event.modifierFlags.contains(.control)
    }

    let name: String
    let count: Int
    let isExpanded: Bool
    let isDropTarget: Bool
    let actions: SectionHeaderActions

    var body: some View {
        // A button, so VoiceOver can open and close the folder; also a heading,
        // so the rotor steps from folder to folder. Option-click opens or closes
        // every folder, as in a Finder list (HIG-W6-18).
        Button { actions.onToggle(Self.isOptionClick) } label: {
            HStack(spacing: 6) {
                // Leading, where a disclosure triangle goes.
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.caption2).foregroundStyle(.tertiary)
                    .frame(width: 10)
                    .accessibilityHidden(true)
                Image(systemName: isDropTarget ? "folder.fill" : "folder")
                    .font(.caption2)
                    .foregroundStyle(isDropTarget ? Color.accentColor : .secondary)
                    .accessibilityHidden(true)
                Text(name)
                    .font(.caption).fontWeight(.medium)
                    .foregroundStyle(isDropTarget ? Color.accentColor : .primary)
                Spacer()
                Text("\(count)")
                    .font(.caption2).foregroundStyle(.secondary)
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(.secondary.opacity(0.12), in: Capsule())
            }
            .padding(.vertical, 5)
            .padding(.leading, 8)
            .padding(.trailing, 18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 4)
                    .fill(isDropTarget ? Color.accentColor.opacity(0.12) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits([.isHeader, .isButton])
        .accessibilityValue(isExpanded ? Text("Expanded") : Text("Collapsed"))
        .contextMenu {
            if let fn = actions.onRename {
                Button("Rename Folder…") { fn() }
            }
            if let fn = actions.onDelete {
                Button("Move Folder to Trash…") { fn() }
            }
            Divider()
            Button("Collapse All Folders") { actions.onSetAllExpanded(false) }
            Button("Expand All Folders") { actions.onSetAllExpanded(true) }
        }
    }
}

// MARK: - Section header NSView

/// Callbacks a section header invokes; bundled to keep ``GallerySectionHeader/configure``
/// within a sensible parameter count.
struct SectionHeaderActions {
    /// True with Option held: every folder follows this one.
    var onToggle: (_ all: Bool) -> Void
    var onSetAllExpanded: (Bool) -> Void
    var onRename: (() -> Void)?
    var onDelete: (() -> Void)?
}

final class GallerySectionHeader: NSView, NSCollectionViewElement {
    static let reuseID = NSUserInterfaceItemIdentifier("GallerySectionHeader")
    private var hosting: NSHostingView<SectionHeaderContent>?
    /// Board name stored so drag hit-testing can identify this header without
    /// relying on supplementaryView(forElementKind:at:), which returns nil for
    /// collapsed (0-item) sections.
    private(set) var boardName: String?

    func configure(
        name: String,
        count: Int,
        isExpanded: Bool,
        isDropTarget: Bool,
        actions: SectionHeaderActions
    ) {
        boardName = name
        let content = SectionHeaderContent(
            name: name,
            count: count,
            isExpanded: isExpanded,
            isDropTarget: isDropTarget,
            actions: actions
        )
        if let h = hosting {
            h.rootView = content
        } else {
            let h = NSHostingView(rootView: content)
            h.translatesAutoresizingMaskIntoConstraints = false
            addSubview(h)
            NSLayoutConstraint.activate([
                h.leadingAnchor.constraint(equalTo: leadingAnchor),
                h.trailingAnchor.constraint(equalTo: trailingAnchor),
                h.topAnchor.constraint(equalTo: topAnchor),
                h.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
            hosting = h
        }
    }
}

// MARK: - GalleryNSCollectionView subclass

final class GalleryNSCollectionView: NSCollectionView {
    /// The arrow an event is, for ⇧-arrow ranges.
    private static func direction(of event: NSEvent) -> GalleryGridNavigation.Direction? {
        switch event.keyCode {
        case 123: .left
        case 124: .right
        case 125: .down
        case 126: .up
        default: nil
        }
    }

    weak var eventDelegate: GalleryCollectionViewEvents?

    /// When true, NSCollectionView is allowed to change selectionIndexPaths.
    /// Set during arrow-key handling and marquee drags, so the collection view
    /// can drive those, while clicks are ours (we manage those ourselves).
    var allowsSelectionChange = false

    /// A drag that began on empty space: a rubber-band selection, reported
    /// as it grows and once more when the button comes up.
    private(set) var isMarqueeSelecting = false

    /// Tracks the plain-click item path so singleClick can be deferred to mouseUp.
    /// NSCollectionView.mouseDown returns immediately (non-blocking); the drag threshold
    /// is detected in mouseDragged. Deferring to mouseUp ensures we don't clear
    /// multiSelection prematurely on what turns out to be the start of a drag.
    /// Drag sessions consume the source view's mouseUp, so mouseUp only fires for
    /// true clicks — exactly when we want singleClick to run.
    private var pendingClickPath: IndexPath?

    /// Width the flow layout last sized cells against. `sizeForItemAt` derives the
    /// column count and cell width from `bounds.width`, but the first `reloadData()`
    /// runs while SwiftUI is still settling the split-view column, so cells get cached
    /// at a stale width and render oversized/spaced. Re-invalidate whenever the real
    /// width arrives so that initial pass self-corrects (matching what a manual column
    /// resize or a new-image reload already do).
    private var lastLaidOutWidth: CGFloat = -1

    override var acceptsFirstResponder: Bool {
        true
    }

    override func layout() {
        super.layout()
        if abs(bounds.width - lastLaidOutWidth) > 0.5 {
            lastLaidOutWidth = bounds.width
            collectionViewLayout?.invalidateLayout()
        }
    }

    /// Listed in `KeyboardShortcutCatalog.gallery`, at the end of this file.
    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if flags == .shift, let direction = Self.direction(of: event) {
            // ⇧ and an arrow grow or shrink the range from its far end (HIG-W6-02).
            eventDelegate?.extendSelection(direction)
            return
        }
        switch event.keyCode {
        case 123, 124: // Left / Right — keep horizontal navigation within the board
            let origin = startArrowFromAnchor()
            allowsSelectionChange = true
            super.keyDown(with: event)
            allowsSelectionChange = false
            // NSCollectionView linearizes items across sections, so Right on the
            // last item of a short board (e.g. 3 images in a 4-wide row) jumps to
            // the next board's first item. Revert any move that crossed a board.
            if let origin, let moved = selectionIndexPaths.first, moved.section != origin.section {
                selectionIndexPaths = [origin]
            }
            if let path = selectionIndexPaths.first {
                eventDelegate?.didNavigate(to: path)
            }

        case 125, 126: // Up / Down — NSCollectionView handles 2D navigation across boards
            _ = startArrowFromAnchor()
            allowsSelectionChange = true
            super.keyDown(with: event)
            allowsSelectionChange = false
            if let path = selectionIndexPaths.first {
                eventDelegate?.didNavigate(to: path)
            }

        case 49, 36, 76: // Space / Return / Enter — open the image full size
            // Once per press: the viewer closes on Space, so a held key would flicker it.
            guard !event.isARepeat else { return }
            if flags.isEmpty {
                eventDelegate?.openPressed()
            } else {
                super.keyDown(with: event)
            }

        case 51, 117: // Delete / Forward Delete
            // ⌘⌫ (Lightroom's "Delete Rejected Photos") is Image ▸ Move Rejected
            // Images to Trash, which works regardless of focus; when it's enabled its
            // key equivalent is consumed before this keyDown is reached. Here we only
            // trash the selection, on ⌫ or ⇧⌫, without asking: ⌘Z brings it back.
            // Once per press: a trash selects the next image, so a held key
            // would trash a run of them.
            guard !event.modifierFlags.contains(.command), !event.isARepeat else { return }
            eventDelegate?.deleteKeyPressed()

        case 53: // Escape
            eventDelegate?.escapeKeyPressed()

        default:
            // Lightroom-style culling keys act on the current anchor item, then
            // auto-advance (flags) so the whole cull can be done from the keyboard.
            // C opens Compare. Neither fires with ⌘ held, so ⌘C copies.
            switch CullKey(event) {
            case let .flag(flag): eventDelegate?.cullFlagKeyPressed(flag); return
            case let .rating(stars): eventDelegate?.cullRatingKeyPressed(stars); return
            case nil: break
            }
            if !event.modifierFlags.contains(.command), event.charactersIgnoringModifiers?.lowercased() == "c" {
                eventDelegate?.compareKeyPressed()
                return
            }
            super.keyDown(with: event)
        }
    }

    /// A plain arrow moves from the previewed image. With several selected, the
    /// collection view would start from any of them.
    private func startArrowFromAnchor() -> IndexPath? {
        guard let anchor = eventDelegate?.anchorPath else { return selectionIndexPaths.first }
        if selectionIndexPaths != [anchor] {
            selectionIndexPaths = [anchor]
        }
        return anchor
    }

    override func mouseDown(with event: NSEvent) {
        pendingClickPath = nil // clear stale state from any previous drag that consumed mouseUp
        // A marquee whose mouse-up never came ends here, so this click is a click.
        isMarqueeSelecting = false
        allowsSelectionChange = false
        let pt = convert(event.locationInWindow, from: nil)
        let flags = event.modifierFlags
        // Control-click is a right-click on the Mac.
        if flags.contains(.control) {
            showContextMenu(for: event)
            return
        }
        guard let path = indexPathForItem(at: pt) else {
            // Empty space: a click clears the selection and a drag draws a
            // marquee, as in Finder; ⌘ or ⇧ add to what is selected.
            isMarqueeSelecting = true
            allowsSelectionChange = true
            super.mouseDown(with: event)
            // A tracking loop may have taken the mouse-up.
            if NSEvent.pressedMouseButtons & 1 == 0 {
                endMarquee()
            }
            return
        }
        if flags.contains(.command) {
            eventDelegate?.commandClick(at: path)
            super.mouseDown(with: event)
        } else if flags.contains(.shift) {
            eventDelegate?.shiftClick(at: path)
            super.mouseDown(with: event)
        } else if event.clickCount == 2 {
            // The first click selected it; the second opens it (HIG-W6-13).
            eventDelegate?.doubleClick(at: path)
        } else {
            pendingClickPath = path
            super.mouseDown(with: event)
        }
    }

    override func mouseUp(with event: NSEvent) {
        if isMarqueeSelecting {
            super.mouseUp(with: event)
            endMarquee()
            return
        }
        if let path = pendingClickPath {
            pendingClickPath = nil
            eventDelegate?.singleClick(at: path)
        }
        super.mouseUp(with: event)
    }

    private func endMarquee() {
        guard isMarqueeSelecting else { return }
        isMarqueeSelecting = false
        allowsSelectionChange = false
        eventDelegate?.marqueeChanged(selectionIndexPaths, finished: true)
    }

    override func rightMouseDown(with event: NSEvent) {
        showContextMenu(for: event)
    }

    private func showContextMenu(for event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if let path = indexPathForItem(at: pt) {
            eventDelegate?.rightClick(at: path, event: event)
        } else {
            super.rightMouseDown(with: event)
        }
    }

    /// The menu AppKit asks for itself, for a Control-click before `mouseDown`
    /// sees it, or for assistive apps: the image's, as a right-click shows.
    override func menu(for event: NSEvent) -> NSMenu? {
        let pt = convert(event.locationInWindow, from: nil)
        guard let path = indexPathForItem(at: pt) else { return super.menu(for: event) }
        return eventDelegate?.menu(at: path)
    }

    // NSCollectionViewDelegate's validateDrop/acceptDrop are only called when the cursor is
    // over an ITEM area — they miss section headers entirely. Overriding these NSView-level
    // methods guarantees we see every cursor position including collapsed section headers.

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        draggingUpdated(sender)
    }

    /// Only the gallery's own images move between boards. A file dragged in from
    /// Finder carries the same file URL type, so it is turned away here.
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard isOwnDrag(sender) else { return [] }
        eventDelegate?.dragUpdated(sender, in: self)
        return .move
    }

    override func draggingExited(_: (any NSDraggingInfo)?) {
        eventDelegate?.dragExited(in: self)
    }

    override func prepareForDragOperation(_: NSDraggingInfo) -> Bool {
        true
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard isOwnDrag(sender) else { return false }
        return eventDelegate?.dropPerformed(sender, in: self) ?? false
    }

    private func isOwnDrag(_ sender: NSDraggingInfo) -> Bool {
        (sender.draggingSource as AnyObject?) === self
    }

    /// Edit ▸ Copy (⌘C). The menu's key equivalent fires before `keyDown`, so ⌘C
    /// arrives here through the responder chain, not as a key event.
    @objc func copy(_: Any?) {
        eventDelegate?.copyKeyPressed()
    }

    /// Edit ▸ Delete: the selection to the Trash, as ⌫ does (HIG-W2-06).
    @objc func delete(_: Any?) {
        eventDelegate?.deleteKeyPressed()
    }

    /// Edit ▸ Select All (⌘A): every image the grid shows.
    override func selectAll(_: Any?) {
        eventDelegate?.selectAllPressed()
    }
}

extension GalleryNSCollectionView: NSMenuItemValidation {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(copy(_:)), #selector(delete(_:)): eventDelegate?.canCopy ?? false
        case #selector(selectAll(_:)): numberOfSections > 0 && (0 ..< numberOfSections).contains { numberOfItems(inSection: $0) > 0 }
        default: true
        }
    }
}

// MARK: - Event protocol

protocol GalleryCollectionViewEvents: AnyObject {
    /// Whether Edit ▸ Copy (⌘C) and Delete have a selection to act on.
    var canCopy: Bool { get }
    /// The previewed image's cell, when it is on screen.
    var anchorCellView: GalleryCellView? { get }
    /// Where the previewed image sits in the grid, when it is shown.
    var anchorPath: IndexPath? { get }
    func singleClick(at path: IndexPath)
    func commandClick(at path: IndexPath)
    func shiftClick(at path: IndexPath)
    func doubleClick(at path: IndexPath)
    func didNavigate(to path: IndexPath)
    /// ⇧ and an arrow.
    func extendSelection(_ direction: GalleryGridNavigation.Direction)
    /// The rubber band's selection as it changes, and when the drag ends.
    func marqueeChanged(_ paths: Set<IndexPath>, finished: Bool)
    func rightClick(at path: IndexPath, event: NSEvent)
    func menu(at path: IndexPath) -> NSMenu?
    func openPressed()
    func deleteKeyPressed()
    func escapeKeyPressed()
    func selectAllPressed()
    func cullFlagKeyPressed(_ flag: PickFlag?)
    func cullRatingKeyPressed(_ rating: Int)
    func compareKeyPressed()
    /// Edit ▸ Copy (⌘C) with the grid focused.
    func copyKeyPressed()
    // Drag destination — view-level so they fire over headers, not only over items
    func dragUpdated(_ info: NSDraggingInfo, in cv: GalleryNSCollectionView)
    func dropPerformed(_ info: NSDraggingInfo, in cv: GalleryNSCollectionView) -> Bool
    func dragExited(in cv: GalleryNSCollectionView)
}

// MARK: - NSViewRepresentable

struct GalleryCollectionView: NSViewRepresentable {
    // MARK: - Coordinator

    final class Coordinator: NSObject, NSCollectionViewDataSource, NSCollectionViewDelegateFlowLayout,
        GalleryCollectionViewEvents, GalleryCellActions, NSMenuDelegate {
        var parent: GalleryCollectionView
        var sections: [GallerySection] = []
        var dropTargetBoard: String?
        /// The last ``GalleryScrollRequest`` scrolled to, so each one scrolls once.
        var handledScroll: UUID?
        /// The image a context menu is open on, ringed while the menu is up.
        var menuTargetId: UUID?
        /// The previewed image VoiceOver was last moved to.
        var focusedAnchorId: UUID?
        weak var collectionView: GalleryNSCollectionView?

        var canCopy: Bool {
            !parent.multiSelectionIds.isEmpty
        }

        var anchorCellView: GalleryCellView? {
            guard let path = anchorPath else { return nil }
            return (collectionView?.item(at: path) as? GalleryCell)?.cellView
        }

        var anchorPath: IndexPath? {
            parent.anchorItemId.flatMap { path(of: $0) }
        }

        init(_ parent: GalleryCollectionView) {
            self.parent = parent
        }

        // MARK: Data source

        func numberOfSections(in _: NSCollectionView) -> Int {
            sections.count
        }

        func collectionView(_: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
            sections[section].visibleItems.count
        }

        func collectionView(_ cv: NSCollectionView, itemForRepresentedObjectAt path: IndexPath) -> NSCollectionViewItem {
            // swiftlint:disable:next force_cast
            let cell = cv.makeItem(withIdentifier: GalleryCell.reuseID, for: path) as! GalleryCell
            let item = sections[path.section].visibleItems[path.item]
            configure(cell, with: item)
            parent.onItemAppear(item)
            return cell
        }

        fileprivate func configure(_ cell: GalleryCell, with item: GalleryItem) {
            let selection = parent.multiSelectionIds
            let state = GalleryCellState(
                isSelected: item.id == parent.selectedItemId,
                isInMultiSelection: selection.count > 1 && selection.contains(item.id),
                dimsUnselected: selection.count > 1,
                isMenuTarget: item.id == menuTargetId
            )
            cell.configure(item: item, state: state, actions: self)
        }

        /// Redraws the cells on screen: a thumbnail loaded, or the selection or
        /// the menu target changed.
        func refreshVisibleCells() {
            guard let cv = collectionView else { return }
            for path in cv.indexPathsForVisibleItems() {
                guard let item = item(at: path), let cell = cv.item(at: path) as? GalleryCell else { continue }
                configure(cell, with: item)
            }
        }

        func item(at path: IndexPath) -> GalleryItem? {
            guard path.section < sections.count, path.item < sections[path.section].visibleItems.count else { return nil }
            return sections[path.section].visibleItems[path.item]
        }

        func path(of id: UUID) -> IndexPath? {
            for (si, sec) in sections.enumerated() {
                if let ii = sec.visibleItems.firstIndex(where: { $0.id == id }) {
                    return IndexPath(item: ii, section: si)
                }
            }
            return nil
        }

        func headerActions(for board: String) -> SectionHeaderActions {
            SectionHeaderActions(
                onToggle: { [weak self] all in self?.parent.onToggleSection(board, all) },
                onSetAllExpanded: { [weak self] expanded in self?.parent.onSetAllExpanded(expanded) },
                onRename: board == "Default" ? nil : { [weak self] in self?.parent.onRenameBoard(board) },
                onDelete: board == "Default" ? nil : { [weak self] in self?.parent.onDeleteBoard(board) }
            )
        }

        func collectionView(
            _ cv: NSCollectionView,
            viewForSupplementaryElementOfKind kind: NSCollectionView.SupplementaryElementKind,
            at path: IndexPath
        ) -> NSView {
            guard kind == NSCollectionView.elementKindSectionHeader else { return NSView() }
            let anyView = cv.makeSupplementaryView(
                ofKind: kind,
                withIdentifier: GallerySectionHeader.reuseID,
                for: path
            )
            // swiftlint:disable:next force_cast
            let header = anyView as! GallerySectionHeader
            let sec = sections[path.section]
            header.configure(
                name: sec.board, count: sec.items.count,
                isExpanded: sec.isExpanded, isDropTarget: dropTargetBoard == sec.board,
                actions: headerActions(for: sec.board)
            )
            return header
        }

        // MARK: Layout delegate

        func collectionView(
            _ cv: NSCollectionView,
            layout _: NSCollectionViewLayout,
            sizeForItemAt _: IndexPath
        ) -> NSSize {
            let leftInset = 8.0, rightInset = 18.0, spacing = 4.0, minCell = 64.0
            let available = max(0, cv.bounds.width - leftInset - rightInset)
            let numCols = max(1, floor((available + spacing) / (minCell + spacing)))
            let cellW = floor((available - (numCols - 1) * spacing) / numCols)
            return NSSize(width: cellW, height: cellW)
        }

        // MARK: GalleryCollectionViewEvents

        func singleClick(at path: IndexPath) {
            item(at: path).map { parent.onSelect($0) }
        }

        func commandClick(at path: IndexPath) {
            item(at: path).map { parent.onMultiToggle($0) }
        }

        func shiftClick(at path: IndexPath) {
            item(at: path).map { parent.onRangeSelect($0) }
        }

        func doubleClick(at path: IndexPath) {
            item(at: path).map { open($0) }
        }

        func didNavigate(to path: IndexPath) {
            item(at: path).map { parent.onSelect($0) }
        }

        func extendSelection(_ direction: GalleryGridNavigation.Direction) {
            // The range's end, or the anchor once a collapse or filter hid that end.
            guard let cv = collectionView,
                  let origin = parent.rangeEndId.flatMap({ path(of: $0) }) ?? anchorPath else { return }
            var cells: [(path: IndexPath, frame: CGRect)] = []
            for (si, sec) in sections.enumerated() {
                for ii in sec.visibleItems.indices {
                    let path = IndexPath(item: ii, section: si)
                    // Through the collection view, which brings an invalidated layout up to date.
                    if let frame = cv.layoutAttributesForItem(at: path)?.frame {
                        cells.append((path, frame))
                    }
                }
            }
            guard let target = GalleryGridNavigation.neighbor(of: origin, direction, cells: cells),
                  let item = item(at: target) else { return }
            parent.onRangeSelect(item)
            cv.scrollToItems(at: [target], scrollPosition: .nearestHorizontalEdge)
        }

        func marqueeChanged(_ paths: Set<IndexPath>, finished: Bool) {
            // Grid order, so the first is the one previewed when the anchor isn't in it.
            let ids = paths.sorted().compactMap { item(at: $0)?.id }
            parent.onMarquee(ids, finished)
        }

        func openPressed() {
            guard let id = parent.anchorItemId, let path = path(of: id), let item = item(at: path) else { return }
            parent.onOpen(item)
        }

        func selectAllPressed() {
            parent.onSelectAll()
        }

        func menu(at path: IndexPath) -> NSMenu? {
            item(at: path).map { menuWithTargetRing(for: $0) }
        }

        // MARK: Cell VoiceOver actions

        func select(_ item: GalleryItem) {
            parent.onSelect(item)
        }

        func showMenu(for item: GalleryItem, in view: NSView) {
            popUpMenu(for: item) { menu in
                menu.popUp(positioning: nil, at: NSPoint(x: view.bounds.midX, y: view.bounds.midY), in: view)
            }
        }

        func customActions(for item: GalleryItem) -> [NSAccessibilityCustomAction] {
            let reject = String(localized: "Reject", comment: "Flags images as rejects: a command, also its Edit ▸ Undo action name")
            let unflag = String(localized: "Remove Flag", comment: "Undo action name: clearing pick or reject flags")
            let unrate = String(localized: "Remove Rating", comment: "VoiceOver action on a gallery image")
            let open = String(localized: "View Full Size", comment: "Opens the full-size viewer: menu item and VoiceOver action")
            let trash = String(localized: "Move to Trash", comment: "Moves images to the Trash: menu item and undo action name")
            var named: [(String, () -> Void)] = [
                (String(localized: "Pick", comment: "VoiceOver action: flag a gallery image as a pick"), { [weak self] in
                    self?.parent.onSetFlagItem(item, .pick)
                }),
                (reject, { [weak self] in self?.parent.onSetFlagItem(item, .reject) }),
                (unflag, { [weak self] in self?.parent.onSetFlagItem(item, nil) }),
            ]
            named += (1 ... 5).map { stars in
                (String(localized: "Rate \(stars) Stars", comment: "VoiceOver action on a gallery image"), { [weak self] in
                    self?.parent.onSetRatingItem(item, stars)
                })
            }
            named += [
                (unrate, { [weak self] in self?.parent.onSetRatingItem(item, 0) }),
                (open, { [weak self] in self?.open(item) }),
                (String(localized: "Compare", comment: "VoiceOver action: open Compare on a gallery image"), { [weak self] in
                    self?.parent.onCompareItem(item)
                }),
                (trash, { [weak self] in self?.parent.onDeleteRequest(item) }),
            ]
            return named.map { name, run in
                NSAccessibilityCustomAction(name: name) {
                    run()
                    return true
                }
            }
        }

        /// Selects the image and opens it full size.
        private func open(_ item: GalleryItem) {
            parent.onSelect(item)
            parent.onOpen(item)
        }

        func deleteKeyPressed() {
            guard !parent.multiSelectionIds.isEmpty else { return }
            parent.onDeleteSelection()
        }

        func escapeKeyPressed() {
            parent.onEscape()
        }

        func cullFlagKeyPressed(_ flag: PickFlag?) {
            parent.onCullFlag(flag)
        }

        func cullRatingKeyPressed(_ rating: Int) {
            parent.onCullRating(rating)
        }

        func compareKeyPressed() {
            parent.onCompareKey()
        }

        func copyKeyPressed() {
            parent.onCopySelection()
        }

        /// Allow selection changes only during keyboard navigation (arrow keys) and marquee
        /// drags; block on mouse clicks. This lets NSCollectionView drive those while we own
        /// click-based selection.
        func collectionView(_ cv: NSCollectionView, shouldSelectItemsAt paths: Set<IndexPath>) -> Set<IndexPath> {
            (cv as? GalleryNSCollectionView)?.allowsSelectionChange == true ? paths : []
        }

        func collectionView(_ cv: NSCollectionView, shouldDeselectItemsAt paths: Set<IndexPath>) -> Set<IndexPath> {
            (cv as? GalleryNSCollectionView)?.allowsSelectionChange == true ? paths : []
        }

        func collectionView(_ cv: NSCollectionView, didSelectItemsAt _: Set<IndexPath>) {
            reportMarquee(in: cv)
        }

        func collectionView(_ cv: NSCollectionView, didDeselectItemsAt _: Set<IndexPath>) {
            reportMarquee(in: cv)
        }

        /// The rubber band as it grows, so the cells show it during the drag.
        private func reportMarquee(in cv: NSCollectionView) {
            guard let cv = cv as? GalleryNSCollectionView, cv.isMarqueeSelecting else { return }
            marqueeChanged(cv.selectionIndexPaths, finished: false)
        }

        func rightClick(at path: IndexPath, event: NSEvent) {
            guard let item = item(at: path), let cv = collectionView else { return }
            popUpMenu(for: item) { NSMenu.popUpContextMenu($0, with: event, for: cv) }
        }

        private func popUpMenu(for item: GalleryItem, show: (NSMenu) -> Void) {
            show(menuWithTargetRing(for: item))
        }

        /// `item`'s menu, ringing the image until the menu closes when the menu acts
        /// on it alone, not on the selection (HIG-W6-02).
        private func menuWithTargetRing(for item: GalleryItem) -> NSMenu {
            let menu = buildMenu(for: item)
            menu.delegate = self
            if !parent.multiSelectionIds.contains(item.id) {
                menuTargetId = item.id
                refreshVisibleCells()
            }
            return menu
        }

        func menuDidClose(_: NSMenu) {
            guard menuTargetId != nil else { return }
            menuTargetId = nil
            refreshVisibleCells()
        }

        // MARK: Drag source

        func collectionView(
            _: NSCollectionView,
            pasteboardWriterForItemAt path: IndexPath
        ) -> (any NSPasteboardWriting)? {
            guard path.section < sections.count,
                  path.item < sections[path.section].visibleItems.count else { return nil }
            return GalleryDragPayload.item(
                for: sections[path.section].visibleItems[path.item].path,
                removeSettings: parent.removeSettings
            )
        }

        // MARK: Drop destination — handled at NSView level (see GalleryNSCollectionView overrides)
        // validateDrop / acceptDrop are NOT used; the view overrides fire for all cursor
        // positions including section headers, which the delegate-based API misses.

        func dragUpdated(_ info: NSDraggingInfo, in cv: GalleryNSCollectionView) {
            let section = sectionAt(draggingInfo: info, cv: cv)
            let newBoard = section.map { sections[$0].board }
            guard newBoard != dropTargetBoard else { return }
            let old = dropTargetBoard
            dropTargetBoard = newBoard
            refreshDragHighlight(oldBoard: old, newBoard: newBoard, in: cv)
        }

        func dropPerformed(_ info: NSDraggingInfo, in cv: GalleryNSCollectionView) -> Bool {
            let old = dropTargetBoard
            dropTargetBoard = nil
            refreshDragHighlight(oldBoard: old, newBoard: nil, in: cv)
            guard let si = sectionAt(draggingInfo: info, cv: cv), si < sections.count else { return false }
            let board = sections[si].board

            // Collect all dragged items (one per NSDraggingItem in native multi-drag).
            var draggedItems: [GalleryItem] = []
            let allVisible = sections.flatMap(\.visibleItems)
            info.enumerateDraggingItems(
                options: [],
                for: nil,
                classes: [NSPasteboardItem.self],
                searchOptions: [:]
            ) { draggingItem, _, _ in
                guard let pbItem = draggingItem.item as? NSPasteboardItem,
                      let itemPath = GalleryDragPayload.path(from: pbItem),
                      let item = allVisible.first(where: { $0.path == itemPath }),
                      item.board != board else { return }
                draggedItems.append(item)
            }
            guard !draggedItems.isEmpty else { return false }

            // If any dragged item is in the selection, let onMoveToBoard trigger batchMove once
            // (which moves all selected items). Otherwise move the dragged items together.
            if draggedItems.contains(where: { parent.multiSelectionIds.contains($0.id) }) {
                parent.onMoveToBoard(draggedItems[0], board)
            } else {
                parent.onMoveItems(draggedItems, board)
            }
            return true
        }

        func dragExited(in cv: GalleryNSCollectionView) {
            guard dropTargetBoard != nil else { return }
            let old = dropTargetBoard
            dropTargetBoard = nil
            if let old {
                refreshDragHighlight(oldBoard: old, newBoard: nil, in: cv)
            }
        }

        private func sectionAt(draggingInfo: NSDraggingInfo, cv: NSCollectionView) -> Int? {
            // Use layout attributes for detection — this works for both open and collapsed
            // sections because the layout always calculates every header's frame regardless of
            // whether a view has been instantiated.  supplementaryView(forElementKind:at:) only
            // returns on-screen views (nil for collapsed 0-item sections) so we avoid it here.
            let loc = cv.convert(draggingInfo.draggingLocation, from: nil)
            guard let layout = cv.collectionViewLayout as? NSCollectionViewFlowLayout else { return nil }

            for si in 0 ..< sections.count {
                let path = IndexPath(item: 0, section: si)
                if let hAttrs = layout.layoutAttributesForSupplementaryView(
                    ofKind: NSCollectionView.elementKindSectionHeader, at: path
                ), hAttrs.frame.contains(loc) {
                    return si
                }
            }

            // Fallback: cursor is over an item in an open section.
            let band = CGRect(x: 0, y: loc.y - 15, width: max(cv.bounds.width, 1), height: 30)
            let attrs = layout.layoutAttributesForElements(in: band)
            for attr in attrs where attr.representedElementCategory == .item {
                if let sec = attr.indexPath?.section, sec < sections.count {
                    return sec
                }
            }
            return nil
        }

        func collectionView(
            _ cv: NSCollectionView,
            draggingSession _: NSDraggingSession,
            endedAt _: NSPoint,
            dragOperation _: NSDragOperation
        ) {
            guard dropTargetBoard != nil else { return }
            let old = dropTargetBoard
            dropTargetBoard = nil
            refreshDragHighlight(oldBoard: old, newBoard: nil, in: cv)
        }

        private func refreshDragHighlight(oldBoard: String?, newBoard: String?, in cv: NSCollectionView) {
            let toRefresh = Set([oldBoard, newBoard].compactMap { $0 })
            // Try supplementaryView first (works for open, visible sections).
            // For collapsed sections supplementaryView returns nil, so also walk the
            // scroll view's full subview tree which covers views NSCollectionView may place
            // outside cv.subviews (e.g. in the clip view for sticky/floating headers).
            var found = Set<String>()
            for si in 0 ..< sections.count {
                let sec = sections[si]
                guard toRefresh.contains(sec.board) else { continue }
                let path = IndexPath(item: 0, section: si)
                if let header = cv.supplementaryView(
                    forElementKind: NSCollectionView.elementKindSectionHeader, at: path
                ) as? GallerySectionHeader {
                    header.configure(
                        name: sec.board, count: sec.items.count,
                        isExpanded: sec.isExpanded,
                        isDropTarget: sec.board == newBoard,
                        actions: headerActions(for: sec.board)
                    )
                    found.insert(sec.board)
                }
            }
            // For any board not yet updated, search the scroll view's subview tree.
            let remaining = toRefresh.subtracting(found)
            guard !remaining.isEmpty,
                  let root = cv.enclosingScrollView else { return }
            for header in viewTreeHeaders(in: root) {
                guard let name = header.boardName, remaining.contains(name),
                      let sec = sections.first(where: { $0.board == name }) else { continue }
                header.configure(
                    name: sec.board, count: sec.items.count,
                    isExpanded: sec.isExpanded,
                    isDropTarget: sec.board == newBoard,
                    actions: headerActions(for: sec.board)
                )
            }
        }

        private func viewTreeHeaders(in view: NSView) -> [GallerySectionHeader] {
            var result: [GallerySectionHeader] = []
            for sub in view.subviews {
                if let h = sub as? GallerySectionHeader {
                    result.append(h)
                } else {
                    result.append(contentsOf: viewTreeHeaders(in: sub))
                }
            }
            return result
        }

        // MARK: Context menu builder

        /// Appends Flag and Rating submenus, with a checkmark on the item's current state.
        private func addCullMenuItems(to menu: NSMenu, for item: GalleryItem) {
            let flagMenu = NSMenu(title: "Flag")
            let pick = menuItem("Pick") { [weak self] in self?.parent.onSetFlagItem(item, .pick) }
            pick.state = item.flag == .pick ? .on : .off
            let reject = menuItem("Reject") { [weak self] in self?.parent.onSetFlagItem(item, .reject) }
            reject.state = item.flag == .reject ? .on : .off
            let unflag = menuItem(String(localized: "None", comment: "Gallery menu: no flag, or no rating")) { [weak self] in
                self?.parent.onSetFlagItem(
                    item,
                    nil
                )
            }
            unflag.state = item.flag == nil ? .on : .off
            flagMenu.addItem(pick)
            flagMenu.addItem(reject)
            flagMenu.addItem(unflag)
            let flagItem = NSMenuItem(title: "Flag", action: nil, keyEquivalent: "")
            flagItem.submenu = flagMenu
            menu.addItem(flagItem)

            let ratingMenu = NSMenu(title: "Rating")
            let none = menuItem(String(localized: "None", comment: "Gallery menu: no flag, or no rating")) { [weak self] in
                self?.parent.onSetRatingItem(
                    item,
                    0
                )
            }
            none.state = item.rating == 0 ? .on : .off
            ratingMenu.addItem(none)
            for stars in 1 ... 5 {
                let entry = menuItem(String(repeating: "★", count: stars)) { [weak self] in
                    self?.parent.onSetRatingItem(item, stars)
                }
                entry.state = item.rating == stars ? .on : .off
                ratingMenu.addItem(entry)
            }
            let ratingItem = NSMenuItem(title: "Rating", action: nil, keyEquivalent: "")
            ratingItem.submenu = ratingMenu
            menu.addItem(ratingItem)
        }

        /// Apply Settings / Remix, when the item has settings to replay, and the
        /// active family's source-image item, when that family has a source input.
        private func addReplayAndSourceItems(to menu: NSMenu, for item: GalleryItem) {
            let sidecar = item.replaySidecar
            let sourceImage = parent.sourceImage
            guard sidecar != nil || sourceImage != nil else { return }
            menu.addItem(.separator())
            if let sidecar {
                menu.addItem(menuItem("Apply Settings") { [weak self] in self?.parent.onReplay(sidecar, .applySettings) })
                menu.addItem(menuItem("Remix (new seed)") { [weak self] in self?.parent.onReplay(sidecar, .remix) })
            }
            if let sourceImage {
                menu.addItem(menuItem(sourceImage.input.title) { sourceImage.use(item.path) })
            }
            menu.addItem(.separator())
        }

        private func buildMenu(for item: GalleryItem) -> NSMenu {
            let menu = NSMenu()

            // Copies the whole selection when the right-clicked item is part of it,
            // like the other context actions; the title says how many.
            let selected = parent.multiSelectionIds
            let copyCount = selected.contains(item.id) ? selected.count : 1
            let copyTitle = copyCount > 1 ? "Copy \(copyCount) Images" : "Copy Image"
            menu.addItem(menuItem(copyTitle) { [weak self] in self?.parent.onCopyItem(item) })
            // The right-clicked image's own prompt and seed, whatever else is selected.
            let info = ImageMetadataInfo(galleryItem: item)
            if !info.prompt.isEmpty {
                menu.addItem(menuItem("Copy Prompt") { PathCopy.copy(info.prompt) })
            }
            if let seed = info.seed {
                menu.addItem(menuItem("Copy Seed") { PathCopy.copy(String(seed)) })
            }

            menu.addItem(.separator())
            addCullMenuItems(to: menu, for: item)
            menu.addItem(menuItem("Compare") { [weak self] in self?.parent.onCompareItem(item) })
            menu.addItem(menuItem("Upscale…") { [weak self] in self?.parent.onUpscale(item.path) })

            addReplayAndSourceItems(to: menu, for: item)

            let allBoards = sections.map(\.board)
            // A submenu, so no ellipsis: choosing a folder moves at once.
            let moveTitle = String(localized: "Move to", comment: "Gallery menu: the folders to move images to")
            let boardsMenu = NSMenu(title: moveTitle)
            boardsMenu.addItem(menuItem("Default") { [weak self] in self?.parent.onMoveToBoard(item, "Default") })
            // A folder is left out only when every image the move takes is already in it.
            let movingBoards = selected.contains(item.id)
                ? Set(sections.lazy.flatMap(\.items).filter { selected.contains($0.id) }.map(\.board))
                : [item.board]
            let others = allBoards.filter { $0 != "Default" && movingBoards != [$0] }
            if !others.isEmpty {
                boardsMenu.addItem(.separator())
                for board in others {
                    boardsMenu.addItem(menuItem(board) { [weak self] in self?.parent.onMoveToBoard(item, board) })
                }
            }
            boardsMenu.addItem(.separator())
            boardsMenu.addItem(menuItem("New Folder…") { [weak self] in self?.parent.onNewGroup(item) })
            let boardsItem = NSMenuItem(title: moveTitle, action: nil, keyEquivalent: "")
            boardsItem.submenu = boardsMenu
            menu.addItem(boardsItem)

            menu.addItem(.separator())
            menu.addItem(menuItem("Remove Prompt and Settings") { [weak self] in self?.parent.onStripMetadata(item) })
            let pathTitle = copyCount > 1 ? "Copy \(copyCount) Paths" : "Copy Path"
            let copyPathMenu = NSMenu(title: pathTitle)
            copyPathMenu.addItem(menuItem("Relative") { [weak self] in self?.parent.onCopyPath(item, true) })
            copyPathMenu.addItem(menuItem("Absolute") { [weak self] in self?.parent.onCopyPath(item, false) })
            let copyPathItem = NSMenuItem(title: pathTitle, action: nil, keyEquivalent: "")
            copyPathItem.submenu = copyPathMenu
            menu.addItem(copyPathItem)
            let revealTitle = copyCount > 1
                ? String(localized: "Show \(copyCount) in Finder", comment: "Gallery context menu, several images")
                : String(localized: "Show in Finder", comment: "Gallery context menu: shows the image in a Finder window")
            menu.addItem(menuItem(revealTitle) { [weak self] in self?.parent.onRevealInFinder(item) })
            let trashTitle = copyCount > 1
                ? String(localized: "Move \(copyCount) Images to Trash", comment: "Gallery context menu, several images")
                : String(localized: "Move to Trash", comment: "Moves images to the Trash: menu item and undo action name")
            menu.addItem(menuItem(trashTitle) { [weak self] in self?.parent.onDeleteRequest(item) })

            return menu
        }
    }

    // Data
    var sections: [GallerySection]
    var selectedItemId: UUID?
    var multiSelectionIds: Set<UUID>
    var anchorItemId: UUID?
    /// The far end of the last range, where ⇧ and an arrow move from; nil
    /// moves from the anchor.
    var rangeEndId: UUID?
    /// Brings an image into view once, as after an undo puts it back.
    var scrollRequest: GalleryScrollRequest?
    /// Whether an image dragged to another app is a clean copy
    /// (``AppSettings/removeSettingsWhenSharing``).
    var removeSettings: Bool
    // Callbacks
    var onSelect: (GalleryItem) -> Void
    var onMultiToggle: (GalleryItem) -> Void
    var onRangeSelect: (GalleryItem) -> Void
    /// The rubber band's images in grid order, and whether the drag has ended.
    var onMarquee: ([UUID], Bool) -> Void
    /// Edit ▸ Select All.
    var onSelectAll: () -> Void
    /// Double-click, Space or Return: the image full size.
    var onOpen: (GalleryItem) -> Void
    var onItemAppear: (GalleryItem) -> Void
    var onDeleteRequest: (GalleryItem) -> Void
    var onCopyPath: (GalleryItem, Bool) -> Void
    /// ⌫ or ⇧⌫ with images selected.
    var onDeleteSelection: () -> Void
    var onCopyItem: (GalleryItem) -> Void
    var onCopySelection: () -> Void
    var onCullFlag: (PickFlag?) -> Void
    var onCullRating: (Int) -> Void
    var onCompareKey: () -> Void
    var onCompareItem: (GalleryItem) -> Void
    var onSetFlagItem: (GalleryItem, PickFlag?) -> Void
    var onSetRatingItem: (GalleryItem, Int) -> Void
    var onReplay: (AnySidecar, ReplayMode) -> Void
    /// The active family's source-image item, or nil when it has no source input.
    var sourceImage: SourceImageAction?
    var onUpscale: (String) -> Void
    var onMoveToBoard: (GalleryItem, String) -> Void
    /// Dragged images, none of them selected, moved as one.
    var onMoveItems: ([GalleryItem], String) -> Void
    var onNewGroup: (GalleryItem) -> Void
    var onStripMetadata: (GalleryItem) -> Void
    var onRevealInFinder: (GalleryItem) -> Void
    /// A folder's header; true with Option held, for every folder.
    var onToggleSection: (String, Bool) -> Void
    var onSetAllExpanded: (Bool) -> Void
    var onRenameBoard: (String) -> Void
    var onDeleteBoard: (String) -> Void
    var onEscape: () -> Void

    func makeNSView(context: Context) -> NSScrollView {
        let cv = GalleryNSCollectionView()
        cv.eventDelegate = context.coordinator

        let layout = NSCollectionViewFlowLayout()
        layout.minimumInteritemSpacing = 4
        layout.minimumLineSpacing = 4
        layout.sectionInset = NSEdgeInsets(top: 0, left: 8, bottom: 8, right: 18)
        layout.headerReferenceSize = NSSize(width: 0, height: 30)
        cv.collectionViewLayout = layout

        cv.dataSource = context.coordinator
        cv.delegate = context.coordinator
        cv.isSelectable = true
        cv.allowsMultipleSelection = true // Native multi-item drag; we block user-driven changes via delegate
        cv.backgroundColors = [.clear]
        cv.register(GalleryCell.self, forItemWithIdentifier: GalleryCell.reuseID)
        cv.register(
            GallerySectionHeader.self,
            forSupplementaryViewOfKind: NSCollectionView.elementKindSectionHeader,
            withIdentifier: GallerySectionHeader.reuseID
        )
        cv.registerForDraggedTypes([.fileURL, OutgoingImages.privatePathType])
        cv.setDraggingSourceOperationMask(.move, forLocal: true)
        cv.setDraggingSourceOperationMask(.copy, forLocal: false)

        context.coordinator.collectionView = cv
        context.coordinator.parent = self

        let scrollView = NSScrollView()
        scrollView.documentView = cv
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        // The scroller style follows System Settings ▸ Appearance ▸ Show scroll
        // bars, so "Always" gives the gallery a scroll bar (HIG-W4-26).
        scrollView.drawsBackground = false
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 5)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        let coord = context.coordinator
        guard let cv = scrollView.documentView as? GalleryNSCollectionView else { return }
        coord.parent = self

        // Compared in place, with early exit. Mapping both sides into arrays of id
        // arrays allocated twice per update — and near the window's minimum width the
        // gallery pane's width tracks the drag, so this runs every resize frame.
        let structureChanged = galleryStructureChanged(from: coord.sections, to: sections)

        coord.sections = sections

        if structureChanged {
            let cvHadFocus = isGalleryInResponderChain(scrollView: scrollView, window: cv.window)
            cv.reloadData()
            if cvHadFocus {
                cv.window?.makeFirstResponder(cv)
            }
        } else {
            // Refresh visible cells — thumbnail may have loaded or selection changed
            coord.refreshVisibleCells()
        }

        // Keep NSCollectionView's selectionIndexPaths in sync with our unified selection so it
        // knows which items to include in native multi-item drag sessions.
        var wantedPaths = Set<IndexPath>()
        for (si, sec) in sections.enumerated() {
            for (ii, item) in sec.visibleItems.enumerated() where multiSelectionIds.contains(item.id) {
                wantedPaths.insert(IndexPath(item: ii, section: si))
            }
        }
        if cv.selectionIndexPaths != wantedPaths {
            cv.selectionIndexPaths = wantedPaths
        }

        if let request = scrollRequest, request.token != coord.handledScroll,
           sections.contains(where: { $0.visibleItems.contains { $0.id == request.itemId } }) {
            coord.handledScroll = request.token
            // After a reload the layout isn't done yet; scroll once it is, finding
            // the image again in case the sections changed in between.
            DispatchQueue.main.async {
                let current = coord.sections
                guard let si = current.firstIndex(where: { $0.visibleItems.contains { $0.id == request.itemId } }),
                      let ii = current[si].visibleItems.firstIndex(where: { $0.id == request.itemId }) else { return }
                cv.scrollToItems(at: [IndexPath(item: ii, section: si)], scrollPosition: .nearestHorizontalEdge)
            }
        }

        // Refresh visible section headers
        for sectionIdx in 0 ..< sections.count {
            let path = IndexPath(item: 0, section: sectionIdx)
            if let header = cv.supplementaryView(
                forElementKind: NSCollectionView.elementKindSectionHeader, at: path
            ) as? GallerySectionHeader {
                let sec = sections[sectionIdx]
                header.configure(
                    name: sec.board, count: sec.items.count,
                    isExpanded: sec.isExpanded, isDropTarget: coord.dropTargetBoard == sec.board,
                    actions: coord.headerActions(for: sec.board)
                )
            }
        }

        moveVoiceOverToAnchor(cv, coord: coord)
    }

    /// When the keyboard moves the preview to another image, VoiceOver follows
    /// it there and reads it, as it does in a Finder window (HIG-W7-04).
    private func moveVoiceOverToAnchor(_ cv: GalleryNSCollectionView, coord: Coordinator) {
        guard anchorItemId != coord.focusedAnchorId else { return }
        coord.focusedAnchorId = anchorItemId
        guard anchorItemId != nil, cv.window?.firstResponder === cv else { return }
        // After a reload the cell may not be laid out yet.
        DispatchQueue.main.async {
            guard let view = coord.anchorCellView else { return }
            NSAccessibility.post(element: cv, notification: .selectedChildrenChanged)
            NSAccessibility.post(element: view, notification: .focusedUIElementChanged)
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }
}

/// Whether the section/item structure differs enough to need a full `reloadData`.
/// Walks both sides in place and bails on the first mismatch — no intermediate arrays,
/// because this runs on every `updateNSView`, and near the window's minimum width the
/// gallery pane's width tracks the drag, so that is every resize frame.
private func galleryStructureChanged(from old: [GallerySection], to new: [GallerySection]) -> Bool {
    guard old.count == new.count else { return true }
    for (lhs, rhs) in zip(old, new) {
        guard lhs.board == rhs.board,
              lhs.isExpanded == rhs.isExpanded,
              lhs.items.count == rhs.items.count else { return true }
        for (a, b) in zip(lhs.items, rhs.items) where a.id != b.id {
            return true
        }
    }
    return false
}

// MARK: - Focus helper

/// Returns true if the window's current first responder is within `scrollView`'s view hierarchy.
/// Used to decide whether to restore first-responder after a reload — we restore only when
/// focus was already inside the gallery, so we never steal focus from the params panel.
private func isGalleryInResponderChain(scrollView: NSScrollView, window: NSWindow?) -> Bool {
    guard let fr = window?.firstResponder as? NSView else { return false }
    var view: NSView? = fr
    while let v = view {
        if v === scrollView {
            return true
        }
        view = v.superview
    }
    return false
}

// MARK: - GallerySection model

/// A one-time request to scroll the grid to an image. A new token asks again.
struct GalleryScrollRequest: Equatable {
    let itemId: UUID
    let token = UUID()
}

struct GallerySection {
    let board: String
    let items: [GalleryItem]
    let isExpanded: Bool

    /// Items actually shown in the grid (empty when collapsed).
    var visibleItems: [GalleryItem] {
        isExpanded ? items : []
    }
}

extension KeyboardShortcutCatalog {
    static let gallery = Section("Gallery", [
        Entry("Move between images (← and → stay within a board)", ["←"], ["→"], ["↑"], ["↓"]),
        Entry("Extend the selection", ["⇧", "←"], ["⇧", "→"], ["⇧", "↑"], ["⇧", "↓"]),
        Entry("Select every image shown", ["⌘", "A"]),
        Entry("View the image full size (or double-click it)", [KeyboardShortcutCatalog.spaceKey], ["↵"]),
        Entry("Flag as pick, then move to the next image", ["P"]),
        Entry("Reject, then move to the next image", ["X"]),
        Entry("Remove the flag", ["U"]),
        Entry("Set the star rating", ["0–5"]),
        Entry("Compare", ["C"]),
        Entry("Copy the selected images", ["⌘", "C"]),
        Entry("Move the selection to the Trash", ["⌫"], ["⌦"]),
        Entry("Move all rejected images to the Trash", deleteRejected),
        Entry("Clear the selection", ["⎋"]),
    ])
}
