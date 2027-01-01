import Foundation
import os

// MARK: - Live step progress (WebSocket)
//
// ComfyUI only delivers per-prompt websocket events to a socket whose `clientId` query param
// matches the `client_id` sent in the /prompt body — messages addressed to any other id are
// dropped server-side (`send_json`/`send_bytes` filter on `sid`). So this tracker connects with
// *our* clientID (the same one used at submit) and reports:
//   - "progress"  { value, max, node }     -> real denoise step N/M from the KSampler
//   - "executing" { node }                 -> which node is running now (phase label)
// It never decides completion/failure — `generate()` keeps polling /history for that. The WS
// stream merely paints live progress between polls, so a dead socket degrades to the old
// coarse "Generating…" behavior instead of breaking the run.

/// The live-progress websocket, as ``ComfyUIClient/ProgressTracker`` reads it. A
/// ``ComfyWebSocket`` in the app; a scripted socket in tests.
nonisolated protocol ComfyProgressSocket: Sendable {
    /// The next frame. Throws once the connection drops or the socket is closed.
    func receive() async throws -> URLSessionWebSocketTask.Message
    func close()
}

/// A websocket task, with the session that made it.
nonisolated struct ComfyWebSocket: ComfyProgressSocket {
    let session: URLSession
    let task: URLSessionWebSocketTask

    func receive() async throws -> URLSessionWebSocketTask.Message {
        try await task.receive()
    }

    func close() {
        task.cancel(with: .normalClosure, reason: nil)
    }
}

/// What ``ComfyUIClient/ProgressTracker/stop()`` ends: the open socket and its read loop.
nonisolated private struct ProgressTrackerState {
    /// Set by the first `start` or by `stop`: a tracker opens one socket in its life.
    var used = false
    /// Set by `stop`, so a socket that `start` was still opening is closed, not kept.
    var stopped = false
    var socket: (any ComfyProgressSocket)?
    var reader: Task<Void, Never>?
}

extension ComfyUIClient {
    nonisolated struct LiveProgress: Equatable {
        var step: Int = 0 // completed steps (from `progress.value`)
        var totalSteps: Int = 0 // denoise total (from `progress.max`)
        var nodeID: String? // currently-running node id (`executing.node` / `progress.node`)
        /// Ordered node ids seen via `executing` frames, so a consumer can derive "node X of N".
        var executedNodes: [String] = []
    }

