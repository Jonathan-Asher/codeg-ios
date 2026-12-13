import XCTest
@testable import Codeg

/// How long a reply that finished while the app was away takes to show once
/// the app is back, against a mock server whose every answer and socket step
/// waits a simulated round trip. The session screen was streaming the turn
/// when the app left; iOS froze its socket; the turn ended on the server
/// meanwhile. Prints one `REPLY-RETURN` line per case (the numbers in the
/// changelog and the branch report come from these) and checks only that the
/// reply shows in the end.
@MainActor
final class ReplyReturnTimingTests: XCTestCase {
    private var server: MockCodegServer!
    private var models: [SessionDetailViewModel] = []

    override func setUp() async throws {
        server = MockCodegServer()
        OutboxStore.rootOverride = FileManager.default.temporaryDirectory
            .appendingPathComponent("outbox-\(UUID().uuidString)", isDirectory: true)
        AttentionStore.shared.set(nil, for: Fixtures.conversationID)
    }

    override func tearDown() async throws {
        models.forEach { $0.teardown() }
        models = []
        server = nil
        if let root = OutboxStore.rootOverride { try? FileManager.default.removeItem(at: root) }
        OutboxStore.rootOverride = nil
    }

    nonisolated static let prompt = "Why does the login fail after a password reset?"
    nonisolated static let partial = "Looking at the reset handler."
    nonisolated static let reply = "The reset handler kept the old session token; it is cleared now and the login works."

