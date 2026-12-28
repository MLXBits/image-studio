import SwiftUI

/// Settings ▸ Downloads: where models come from and go — the Hugging Face token,
/// the two storage folders, offline mode, and the DMG's update check (HIG-W9-03).
struct DownloadsSettingsTab: View {
    @Environment(AppSettings.self) private var settings
    @State private var hfTokenDraft: String = ""
    @FocusState private var hfTokenFocused: Bool
    @AppStorage(UpdateChecker.autoCheckKey) private var autoCheckForUpdates = true

    var body: some View {
        @Bindable var s = settings
        return Form {
            Section(Terms.huggingFace) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        // Saved on Return, focus loss, a pause in typing or closing, not
                        // per keystroke (each save is a Keychain write). An empty field deletes the token,
                        // as Clear does (HIG-W9-05).
                        SecureField("Paste token here…", text: $hfTokenDraft)
                            .textFieldStyle(.roundedBorder)
                            .focused($hfTokenFocused)
                            .onSubmit(commitHFToken)
                            .onChange(of: hfTokenFocused) { _, focused in
                                if !focused {
                                    commitHFToken()
                                }
                            }
                            // Focus is per window: clicking into the main window leaves
                            // this field focused, so a pause in typing saves too.
                            .task(id: hfTokenDraft) {
                                do {
                                    try await Task.sleep(for: .milliseconds(600))
                                } catch {
                                    return // typed again, or the window closed
                                }
                                commitHFToken()
                            }
                        if !settings.hfToken.isEmpty || !hfTokenDraft.isEmpty {
                            Button("Clear") {
                                hfTokenDraft = ""
                                settings.hfToken = ""
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.secondary)
                        }
                    }
                    HFTokenCaption(problem: settings.hfTokenSaveProblem)
                }
                .padding(.vertical, 2)
                .onAppear { hfTokenDraft = settings.hfToken }
                .onDisappear(perform: commitHFToken)

                StorageSettingsRows()

                // The environment variable lives in the tooltip, not the label (HIG-W8-15).
                Toggle(isOn: $s.hfOffline) {
                    Text("Offline mode")
                    Text("Use only models already downloaded. Nothing is fetched from Hugging Face.")
                }
                .help("Sets HF_HUB_OFFLINE=1 for every model run")
            }

            // The App Store build updates through the store and never checks GitHub.
            if !BuildFlavor.isAppStore {
                Section {
                    Toggle("Check for updates when the app opens", isOn: $autoCheckForUpdates)
                } header: {
                    Text("Updates")
                } footer: {
                    Text("Asks GitHub whether a newer release exists. The request carries no personal data.")
                }
            }
        }
        .formStyle(.grouped)
    }

    private func commitHFToken() {
        guard KeychainSaveProblem.needsSave(
            draft: hfTokenDraft, stored: settings.hfToken, lastProblem: settings.hfTokenSaveProblem
        ) else { return }
        settings.hfToken = hfTokenDraft
    }
}