    /// Opens a websocket bound to one submitter identity and streams live progress snapshots as the
    /// server reports them. Start it *before* submitting, then use its returned `clientID` in the
    /// /prompt body so the socket is addressed correctly. Safe to discard — no global state; a dead
    /// connection only loses live progress, never the result (polling still decides completion).
    nonisolated final class ProgressTracker: Sendable {
        /// The one session every progress socket opens on. A session lives until it is
        /// invalidated, so one per run would leak a session with each run. The handshake
        /// times out; the stream doesn't.
        static let socketSession: URLSession = {
            let cfg = URLSessionConfiguration.default
            cfg.timeoutIntervalForRequest = 60 // handshake only; the stream itself is unbounded
            cfg.timeoutIntervalForResource = .infinity
            return URLSession(configuration: cfg)
        }()

        /// Extracts the JSON payload as `Data` from a websocket frame. ComfyUI sends its frames as text (`.string`) — not binary — so
        /// handling
        /// only `.data` silently drops every `executing`/`progress` message and live progress never reaches the UI. Accept both shapes;
        /// return
        /// nil for anything that is neither.
        static func payloadData(from message: URLSessionWebSocketTask.Message) -> Data? {
            switch message {
            case let .data(data):
                data
            case let .string(text):
                text.data(using: .utf8)
            @unknown default:
                nil
            }
        }

        /// Maps one decoded JSON frame to a LiveProgress snapshot, or nil if the frame carries no progress-relevant data (status
        /// heartbeats,
        /// custom-node noise such as `crystools.monitor`, etc.). `executedNodes` accumulates distinct node ids in first-seen order so
        /// consumers
        /// can derive "node X of N".
        static func decode(
            _ data: Data?,
            lastNodeID: inout String?,
            executedNodes: inout [String]
        ) -> LiveProgress? {
            guard let data,
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let type = obj["type"] as? String,
                  let dataObj = obj["data"] as? [String: Any] else { return nil }

            switch type {
            case "executing":
                guard let n = dataObj["node"] as? String, !n.isEmpty && n.lowercased() != "null" else {
                    lastNodeID = nil // {"node":"null"} marks execution end -> stop labelling
                    return nil
                }
                if lastNodeID != n {
                    executedNodes.append(n)
                } // first-seen order; de-dupe repeats
                lastNodeID = n
                var snap = LiveProgress(nodeID: n)
                snap.executedNodes = executedNodes
                return snap

            case "progress":
                guard let node = dataObj["node"] as? String, !node.isEmpty else { return nil }
                if lastNodeID != node {
                    executedNodes.append(node)
                }
                lastNodeID = node
                var snap = LiveProgress(nodeID: node)
                snap.executedNodes = executedNodes
                snap.step = (dataObj["value"] as? Int) ?? 0
                snap.totalSteps = (dataObj["max"] as? Int) ?? 0
                return snap

            default:
                return nil // status, execution_*, assets.*, crystools.* — not step progress
            }
        }

        /// The socket URL for `baseURL`: `ws`, or `wss` over TLS, on the same path prefix
        /// as the HTTP calls, addressed to `clientId`. Nil unless `baseURL` is http(s).
        static func connectURL(baseURL: String, clientId: String) -> URL? {
            guard var comps = URLComponents(string: baseURL), comps.scheme?.hasPrefix("http") == true else { return nil }
            comps.scheme = (comps.scheme ?? "").lowercased() == "https" ? "wss" : "ws"
            // Append rather than replace, so a reverse-proxy prefix (`/comfy`) survives — the HTTP
            // calls append their endpoint paths to the same base.
            comps.path += "/ws"
            comps.queryItems = [URLQueryItem(name: "clientId", value: clientId)]
            return comps.url
        }

        /// Opens a websocket on ``socketSession``.
        static func openWebSocket(_ url: URL) -> any ComfyProgressSocket {
            let task = socketSession.webSocketTask(with: url)
            task.resume()
            return ComfyWebSocket(session: socketSession, task: task)
        }

        /// Drains `socket`, yielding a snapshot for each progress-relevant frame, and ends the
        /// stream when the socket drops or closes.
        private static func read(_ socket: any ComfyProgressSocket, into continuation: AsyncStream<LiveProgress>.Continuation) async {
            var lastNodeID: String?
            var executedNodes: [String] = []
            while !Task.isCancelled, let message = try? await socket.receive() {
                if let snap = decode(payloadData(from: message), lastNodeID: &lastNodeID, executedNodes: &executedNodes) {
                    continuation.yield(snap)
                }
            }
            continuation.finish()
        }

        /// Yields a snapshot each time the server reports one. Terminates when the socket closes;
        /// consumers stop reading on job completion regardless.
        let progressStream: AsyncStream<LiveProgress>

        private let baseURL: String
        private let connect: @Sendable (URL) -> any ComfyProgressSocket
        private let state = OSAllocatedUnfairLock(initialState: ProgressTrackerState())
        private let continuation: AsyncStream<LiveProgress>.Continuation

        /// `connect` opens the socket for a URL; tests pass a scripted one.
        init(baseURL: String, connect: @escaping @Sendable (URL) -> any ComfyProgressSocket = openWebSocket) {
            self.baseURL = baseURL
            self.connect = connect
            let (stream, continuation) = AsyncStream.makeStream(of: LiveProgress.self)
            self.progressStream = stream
            self.continuation = continuation
        }

        /// Opens the socket bound to `clientID` and begins reading. Returns false if the base URL is not
        /// a parseable http(s) URL (the tracker then yields nothing and callers fall back to polling), on
        /// any call after the first (a second socket would leak the first and feed the same stream), and
        /// when `stop` ran while the socket was opening (it is closed at once).
        @discardableResult
        func start(clientId: String) -> Bool {
            let first = state.withLock { st in
                defer { st.used = true }
                return !st.used
            }
            guard first else { return false }
            guard let url = Self.connectURL(baseURL: baseURL, clientId: clientId) else {
                continuation.finish()
                return false
            }
            let socket = connect(url)
            let reader = Task { [continuation] in
                await Self.read(socket, into: continuation)
            }
            let kept = state.withLock { st in
                guard !st.stopped else { return false }
                st.socket = socket
                st.reader = reader
                return true
            }
            if !kept {
                reader.cancel()
                socket.close()
            }
            return kept
        }

        func stop() {
            let open = state.withLock { st in
                defer { st = ProgressTrackerState(used: true, stopped: true) }
                return st
            }
            open.reader?.cancel()
            open.socket?.close()
            continuation.finish()
        }
    }
}

extension ComfyUIClient {
    /// Each node id's `class_type` in a submitted API-format workflow.
    nonisolated static func classTypes(in workflow: Any) -> [String: String] {
        guard let nodes = workflow as? [String: Any] else { return [:] }
        return nodes.compactMapValues { ($0 as? [String: Any])?["class_type"] as? String }
    }

    /// Human phase label for the running node, e.g. "Denoising". Read from the node's
    /// `class_type`: the bundled templates use numeric ids ("75:64"), so the id alone
    /// says nothing. The named ids of the built-in upscale graphs are the fallback when
    /// the class is unknown.
    nonisolated static func phaseLabel(nodeID: String?, classType: String?) -> String? {
        if let classType, let label = phaseLabel(classType: classType) {
            return label
        }
        switch nodeID {
        case "KSAMPLER": return "Denoising"
        case "ENCODE": return "Encoding image"
        case "DECODE", "POST", "SAVE": return "Decoding & saving"
        case "EMPTY": return "Preparing"
        case let id? where id.hasPrefix("CLIP"): return "Encoding prompt" // CLIP_POS / CLIP_NEG
        default: return nil
        }
    }

    nonisolated private static func phaseLabel(classType: String) -> String? {
        if (classType.contains("KSampler") && !classType.hasSuffix("Select")) || classType.hasPrefix("SamplerCustom") {
            return "Denoising"
        }
        if classType.contains("TextEncode") {
            return "Encoding prompt"
        }
        // FLUX 3's prompt upsampler and Qwen's enhancer: a text model rewrites the prompt first.
        if classType.hasPrefix("TextGenerate") {
            return "Rewriting prompt"
        }
        if classType.hasPrefix("VAEEncode") {
            return "Encoding image"
        }
        if classType.hasPrefix("VAEDecode") || classType == "SaveImage" || classType.hasSuffix("PostProcessing") {
            return "Decoding & saving"
        }
        if classType.hasPrefix("Empty"), classType.contains("Latent") {
            return "Preparing"
        }
        if classType.hasSuffix("Loader") || classType.contains("LoraLoader") {
            return "Loading models"
        }
        return nil
    }
}