    /// The transcript while the turn runs: the prompt only.
    nonisolated static var running: String {
        Wire.detail([Wire.user(1, prompt)])
            .replacingOccurrences(of: #""status": "pending_review""#, with: #""status": "in_progress""#)
            .replacingOccurrences(of: #""turn_state": null"#, with: #""turn_state": "running""#)
    }

    /// The transcript once the turn ended: the prompt and the whole reply.
    nonisolated static var finished: String {
        Wire.detail([Wire.user(1, prompt), Wire.agent(2, Wire.text(reply))])
    }

    /// `reply`, answered once `seconds` passed.
    nonisolated static func lagged(_ reply: MockCodegServer.Reply, after seconds: Double) -> MockCodegServer.Reply {
        guard seconds > 0 else { return reply }
        let gate = ReplyGate()
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { gate.open() }
        return .held(gate, reply)
    }

    func online() -> ConnectivityMonitor {
        let monitor = ConnectivityMonitor(source: nil)
        monitor.apply(NetworkPath(status: .satisfied, interfaces: ["wifi"]))
        return monitor
    }

    /// A session screen streaming the turn, its first socket attached to the
    /// running turn; every later socket waits `rtt` per step and finds the
    /// connection idle.
    func streamingSession(rtt: Double) async -> SessionDetailViewModel {
        server.on("get_folder_conversation") { _ in .body(Self.running) }
        server.on("acp_find_connection_for_conversation") { _ in .body(Fixtures.connectionInfo) }
        var opened = 0
        let prompting = Fixtures.snapshot(status: "prompting", liveText: Self.partial)
        let idle = Fixtures.snapshot(status: "connected", lastStopReason: "end_turn")
        let model = SessionDetailViewModel(
            client: server.client, conversationID: Fixtures.conversationID,
            makeEventStream: { _ in
                opened += 1
                return opened == 1 ? ScriptedStream(.attach(prompting)) : LaggedStream(idle, rtt: rtt)
            },
            connectivity: online())
        models.append(model)
        await model.load()
        let live = await eventually { model.isInFlight }
        XCTAssertTrue(live, "the turn streams on screen")
        return model
    }

    /// While the app is away the turn ends: every read now says so, after
    /// the round trip and the server's own time (measured on the box: a
    /// delta read 3–35 ms, a snapshot a few ms).
    func turnEndsWhileAway(rtt: Double) {
        let ended = Fixtures.snapshotJSON(status: "connected", lastStopReason: "end_turn")
        server.on("get_folder_conversation") { _ in Self.lagged(.body(Self.finished), after: rtt + 0.02) }
        server.on("acp_get_session_snapshot") { _ in Self.lagged(.body(ended), after: rtt + 0.005) }
        server.on("acp_find_connection_for_conversation") { _ in
            Self.lagged(.body(Fixtures.connectionInfo), after: rtt + 0.005)
        }
        server.on("list_all_folder_details") { _ in Self.lagged(.body("[]"), after: rtt + 0.3) }
    }

    func showsReply(_ model: SessionDetailViewModel) -> Bool {
        model.liveTurn == nil && model.turns.last.map(Self.text) == Self.reply
    }

    nonisolated static func text(_ turn: MessageTurn) -> String {
        turn.blocks.compactMap { if case .text(let t) = $0 { return t } else { return nil } }.joined()
    }

    /// Back in the foreground, as `SessionDetailView` does it. What the
    /// first frame shows, and how long until the reply shows.
    func returnToApp(_ model: SessionDetailViewModel) async -> (firstFrameRunning: Bool, firstFrameReply: Bool,
                                                                 visibleAfter: TimeInterval) {
        let firstFrameRunning = model.isInFlight
        let firstFrameReply = showsReply(model)
        let start = Date()
        Task { await model.refreshOnForeground() }
        let shown = await eventually(timeout: 20) { self.showsReply(model) }
        XCTAssertTrue(shown, "the reply shows")
        return (firstFrameRunning, firstFrameReply, Date().timeIntervalSince(start))
    }

    func report(_ path: String, rtt: Double, _ result: (firstFrameRunning: Bool, firstFrameReply: Bool,
                                                        visibleAfter: TimeInterval)) {
        let calls = server.paths.filter { $0 != "list_all_folder_details" }.suffix(8).joined(separator: ",")
        print("REPLY-RETURN path=\(path) rtt_ms=\(Int(rtt * 1000)) first_frame_running=\(result.firstFrameRunning) "
              + "first_frame_reply=\(result.firstFrameReply) "
              + "reply_visible_ms=\(Int(result.visibleAfter * 1000)) calls=\(calls)")
    }

    // MARK: - Today's return path

    /// No push reached the app (or none was sent): the reply comes when the
    /// screen reconnects on return.
    func testReturnWithoutAPush() async {
        for rtt in [0.0, 0.05, 0.25] {
            server = MockCodegServer()
            let model = await streamingSession(rtt: rtt)
            turnEndsWhileAway(rtt: rtt)
            report("foreground-only", rtt: rtt, await returnToApp(model))
        }
    }

    // MARK: - With the reply prefetched

    /// The turn-finished push (or the silent prefetch) woke the app while it
    /// was away, and the reply was read then (``ReplyPrefetch``): on return
    /// it is on screen in the first frame, the turn settled.
    func testReturnAfterAPushBroughtTheReply() async {
        for rtt in [0.0, 0.05, 0.25] {
            server = MockCodegServer()
            let model = await streamingSession(rtt: rtt)
            turnEndsWhileAway(rtt: rtt)
            let started = Date()
            let caughtUp = await model.catchUpInBackground()
            let background = Date().timeIntervalSince(started)
            XCTAssertTrue(caughtUp)
            let result = await returnToApp(model)
            XCTAssertTrue(result.firstFrameReply, "the reply is on screen in the first frame")
            XCTAssertFalse(result.firstFrameRunning, "and the turn shows as finished")
            report("push-prefetched", rtt: rtt, result)
            print("REPLY-RETURN path=push-prefetched rtt_ms=\(Int(rtt * 1000)) "
                  + "background_read_ms=\(Int(background * 1000))")
        }
    }
}

/// An event socket over a simulated network: `.ready` after the connect's
/// two round trips (TCP and the upgrade), the attach's snapshot one round
/// trip after the attach.
final class LaggedStream: SessionEventStream, @unchecked Sendable {
    let frames: AsyncStream<EventStream.Frame>
    private let continuation: AsyncStream<EventStream.Frame>.Continuation
    private let snapshot: LiveSessionSnapshot
    private let rtt: Double

    init(_ snapshot: LiveSessionSnapshot, rtt: Double) {
        self.snapshot = snapshot
        self.rtt = rtt
        var captured: AsyncStream<EventStream.Frame>.Continuation!
        frames = AsyncStream(bufferingPolicy: .unbounded) { captured = $0 }
        continuation = captured
    }

    private func after(_ seconds: Double, _ frame: EventStream.Frame) {
        let continuation = self.continuation
        guard seconds > 0 else {
            continuation.yield(frame)
            return
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { continuation.yield(frame) }
    }

    func start() { after(2 * rtt, .ready) }

    func attach(subscriptionId: String, connectionId: String, sinceSeq: UInt64?) {
        after(rtt, .snapshot(snapshot))
    }

    func detach(subscriptionId: String) {}

    func close() { continuation.finish() }
}
