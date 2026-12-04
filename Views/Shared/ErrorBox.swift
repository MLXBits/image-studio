import SwiftUI

/// An inline failure: the plain sentence in red, and the raw output (a
/// traceback, a model's reply) behind a Details disclosure, or a Show Details
/// sheet when it is long (HIG-W8-15).
struct ErrorBox: View {
    /// Details longer than this open in a sheet rather than inline.
    private static let inlineDetailLines = 12
    private static let inlineDetailCharacters = 1200

    let report: ErrorReport
    @State private var showingDetails = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(report.message)
                .font(.caption)
                .foregroundStyle(.red)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            // No scroll view inside the panel's own: short details grow in place,
            // and a long trace opens in a sheet (HIG-W4-24).
            if let detail = report.detail, !detail.isEmpty {
                if detail.count <= Self.inlineDetailCharacters,
                   detail.split(separator: "\n", omittingEmptySubsequences: false).count <= Self.inlineDetailLines {
                    DisclosureGroup("Details") {
                        Text(detail)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(.caption)
                } else {
                    Button("Show Details…") { showingDetails = true }
                        .font(.caption)
                        .sheet(isPresented: $showingDetails) { LogSheet(title: "Error Details", text: detail) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(6)
        .background(Color.red.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}
