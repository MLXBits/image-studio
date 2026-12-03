import AppKit
import SwiftUI

/// A failed run: a one-line summary of the cause, Retry / Apply Settings / Copy Log,
/// then the full log (or the error, when there is no log) scrolled to the end.
/// With `repoURL`, a gated-repo failure also links to the model page, where the
/// user accepts its license.
struct FailedJobView: View {
    var title = "Generation failed"
    let message: String
    let log: String
    var repoURL: URL?
    var onRetry: (() -> Void)?
    var onApplySettings: (() -> Void)?

    @State private var logCopied = false

    private var logText: String {
        log.isEmpty ? message : log
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .accessibilityHidden(true)
                    Text(title)
                        .font(.headline)
                    Spacer()
                    if let repoURL, FailureSummary.isGatedRepo(message: message, log: log) {
                        Link("Accept Terms on HuggingFace", destination: repoURL)
                            .font(.caption)
                    }
                }
                Text(FailureSummary.line(message: message, log: log))
                    .font(.callout)
                    .lineLimit(2)
                    .textSelection(.enabled)
                    .help(FailureSummary.line(message: message, log: log))
                HStack(spacing: 8) {
                    if let onRetry {
                        Button("Retry", systemImage: "arrow.clockwise", action: onRetry)
                    }
                    if let onApplySettings {
                        Button("Apply Settings", systemImage: "slider.horizontal.3", action: onApplySettings)
                            .help("Apply this job's settings to the form")
                    }
                    // A checkmark for a moment, as the other copy buttons do (HIG-W5-19).
                    Button(logCopied ? "Copied" : "Copy Log", systemImage: logCopied ? "checkmark" : "doc.on.doc") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(logText, forType: .string)
                        logCopied = true
                        AccessibilityNotification.Announcement(String(localized: "Log copied")).post()
                        Task {
                            try? await Task.sleep(for: .seconds(1.2))
                            logCopied = false
                        }
                    }
                }
                .controlSize(.small)
            }
            .padding()
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    Text(logText)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                    Color.clear.frame(height: 1).id("errEnd")
                }
                .onAppear { proxy.scrollTo("errEnd") }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
