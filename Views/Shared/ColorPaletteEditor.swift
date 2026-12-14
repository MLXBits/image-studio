import AppKit
import SwiftUI

// MARK: - Color palette editor

/// Inline hex-color palette editor: each entry is a color well (click to open the
/// system color panel) with an editable hex field alongside. "Add color" appends a
/// grey entry.
struct ColorPaletteEditor: View {
    @Binding var colors: [String]

    /// One stable id per entry of `colors`, kept in step by every local add and
    /// remove. Keyed by offset instead, removing a color would hand the next row's
    /// hex-field edit state and the open color panel to the wrong entry.
    @State private var rowIDs: [UUID] = []

    /// Wide enough for swatch + editable 6-char hex + remove button without the
    /// capsule contents overflowing into the next grid column.
    private let columns = [GridItem(.adaptive(minimum: 116), spacing: 6, alignment: .leading)]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !colors.isEmpty {
                LazyVGrid(columns: columns, alignment: .leading, spacing: 6) {
                    let ids = PaletteRowIDs.reconciled(rowIDs, count: colors.count)
                    ForEach(Array(zip(ids, colors).enumerated()), id: \.element.0) { offset, pair in
                        chip(number: offset + 1, id: pair.0, hex: pair.1)
                    }
                }
            }
            Button {
                rowIDs = PaletteRowIDs.reconciled(rowIDs, count: colors.count) + [UUID()]
                colors.append("#808080")
            } label: {
                Label("Add color", systemImage: "plus.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(minHeight: IconButtonMetrics.compact)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Add a color")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Replacing the whole palette (a template, an undo) changes the count with no
        // local add or remove; keep one id per entry.
        .onAppear { rowIDs = PaletteRowIDs.reconciled(rowIDs, count: colors.count) }
        .onChange(of: colors.count) { _, count in rowIDs = PaletteRowIDs.reconciled(rowIDs, count: count) }
    }

    private func chip(number: Int, id: UUID, hex: String) -> some View {
        HStack(spacing: 4) {
            ColorPicker("Color \(number)", selection: wellBinding(id: id), supportsOpacity: false)
                .labelsHidden()
                .accessibilityValue(hex.uppercased())
            HexInputField(hex: hex) { newHex in
                guard let idx = index(of: id) else { return }
                colors[idx] = newHex
            }
            Button {
                guard let idx = index(of: id) else { return }
                rowIDs.remove(at: idx)
                colors.remove(at: idx)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.iconButtonCompact)
            .iconLabel("Remove Color")
            .accessibilityValue(hex.uppercased())
        }
        .padding(.leading, 4)
        .padding(.trailing, 2)
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity)
        .background(Color.primary.opacity(0.06))
        .clipShape(Capsule())
        .help(hex.uppercased())
    }

    /// The current position of row `id`, if it is still in the palette.
    private func index(of id: UUID) -> Int? {
        guard let idx = rowIDs.firstIndex(of: id), colors.indices.contains(idx) else { return nil }
        return idx
    }

    /// The well's colour for row `id`, wherever it now sits. Each panel change writes
    /// the row's hex, which the hex field follows while it isn't being edited. Nothing
    /// is written once the row is removed.
    private func wellBinding(id: UUID) -> Binding<Color> {
        Binding {
            index(of: id).flatMap { Color(hexString: colors[$0]) } ?? .black
        } set: { picked in
            if let idx = index(of: id) {
                colors[idx] = picked.hexString
            }
        }
    }
}

/// Keeps a palette's row ids one-for-one with its entries.
nonisolated enum PaletteRowIDs {
    /// `ids` cut or padded with fresh ids to `count`. Existing ids keep their place.
    static func reconciled(_ ids: [UUID], count: Int) -> [UUID] {
        if ids.count >= count {
            return Array(ids.prefix(count))
        }
        return ids + (ids.count ..< count).map { _ in UUID() }
    }
}

// MARK: - Hex input field

/// Editable `#RRGGBB` field shown beside each swatch. Lets the user type or
/// paste an exact hex so the same color can be reused across elements without
/// eyeballing the color wheel. Commits on Return or focus loss; reverts to the
/// bound value when the input doesn't parse as a 6-digit hex.
private struct HexInputField: View {
    let hex: String
    let onCommit: (String) -> Void

    @State private var text: String = ""
    @State private var rejected = false
    @FocusState private var focused: Bool

    var body: some View {
        // The setter commits a complete hex at once: a string field writes per keystroke,
        // so Generate sees the colour even if the field never loses focus first.
        TextField("RRGGBB", text: Binding(
            get: { text },
            set: { typed in
                text = typed
                if let normalized = HexColor.normalized(typed), normalized != hex {
                    onCommit(normalized)
                }
            }
        ))
        .textFieldStyle(.plain)
        .font(.system(.caption2, design: .monospaced))
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay {
            if rejected {
                RoundedRectangle(cornerRadius: 3).stroke(Color.red, lineWidth: 1).padding(-2)
            }
        }
        .commitsOnFocusLoss(focus: $focused, commit)
        .onChange(of: text) {
            if text != display(hex) {
                rejected = false
            }
        }
        .onChange(of: hex) { _, newValue in
            if !focused {
                rejected = false
                text = display(newValue)
            }
        }
        .onAppear { text = display(hex) }
        .help(rejected
            ? "Not a hex color: type six digits, 0–9 and A–F"
            : "Type or paste a hex color (e.g. 1A2B3C)")
    }

    /// Hex without the leading `#`, uppercased, for compact display.
    private func display(_ value: String) -> String {
        value.uppercased().replacingOccurrences(of: "#", with: "")
    }

    /// Parses the typed value; on success normalizes and commits, otherwise reverts.
    private func commit() {
        if let normalized = HexColor.normalized(text) {
            text = display(normalized)
            if normalized != hex {
                onCommit(normalized)
            }
        } else {
            NSSound.beep()
            text = display(hex)
            rejected = true
        }
    }
}

// MARK: - Hex <-> Color

extension Color {
    /// Renders as `#RRGGBB` in sRGB.
    var hexString: String {
        let ns = NSColor(self).usingColorSpace(.sRGB) ?? NSColor(self)
        let r = Int((ns.redComponent * 255).rounded())
        let g = Int((ns.greenComponent * 255).rounded())
        let b = Int((ns.blueComponent * 255).rounded())
        return String(format: "#%02X%02X%02X", r, g, b)
    }

    /// Parses `#RRGGBB` (with or without the leading `#`). Returns nil on bad input.
    init?(hexString: String) {
        guard let normalized = HexColor.normalized(hexString),
              let v = UInt32(normalized.dropFirst(), radix: 16) else { return nil }
        self = Color(
            .sRGB,
            red: Double((v >> 16) & 0xFF) / 255,
            green: Double((v >> 8) & 0xFF) / 255,
            blue: Double(v & 0xFF) / 255
        )
    }
}

/// Strict `#RRGGBB` parsing, shared by the palette's hex field and `Color(hexString:)`.
nonisolated enum HexColor {
    /// Trims spaces, takes an optional leading `#` and exactly six hex digits in any
    /// case, and returns `#RRGGBB` uppercased. Anything else is nil.
    static func normalized(_ text: String) -> String? {
        var s = text.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") {
            s.removeFirst()
        }
        guard s.count == 6, s.allSatisfy({ $0.isHexDigit && $0.isASCII }) else { return nil }
        return "#" + s.uppercased()
    }
}
