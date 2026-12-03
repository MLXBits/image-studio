import AppKit
import SwiftUI

/// A failed run: what went wrong in plain sentences when the cause is a known
/// one, with the raw error line under it (HIG-W5-09); Retry / Apply Settings /
/// Copy Log; then the full log (or the error, when there is no log) scrolled to
/// the end. A gated-repo failure also offers the model page, where the user
/// accepts its terms, and the token field in Settings, for every family (HIG-W5-10).
struct FailedJobView: View {
    var title: LocalizedStringKey = "Generation failed"
    let message: String
    let log: String
    /// The model page to fall back on when the log names no repo.
    var repoURL: URL?
    var onRetry: (() -> Void)?
    var onApplySettings: (() -> Void)?

    @Environment(\.openSettings) private var openSettings
    @State private var logCopied = false

    private var logText: String {
        log.isEmpty ? message : log
    }

    private var rawLine: String {
        FailureSummary.line(message: message, log: log)
    }

    private var explanation: String? {
        cause.map(FailureSummary.explanation)
    }

    private var cause: FailureSummary.Cause? {
        FailureSummary.cause(message: message, log: log)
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
                }
                Text(explanation ?? rawLine)
                    .font(.callout)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                if explanation != nil, rawLine != explanation {
                    Text(rawLine)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .textSelection(.enabled)
                        .help(rawLine)
                }
                if cause == .gatedRepo || cause == .repoNotFound {
                    accessButtons
                }
                actionButtons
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

    /// The steps a gated repo needs, its terms and a token; a private one needs
    /// only the token, and one that doesn't exist has no page to open.
    private var accessButtons: some View {
        HStack(spacing: 8) {
            if cause == .gatedRepo, let page = FailureSummary.repoPageURL(message: message, log: log) ?? repoURL {
                Link(destination: page) {
                    Label("Accept Terms on Hugging Face", systemImage: "arrow.up.right.square")
                }
                .buttonStyle(.borderedProminent)
            }
            Button("Add Token in Settings…", systemImage: "key") {
                openSettings()
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: .openSettingsAdvancedTab, object: nil)
                }
            }
            .buttonStyle(.bordered)
        }
        .controlSize(.small)
    }

    private var actionButtons: some View {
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
}
