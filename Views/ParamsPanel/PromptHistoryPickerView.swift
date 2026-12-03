import SwiftUI

/// Searchable list of previously queued prompts (recorded in
/// ``AppSettings/promptHistory``). Selecting a row hands the prompt back via
/// `onSelect` and dismisses. Pinned entries sort first and survive the cap.
struct PromptHistoryPickerView: View {
    let onSelect: (String) -> Void
    /// The main window's: this view shows in a popover, whose own undo manager
    /// goes away when it closes.
    let undoManager: UndoManager?

    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    @State private var searchText: String = ""
    /// The tallest the list has been. The list asks for it as its height, so the
    /// popover grows back after a Clear is undone instead of keeping the empty
    /// state's height, and doesn't shrink as a search narrows the list.
    @State private var listHeight: CGFloat = 0

    private var displayedEntries: [PromptHistoryEntry] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        let entries = query.isEmpty
            ? settings.promptHistory
            : settings.promptHistory.filter { $0.prompt.localizedCaseInsensitiveContains(query) }
        return entries.sorted {
            if $0.pinned != $1.pinned {
                return $0.pinned
            }
            return $0.lastUsedAt > $1.lastUsedAt
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            pickerHeader
            Divider()
            if settings.promptHistory.isEmpty {
                emptyState
            } else {
                entryList
            }
            Divider()
            pickerFooter
        }
        .frame(width: 360)
        .onExitCommand { dismiss() }
        .undoShortcuts(undoManager)
    }

    // MARK: - Header

    private var pickerHeader: some View {
        VStack(spacing: 8) {
            HStack {
                Text("Prompt History")
                    .font(.headline)
                Spacer()
                if settings.promptHistory.contains(where: { !$0.pinned }) {
                    Button("Clear") {
                        removeEntries(named: String(localized: "Clear History", comment: "Undo action name: prompt history")) {
                            !$0.pinned
                        }
                    }
                    .font(.caption2)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Remove all unpinned prompts")
                }
            }
            if !settings.promptHistory.isEmpty {
                TextField("Search prompts…", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    // MARK: - Footer

    private var pickerFooter: some View {
        HStack {
            Text("Prompts are saved when a job is queued")
                .font(.caption2)
                .foregroundStyle(.tertiary)
            Spacer()
            Button("Done") { dismiss() }
                .keyboardShortcut(.return, modifiers: [])
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    // MARK: - List

    private var emptyState: some View {
        Text("No prompts yet — generate an image and its prompt will appear here.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 24)
            .padding(.vertical, 32)
    }

    private var entryList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(displayedEntries) { entry in
                    entryRow(entry)
                }
                if displayedEntries.isEmpty {
                    Text("No prompts match “\(searchText)”")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(12)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, 4)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = max(listHeight, $0) }
        }
        .frame(minHeight: min(listHeight, 420), maxHeight: 420)
    }

    private func entryRow(_ entry: PromptHistoryEntry) -> some View {
        // The prompt is a button, so the keyboard reaches it and VoiceOver can press
        // it; pin and remove sit beside it as controls of their own.
        HStack(alignment: .top, spacing: 8) {
            Button {
                onSelect(entry.prompt)
                dismiss()
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.prompt)
                        .font(.callout)
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                    HStack(spacing: 6) {
                        Text(entry.lastUsedAt, format: .relative(presentation: .named))
                        if entry.useCount > 1 {
                            Text("· used \(entry.useCount)×")
                        }
                    }
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 12)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            rowActions(entry)
                .padding(.top, 8)
        }
        .padding(.trailing, 12)
        // A click anywhere else in the row picks it too, as before; pin and remove
        // take their own clicks.
        .contentShape(Rectangle())
        .onTapGesture {
            onSelect(entry.prompt)
            dismiss()
        }
    }

    private func rowActions(_ entry: PromptHistoryEntry) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Button {
                togglePin(entry)
            } label: {
                Image(systemName: entry.pinned ? "pin.fill" : "pin")
                    .font(.caption)
            }
            .buttonStyle(.iconButtonCompact)
            .foregroundStyle(entry.pinned ? Color.accentColor : .secondary)
            .iconLabel("Pin", help: entry.pinned ? "Unpin" : "Pin — pinned prompts are never evicted")
            .accessibilitySelected(entry.pinned)

            Button {
                removeEntries(named: String(localized: "Remove from History", comment: "Undo action name: one prompt")) {
                    $0.id == entry.id
                }
            } label: {
                Image(systemName: "trash")
                    .font(.caption)
            }
            .buttonStyle(.iconButtonCompact)
            .foregroundStyle(.red.opacity(0.7))
            .iconLabel("Remove from History")
        }
    }

    /// Removes the entries `matches` picks; Edit ▸ Undo puts them back in place.
    private func removeEntries(named name: String, where matches: @escaping (PromptHistoryEntry) -> Bool) {
        let settings = settings
        let first = ListUndo.removed(from: settings.promptHistory, where: matches)
        guard !first.isEmpty else { return }
        let ids = Set(first.map(\.element.id))
        let taken = ListUndo.Taken<PromptHistoryEntry>()
        // Records what it removes each time, so Undo after a Redo puts back the
        // entries as they were then (a pin, a newer use).
        let remove = {
            taken.entries = ListUndo.removed(from: settings.promptHistory) { ids.contains($0.id) }
            settings.promptHistory.removeAll { ids.contains($0.id) }
        }
        remove()
        UndoRegistration.register(
            undoManager, name: name,
            undo: { settings.promptHistory = PromptHistoryEntry.restoring(taken.entries, into: settings.promptHistory) },
            redo: remove
        )
    }

    private func togglePin(_ entry: PromptHistoryEntry) {
        guard let idx = settings.promptHistory.firstIndex(where: { $0.id == entry.id }) else { return }
        settings.promptHistory[idx].pinned.toggle()
    }
}

/// The small clock affordance that opens the history popover; lives in the
/// Prompt section header (Flux and Krea 2 panels).
struct PromptHistoryButton: View {
    let onSelect: (String) -> Void

    @Environment(\.undoManager) private var undoManager
    @State private var showingHistory: Bool = false

    var body: some View {
        Button { showingHistory = true } label: {
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 10))
        }
        // Compact: sits inline in the Prompt section header beside .caption2 labels.
        .buttonStyle(.iconButtonCompact)
        .foregroundStyle(.secondary)
        .iconLabel("Prompt History")
        .popover(isPresented: $showingHistory) {
            PromptHistoryPickerView(onSelect: onSelect, undoManager: undoManager)
        }
        // Generate ▸ Prompt History… (HIG-W2-05).
        .focusedSceneValue(\.promptHistory, MenuBarAction { showingHistory = true })
    }
}
