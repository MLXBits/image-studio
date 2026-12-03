import Foundation

// MARK: - ComfyUI value types

enum ComfyUIError: LocalizedError, Equatable {
    case invalidURL(String)
    case unreachable(String)
    case httpStatus(Int, String)
    case graphRejected(String)
    case noImageOutput
    /// Execution finished with an error (node exception, CUDA OOM, …) — the failure diagnostic from status.messages.
    case executionFailed(String)
    case decodeFailed(String)
    /// The server holds no trace of the prompt: not queued, not running, no history. It restarted, or its history was cleared.
    case promptLost

    var errorDescription: String? {
        switch self {
        case let .invalidURL(base):
            return "Invalid ComfyUI endpoint URL: \(base). Expected something like http://192.168.x.x:8188"
        case let .unreachable(detail):
            return String(
                localized: "Couldn't reach the ComfyUI server (\(detail)). Is it running?",
                comment: "ComfyUI failure. The argument is the system's reason, such as a timeout."
            )
        case let .httpStatus(code, body):
            var msg = "ComfyUI returned status \(code):\n…\(body.suffix(600))"
            if code >= 500 && !body.contains("\"error\"") && !body.hasPrefix("{") {
                msg += "\n\n" + String(
                    localized: "The server hit an internal error. Its console, where ComfyUI is running, shows which node or field failed.",
                    comment: "ComfyUI failure: where to look"
                )
            }
            return msg
        case let .graphRejected(msg):
            return "The workflow was rejected by the server:\n…\(msg.suffix(500))"
        case .noImageOutput:
            return "The prompt finished but produced no output image."
        case let .executionFailed(detail):
            return "ComfyUI execution failed:\n\(detail)"
        case let .decodeFailed(detail):
            return "Could not parse the ComfyUI response: \(detail)"
        case .promptLost:
            return "The ComfyUI server no longer has this prompt: it isn't queued, running or in its history. "
                + "The server may have restarted, or its history was cleared. Generate again to resubmit it."
        }
    }
}

extension ComfyUIClient {
    /// One prompt's `/history` answer, as the poll reads it.
    struct HistoryRecord {
        /// Whether the server has a history record for the prompt. It writes one only once the prompt ends.
        var found = false
        var statusMessage: String? // raw `status_str` label — reads "success" on completion, so not an error indicator by itself.
        /// Best available diagnostic from `status.messages` (the entry whose kind contains "error"/"exception"), else nil.
        var errorMessage: String?
        /// From record["status"]["completed"]. Nil = still running or not present yet; a fork's
        /// status-only record ("success" or "error") still ends the run, see ``ComfyPollPolicy``.
        var completed: Bool?
        var outputs: [ComfyOutputFile] = []
    }
}

extension ComfyUIClient.HistoryRecord {
    /// Reads `promptID`'s record from a `/history` answer. An answer without it means
    /// no record yet: queued, running, or unknown to the server.
    init(_ history: [String: Any], promptID: String) {
        guard let record = history[promptID] as? [String: Any] else { return } // queued, running or unknown → empty object
        found = true
        // Upstream writes a status object; some ComfyUI-compatible servers write a bare
        // string instead: {"status": "error"}.
        if let status = record["status"] as? String {
            statusMessage = status
        }
        if let statusObj = record["status"] as? [String: Any] {
            completed = statusObj["completed"] as? Bool
            statusMessage = statusObj["status_str"] as? String

            // Real failure diagnostics live in `messages`: entries `[kind, payload]` where kind mentions error. The OOM shape is an
            // "execution_error" whose payload is a dict (exception_type / node_id / exception_message / traceback). Do NOT JSON-serialize
            // the whole payload: it embeds every live input tensor of the failing node (~5 MB for one 1920×1088 latent) and would bloat
            // job.log. Keep only selected fields; unrecognized payloads fall back to a bounded raw slice.
            if let messages = statusObj["messages"] as? [[Any]] {
                for entry in messages {
                    guard entry.count >= 2,
                          let kind = entry[0] as? String,
                          kind.lowercased().contains("error") || kind.lowercased().contains("exception") else { continue }
                    errorMessage = ComfyUIClient.formatErrorMessage(kind: kind, payload: entry[1])
                    break
                }
            }
        }
        if let nodes = record["outputs"] as? [String: Any] {
            for (_, nodeOut) in nodes {
                guard let outDict = nodeOut as? [String: Any],
                      let images = outDict["images"] as? [[String: Any]] else { continue }
                for img in images {
                    if let fn = img["filename"] as? String, !fn.isEmpty {
                        outputs.append(ComfyOutputFile(
                            filename: fn,
                            subfolder: (img["subfolder"] as? String) ?? "",
                            type: (img["type"] as? String) ?? "output"
                        ))
                    }
                }
            }
        }
    }
}

