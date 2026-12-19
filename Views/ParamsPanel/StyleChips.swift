import SwiftUI

/// The style row's chips: up to two active templates, then "+N", and a button that
/// opens the template picker (a "+" when none is active).
struct StyleChips: View {
    @Binding var showingPicker: Bool
    @Environment(AppSettings.self) private var settings

    var body: some View {
        let active = settings.activeTemplates
        if active.isEmpty {
            // Entire trailing area is the tap target; + is the visual affordance.
            Button { showingPicker = true } label: {
                HStack(spacing: 0) {
                    Spacer(minLength: 4)
                    Image(systemName: "plus")
                        .font(.system(size: 9))
                        .iconHitTarget(IconButtonMetrics.compact)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .iconLabel("Add Style Template")
        } else {
            HStack(spacing: 4) {
                Spacer(minLength: 4)
                // Show up to 2 chip names, then +N overflow
                let shown = Array(active.prefix(2))
                let overflow = active.count - shown.count
                ForEach(shown) { template in
                    styleChip(name: template.name, templateID: template.id)
                }
                if overflow > 0 {
                    styleChip(name: "+\(overflow)", templateID: nil)
                }
                Button { showingPicker = true } label: {
                    Image(systemName: "pencil")
                        .font(.system(size: 9))
                }
                .buttonStyle(.iconButtonCompact)
                .foregroundStyle(.secondary)
                .iconLabel("Edit Styles", help: "Edit style selection")
            }
        }
    }

    private func styleChip(name: String, templateID: UUID?) -> some View {
        HStack(spacing: 3) {
            Text(name)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            if let id = templateID {
                Button {
                    settings.activeTemplateIDs.removeAll { $0 == id }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .semibold))
                }
                // Compact so the target stays inside the chip instead of overflowing
                // into its neighbours.
                .buttonStyle(.iconButtonCompact)
                .foregroundStyle(.secondary)
                .iconLabel("Remove \(name)")
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        // The neutral chip's look (NeutralChip), with room for the remove button.
        .background(.fill.tertiary, in: Capsule())
    }
}
