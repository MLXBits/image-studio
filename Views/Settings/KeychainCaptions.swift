import SwiftUI

/// The caption line under a Keychain-backed field when its last save failed. It
/// takes the place of "Stored in the system Keychain.", with an icon so the
/// warning doesn't rest on colour alone.
struct KeychainSaveWarning: View {
    let problem: KeychainSaveProblem

    var body: some View {
        Label {
            Text(problem.message)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill")
        }
        .font(.caption)
        .foregroundStyle(.orange)
        .fixedSize(horizontal: false, vertical: true)
        // The warning appears after focus has moved on (a pause in typing, or
        // leaving the field), so VoiceOver would never reach it on its own.
        .task(id: problem) {
            AccessibilityNotification.Announcement(String(localized: problem.message)).post()
        }
    }
}

/// The caption under the HuggingFace token field (Settings ▸ Advanced).
struct HFTokenCaption: View {
    let problem: KeychainSaveProblem?

    var body: some View {
        if let problem {
            KeychainSaveWarning(problem: problem)
        }
        HStack(spacing: 3) {
            Group {
                if problem == nil {
                    Text("Required for gated and private models (e.g. Flux.1 Pro). Stored in the system Keychain. Create one at")
                } else {
                    Text("Required for gated and private models (e.g. Flux.1 Pro). Create one at")
                }
            }
            .font(.caption).foregroundStyle(.secondary)
            if let tokenURL = URL(string: "https://huggingface.co/settings/tokens") {
                Link("huggingface.co/settings/tokens", destination: tokenURL)
                    .font(.caption)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// The caption under the prompt LLM's API key field.
struct APIKeyCaption: View {
    let problem: KeychainSaveProblem?

    var body: some View {
        if let problem {
            KeychainSaveWarning(problem: problem)
            Text("Leave blank for LM Studio.")
                .font(.caption).foregroundStyle(.secondary)
        } else {
            Text("Leave blank for LM Studio. Stored in the system Keychain.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
