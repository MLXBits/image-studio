import SwiftUI

/// One model in the Models window's sidebar: fit dot, name, cached-quant chips.
struct ModelManagerListRow: View {
    let row: ModelRow
    let isDownloading: Bool
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor

    private var fitQuant: QuantStatus? {
        row.quants.first { $0.quantize == 8 }
    }

    var body: some View {
        // Name on top, chips below: the sidebar never has to fit a long name and three chips on one line.
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                if let fitQuant {
                    fitMark(fitQuant.fit)
                        .frame(width: 10, height: 10)
                        .help(fitQuant.fit.tooltip)
                        .accessibilityHidden(true)
                }
                Text(row.model.displayName)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if isDownloading {
                    ProgressView().controlSize(.small)
                }
            }
            ModelManagerRowDetail(
                chips: row.quants.filter(\.cached).map(\.label),
                note: row.toolMissing ? "Not in this mflux install" : nil
            )
            .padding(.leading, fitQuant == nil ? 0 : 16)
        }
        // One element: the name, then how it fits, then its chips.
        .accessibilityElement(children: .combine)
        .accessibilityValue(fitQuant?.fit.tooltip ?? "")
    }
}

extension ModelManagerListRow {
    /// A dot in the fit's colour, or its symbol when colour can't carry it.
    @ViewBuilder
    private func fitMark(_ fit: RAMFit) -> some View {
        if differentiateWithoutColor {
            Image(systemName: fit.systemImage)
                .font(.caption2)
                .foregroundStyle(fit.color)
        } else {
            Circle().fill(fit.color).frame(width: 8, height: 8)
        }
    }
}

/// A sidebar row's second line: its cached chips, or a note. Nothing when it has neither.
struct ModelManagerRowDetail: View {
    let chips: [String]
    var note: String?

    var body: some View {
        if !chips.isEmpty || note != nil {
            HStack(spacing: 4) {
                ForEach(chips, id: \.self) { chip in
                    CachedChip(label: chip)
                }
                if let note {
                    Text(note).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
    }
}

/// The neutral capsule that marks a cached quant or tool in the sidebar: a Ready
/// check before the label, the label itself `.secondary` (HIG-W8-05).
struct CachedChip: View {
    let label: String

    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: "checkmark").foregroundStyle(StatusRole.ready.color)
            Text(verbatim: label).foregroundStyle(.secondary)
        }
        .font(.caption2)
        .padding(.horizontal, 6).padding(.vertical, 1)
        .background(.fill.tertiary, in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) cached")
    }
}
