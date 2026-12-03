import SwiftUI

/// An inline failure: the plain sentence in red, and the raw output (a
/// traceback, a model's reply) behind a Details disclosure (HIG-W8-15).
struct ErrorBox: View {
    let report: ErrorReport
    var maxHeight: CGFloat = 120

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(report.message)
                .font(.caption)
                .foregroundStyle(.red)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if let detail = report.detail, !detail.isEmpty {
                DisclosureGroup("Details") {
                    ScrollView {
                        Text(detail)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: maxHeight)
                }
                .font(.caption)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(6)
        .background(Color.red.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}