/// A `/queue` answer: `{"queue_running":[[number, prompt_id, …]], "queue_pending":[…]}`.
struct ComfyQueue {
    let promptIDs: Set<String>

    /// Nil when `data` isn't a queue.
    init?(_ data: Data) {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let running = json["queue_running"] as? [[Any]],
              let pending = json["queue_pending"] as? [[Any]] else { return nil }
        promptIDs = Set((running + pending).compactMap { $0.count > 1 ? $0[1] as? String : nil })
    }

    /// Whether the server is running `promptID` or holds it to run.
    func holds(_ promptID: String) -> Bool {
        promptIDs.contains(promptID)
    }
}

/// A LoRA attachment for a remote workflow, keyed by the *server-side* filename in `models/loras`
/// (not a local macOS path) plus its strength. Decoupled from ``LoraEntry`` so it works without any
/// file on this machine.
struct ComfyLora: Equatable {
    var name: String
    var strength: Double
}

/// Resolves a LoRA's `path` to the exact value a ComfyUI `LoraLoader.lora_name` node accepts. Server-cataloged entries carry a
/// `/models/loras`-relative name (possibly with a subfolder prefix, e.g. `krea2/foo.safetensors`) that is submitted verbatim; only an
/// absolute local file path needs basename reduction (a fallback for any hand-entered entry that still resolves to a top-level server
/// file).
func resolverServerLoraName(_ path: String) -> String {
    path.hasPrefix("/") ? URL(fileURLWithPath: path).lastPathComponent : path
}

/// Available models/samplers reported by `/object_info`, used to populate the pickers.
struct ComfyModelInfo: Equatable {
    static let empty = Self()

    var unets: [String] = []
    var clips: [String] = []
    var vaes: [String] = []
    var loras: [String] = []
    var samplers: [String] = []
}

/// One server-side output file, as recorded under a node's `outputs` in the history record.
struct ComfyOutputFile: Equatable {
    var filename: String
    var subfolder: String
    var type: String // "output" | "temp" | "input"
}

/// Progress reported while a prompt runs, mapped onto the step/total shape the runner uses. The
/// PoC polls `/history` (no live step counts from that endpoint), so `isDenoising` flips on submit
/// and completes when outputs appear; `phaseLabel` carries coarse stage text for the status line.
struct ComfyUIProgress: Equatable {
    static let empty = Self()

    var currentStep: Int = 0
    var totalSteps: Int = 0
    var isDenoising: Bool = false
    var phaseLabel: String?
    /// Which node of the workflow is executing now (1-based), when known.
    var currentNode: Int = 0
    /// Total nodes in the submitted workflow, so "node X of N" can be shown.
    var totalNodes: Int = 0
}

// MARK: - History failure diagnostics

extension ComfyUIClient {
    /// Turns one `status.messages` `[kind, payload]` failure entry into the job-facing diagnostic. The OOM shape is an "execution_error"
    /// whose payload is a dict carrying exception_type / node_id / node_type / exception_message (plus traceback and — the trap — full
    /// input
    /// tensors). Keep exactly what lets the user fix it; cap at 1600 chars so a pathological message can't bloat job.log.
    static func formatErrorMessage(kind: String, payload: Any) -> String {
        if let s = payload as? String, !s.isEmpty {
            return String("\(kind): \(s)".prefix(1600))
        }
        guard let obj = payload as? [String: Any] else {
            if let data = try? JSONSerialization.data(withJSONObject: [payload], options: [.sortedKeys]),
               let text = String(data: data, encoding: .utf8) {
                return "\(kind): …\(text.suffix(1200))"
            }
            return kind
        }
        var parts: [String] = []
        if let t = obj["exception_type"] as? String, !t.isEmpty {
            parts.append(t)
        } else {
            parts.append(kind)
        }
        if let n = obj["node_id"] as? String, !n.isEmpty {
            let nodeType = obj["node_type"] as? String ?? ""
            let type = nodeType.isEmpty ? "" : " \(nodeType)"
            parts.append("[node \(n)\(type)]")
        }
        if let msg = obj["exception_message"] as? String, !msg.isEmpty {
            parts.append(msg)
        } else if let data = try? JSONSerialization.data(withJSONObject: [obj], options: [.sortedKeys]),
                  let text = String(data: data, encoding: .utf8) {
            // Unrecognized payload shape: show a bounded slice rather than the whole thing.
            parts.append("…\(text.suffix(1200))")
        }
        return String(parts.joined(separator: " ").prefix(1600))
    }
}
