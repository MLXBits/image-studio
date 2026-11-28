import Foundation
@testable import MLXBits_Image_Studio
import os
import Testing

/// A websocket that plays back scripted frames. Once they run out it drops, as a
/// closed connection does, or waits until it is closed.
nonisolated final class ScriptedProgressSocket: ComfyProgressSocket {
    typealias Message = URLSessionWebSocketTask.Message

    private struct State {
        var frames: [Message]
        var waitsWhenDrained: Bool
        var waiter: CheckedContinuation<Message, any Error>?
        var closed = false
        var receives = 0
        var concurrentReceives = 0
    }

    private let state: OSAllocatedUnfairLock<State>

    var isClosed: Bool {
        state.withLock { $0.closed }
    }

    /// How many times the reader asked for a frame.
    var receives: Int {
        state.withLock { $0.receives }
    }

    /// Reads started while another was still parked. The tracker has one reader, so
    /// every test expects none.
    var concurrentReceives: Int {
        state.withLock { $0.concurrentReceives }
    }

    /// Whether a read is parked, waiting for a frame or the close.
    var isWaiting: Bool {
        state.withLock { $0.waiter != nil }
    }

    init(_ frames: [Message], waitsWhenDrained: Bool = false) {
        state = OSAllocatedUnfairLock(initialState: State(frames: frames, waitsWhenDrained: waitsWhenDrained))
    }

    func receive() async throws -> Message {
        try await withCheckedThrowingContinuation { continuation in
            let result: Result<Message, any Error>? = state.withLock { s in
                s.receives += 1
                if s.closed {
                    return .failure(URLError(.cancelled))
                }
                if !s.frames.isEmpty {
                    return .success(s.frames.removeFirst())
                }
                if s.waitsWhenDrained {
                    // One reader at a time: a second would orphan the first's continuation,
                    // so it fails at once and is counted instead.
                    guard s.waiter == nil else {
                        s.concurrentReceives += 1
                        return .failure(URLError(.badServerResponse))
                    }
                    s.waiter = continuation
                    return nil
                }
                return .failure(URLError(.networkConnectionLost))
            }
            if let result {
                continuation.resume(with: result)
            }
        }
    }

    func close() {
        let waiter = state.withLock { s in
            s.closed = true
            defer { s.waiter = nil }
            return s.waiter
        }
        waiter?.resume(throwing: URLError(.cancelled))
    }
}

/// The progress socket's read loop: frames in, snapshots out, and an end when the
/// socket drops or the run stops.
@MainActor
struct ComfyProgressTrackerTests {
    private typealias Tracker = ComfyUIClient.ProgressTracker

    private func tracker(_ socket: ScriptedProgressSocket) -> Tracker {
        Tracker(baseURL: "http://127.0.0.1:8188") { _ in socket }
    }

    private func snapshots(of tracker: Tracker) async -> [ComfyUIClient.LiveProgress] {
        var all: [ComfyUIClient.LiveProgress] = []
        for await snap in tracker.progressStream {
            all.append(snap)
        }
        return all
    }

