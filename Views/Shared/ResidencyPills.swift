import SwiftUI

// What each *external* inference host holds in memory: two toolbar items. ComfyUI and
// LM Studio are the hosts this app can reach; each pill is hidden until its server is
// configured and reachable, so an unconfigured box costs nothing visually. The local
// mflux driver's warm model is the model button's warm icon and eject button instead. Both
// pills share one shape: an icon, a label (model name / size), and — only when
// something is resident — an eject button. The toolbar's glass draws their capsule.

// MARK: - Pills

/// ComfyUI residency: "Resident · ~X GB" when VRAM is meaningfully below the idle
/// baseline, or just "ComfyUI" (no size) while the server is reachable but the
/// baseline hasn't locked yet. Eject fires `POST /free` — ComfyUI's only eject is
/// a global unload of everything resident. Shown only while the selected model
/// runs on ComfyUI (``AppSettings/runsOnComfy(_:)``), so a local model's pill has
/// the toolbar to itself; the check also hides a reachable report from a poll that
/// was in flight when routing changed.
struct ComfyResidencyPill: View {
    @Environment(BackendModelStore.self) private var backendModels

    let runsOnComfy: Bool
    /// Icon and eject only, the text in the tooltip: the window is too narrow for it.
    let compact: Bool

    /// "19.0 GB resident", "Freeing…", or nil while the baseline hasn't locked.
    private var detail: String? {
        if let gb = backendModels.comfyResidentGB {
            return String(localized: "\(gb, format: .number.precision(.fractionLength(1))) GB resident")
        }
        return backendModels.isComfyEjecting
            ? String(localized: "Freeing…", comment: "A residency pill while its server unloads")
            : nil
    }

    private var help: Text {
        let status = detail ?? String(localized: "connected", comment: "ComfyUI pill's tooltip: reachable, nothing measured yet")
        guard backendModels.canEjectComfy else { return Text("ComfyUI: \(status)") }
        return backendModels.localRunInFlight
            ? Text("ComfyUI: \(status). It can't unload during a local run.")
            : Text("ComfyUI: \(status). Eject unloads all of it.")
    }

    var body: some View {
        if Self.isShowing(runsOnComfy: runsOnComfy, backendModels: backendModels) {
            ResidencyPill(systemImage: "server.rack", help: help, compact: compact) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("ComfyUI")
                        .font(.caption2)
                        .fontWeight(.medium)
                    if let detail {
                        PillDetail(detail)
                    }
                }
            } accessory: {
                // Eject only when we actually know something is resident — not mid-warmup, not offline.
                if backendModels.canEjectComfy {
                    PillEjectButton { backendModels.ejectComfy() }
                        // Don't let a user free ComfyUI's VRAM while our own local run is holding the GPU —
                        // the delta would be misattributed, and freeing mid-run could OOM the active job.
                        .disabled(backendModels.localRunInFlight)
                        .iconLabel(
                            "Unload ComfyUI Models",
                            help: backendModels.localRunInFlight ? "Local run in progress" : "Unload all ComfyUI models"
                        )
                }
            }
        }
    }
}

/// LM Studio residency: each loaded model's short name and (first instance's)
/// context length. Eject unloads every resident instance (native
/// `/api/v1/models/unload` on LM Studio; `/models/unload` on llama.cpp). Hidden
/// when no remote LLM backend is configured, or when the server is reachable but
/// speaks no session API at all.
struct LMStudioResidencyPill: View {
    @Environment(AppSettings.self) private var settings
    @Environment(BackendModelStore.self) private var backendModels

    /// Icon and eject only, the text in the tooltip: the window is too narrow for it.
    let compact: Bool

    var body: some View {
        if Self.isShowing(settings: settings, backendModels: backendModels) {
            let entries = backendModels.lmLoadedEntries
            if let first = entries.first {
                // One line, so the pill fits the toolbar's height: the first model, then a
                // count of the rest. The tooltip names them all.
                ResidencyPill(
                    systemImage: "brain.profile",
                    help: Text("Loaded in LM Studio: \(Self.tooltipList(entries)). Eject unloads them."),
                    compact: compact
                ) {
                    HStack(spacing: 3) {
                        Text(first.model.shortKey)
                            .font(.caption2)
                            .fontWeight(.medium)
                        if let ctx = first.firstContextLength {
                            PillDetail("\(ctx / 1000)k")
                        }
                        if entries.count > 1 {
                            PillDetail("+\(entries.count - 1)")
                        }
                    }
                } accessory: {
                    PillEjectButton { backendModels.ejectAllLM() }
                        .iconLabel("Unload LLM Models", help: "Unload all models")
                }
            } else {
                // Models are mid-unload: a "Freeing…" placeholder rather than the pill vanishing for one poll.
                ResidencyPill(systemImage: "brain.profile", help: Text("LM Studio is unloading its models."), compact: compact) {
                    PillDetail(String(localized: "Freeing…", comment: "A residency pill while its server unloads"))
                } accessory: {
                    EmptyView()
                }
            }
        }
    }
}

extension ComfyResidencyPill {
    /// The toolbar adds the pill's item only while it shows, so it leaves no empty capsule.
    static func isShowing(runsOnComfy: Bool, backendModels: BackendModelStore) -> Bool {
        runsOnComfy && backendModels.comfy.reachable
    }
}

extension LMStudioResidencyPill {
    /// Every loaded model with its context, "qwen3 (32k), gemma (8k)": the tooltip is
    /// the whole label once the pill is compact.
    private static func tooltipList(_ entries: [LMSessionStatus.Entry]) -> String {
        entries.map { entry in
            entry.firstContextLength.map { "\(entry.model.shortKey) (\($0 / 1000)k)" } ?? entry.model.shortKey
        }
        .joined(separator: ", ")
    }

    /// The toolbar adds the pill's item only while it shows, so it leaves no empty capsule.
    static func isShowing(settings: AppSettings, backendModels: BackendModelStore) -> Bool {
        settings.llmBackend == .remote && backendModels.lm.reachable
            && (!backendModels.lmLoadedEntries.isEmpty || backendModels.isEjectingAll)
    }
}

// MARK: - Pill pieces

/// A pill's chrome: the accent icon, then its content. The toolbar item's glass is its capsule.
private struct ResidencyPill<Label: View, Accessory: View>: View {
    let systemImage: String
    /// The pill's tooltip. A toolbar item shows one, the first `.help` in it, so the
    /// pill sets it rather than its eject button. Compact, it carries the label too.
    let help: Text
    /// The label is dropped, leaving the icon and the accessory: the toolbar can't
    /// shrink an item, only move it into its overflow, where a custom view can't go.
    let compact: Bool
    @ViewBuilder let label: Label
    @ViewBuilder let accessory: Accessory

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.caption)
                .foregroundStyle(Color.accentColor)
                // Compact, the icon stands for the label, so VoiceOver reads the tooltip's text.
                .accessibilityLabel(help)
                .accessibilityHidden(!compact)
            if !compact {
                label
            }
            accessory
        }
        .padding(.horizontal, 6)
        .help(help)
    }
}

/// A pill's secondary line: a size, a context length, or "Freeing…".
private struct PillDetail: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.caption2)
            .foregroundStyle(.secondary)
    }

    init(_ text: String) {
        self.text = text
    }
}

/// A pill's eject button, here and on the model pill. Compact, so the target stays
/// inside the pill. Its caller names it: "eject" alone doesn't say what it unloads.
struct PillEjectButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "eject.fill")
                .font(.caption2)
        }
        .buttonStyle(.iconButtonCompact)
        .foregroundStyle(.secondary)
    }
}