    /// Each progress frame becomes a snapshot in order, the node list grows across
    /// frames, and other frames are skipped. The stream ends when the socket drops.
    @Test func framesBecomeSnapshotsUntilTheSocketDrops() async {
        let socket = ScriptedProgressSocket([
            .string(#"{"type":"status","data":{"status":{}}}"#),
            .string(#"{"type":"executing","data":{"node":"6"}}"#),
            .data(Data(#"{"type":"progress","data":{"node":"9","value":3,"max":8}}"#.utf8)),
            .string(#"{"type":"crystools.monitor","data":{}}"#),
        ])
        let t = tracker(socket)
        #expect(t.start(clientId: "c1"))
        let snaps = await snapshots(of: t)
        #expect(snaps == [
            .init(nodeID: "6", executedNodes: ["6"]),
            .init(step: 3, totalSteps: 8, nodeID: "9", executedNodes: ["6", "9"]),
        ])
    }

    @Test func aSocketThatDropsAtOnceEndsTheStreamEmpty() async {
        let t = tracker(ScriptedProgressSocket([]))
        #expect(t.start(clientId: "c1"))
        #expect(await snapshots(of: t).isEmpty)
    }

    /// Stopping closes the socket and ends the stream while a read is still waiting.
    @Test func stopClosesTheSocketAndEndsTheStream() async {
        let socket = ScriptedProgressSocket([.string(#"{"type":"executing","data":{"node":"6"}}"#)], waitsWhenDrained: true)
        let t = tracker(socket)
        #expect(t.start(clientId: "c1"))
        var iterator = t.progressStream.makeAsyncIterator()
        #expect(await iterator.next()?.nodeID == "6")
        // Stop while the second read is parked, not before the reader gets to it.
        for _ in 0 ..< 400 where !socket.isWaiting {
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(socket.isWaiting)
        t.stop()
        #expect(await iterator.next() == nil)
        #expect(socket.isClosed)
        // The reader asked once for the frame and once more for the read that stop
        // ended; a reader that kept going after the close would ask again and again.
        try? await Task.sleep(for: .milliseconds(100))
        #expect(socket.receives == 2)
        #expect(socket.concurrentReceives == 0)
    }

    /// A tracker opens one socket in its life: a second start, or one after stop,
    /// opens nothing.
    @Test func aTrackerOpensOneSocket() {
        let opened = OSAllocatedUnfairLock(initialState: 0)
        let t = Tracker(baseURL: "http://127.0.0.1:8188") { _ in
            opened.withLock { $0 += 1 }
            return ScriptedProgressSocket([], waitsWhenDrained: true)
        }
        #expect(t.start(clientId: "c1"))
        #expect(!t.start(clientId: "c1"))
        t.stop()
        #expect(!t.start(clientId: "c1"))
        #expect(opened.withLock { $0 } == 1)
    }

    /// A stop that lands while start is opening the socket still closes it.
    @Test func aStopDuringStartClosesTheSocket() async {
        let socket = ScriptedProgressSocket([], waitsWhenDrained: true)
        let tracker = OSAllocatedUnfairLock<Tracker?>(initialState: nil)
        let t = Tracker(baseURL: "http://127.0.0.1:8188") { _ in
            tracker.withLock { $0 }?.stop()
            return socket
        }
        tracker.withLock { $0 = t }
        #expect(!t.start(clientId: "c1"))
        #expect(socket.isClosed)
        #expect(await snapshots(of: t).isEmpty)
    }

    /// Every run's socket comes from one shared session, so no run leaves a session
    /// behind that is never invalidated.
    @Test func everySocketSharesOneSession() throws {
        let url = try #require(URL(string: "ws://127.0.0.1:1/ws"))
        let sockets = [Tracker.openWebSocket(url), Tracker.openWebSocket(url)]
        defer { sockets.forEach { $0.close() } }
        for socket in sockets {
            let web = try #require(socket as? ComfyWebSocket)
            #expect(web.session === Tracker.socketSession)
        }
    }

    /// A base URL that isn't http(s) opens no socket, and the stream ends at once.
    @Test func aBadBaseURLOpensNothing() async {
        let opened = OSAllocatedUnfairLock(initialState: false)
        let t = Tracker(baseURL: "192.168.1.2:8188") { _ in
            opened.withLock { $0 = true }
            return ScriptedProgressSocket([])
        }
        #expect(!t.start(clientId: "c1"))
        #expect(await snapshots(of: t).isEmpty)
        #expect(!opened.withLock { $0 })
    }

    /// The socket is addressed to the submitter's client id, on the same path prefix
    /// as the HTTP calls, and over TLS when they are.
    @Test func theSocketURLFollowsTheBaseURL() {
        #expect(Tracker.connectURL(baseURL: "http://host:8188", clientId: "c1")?.absoluteString
            == "ws://host:8188/ws?clientId=c1")
        #expect(Tracker.connectURL(baseURL: "https://host/comfy", clientId: "c1")?.absoluteString
            == "wss://host/comfy/ws?clientId=c1")
        #expect(Tracker.connectURL(baseURL: "ftp://host", clientId: "c1") == nil)
        #expect(Tracker.connectURL(baseURL: "host:8188", clientId: "c1") == nil)
    }
}
