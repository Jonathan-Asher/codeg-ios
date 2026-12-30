import XCTest
@testable import Codeg

/// A server that doesn't answer never leaves a send hanging. On mobile data
/// the link to the box can go one-way for minutes: the phone's requests reach
/// it, its answers never come back. Within seconds (here a sped-up copy of the
/// app's 3 + 5 s) the message waits above the message bar as "Not sent · Can't
/// reach Box — will send when it's back", a message written meanwhile queues
/// behind it, a dropped socket tries at once when the server answers, and
/// the moment it answers the message goes by itself under the same client id,
/// not delivered twice when the server already had it. Against a mock codeg
/// server, scripted sockets and a scripted health probe.
@MainActor
final class UnreachableServerTests: XCTestCase {
    private var server: MockCodegServer!
    private var models: [SessionDetailViewModel] = []
    private var probe: ProbeSwitch!

    /// The app's rules, sped up.
    private static let timing = ReachabilityRules.Timing(stallAfter: 0.3, keepAnswering: 1, probeTimeout: 0.4,
                                                         trustFailure: 0.3, retryDelays: [0.2])

    /// The health probe: answered or not, as the test says.
    private final class ProbeSwitch: @unchecked Sendable {
        private let lock = NSLock()
        private var answering = false
        private var count = 0

        var answers: Bool {
            get { lock.withLock { answering } }
            set { lock.withLock { answering = newValue } }
        }

        var calls: Int { lock.withLock { count } }

        var run: ServerReachability.Probe {
            { [self] in
                let answers = self.lock.withLock { () -> Bool in
                    self.count += 1
                    return self.answering
                }
                if answers { return 200 }
                // No answer: it is given up after the probe timeout.
                try? await Task.sleep(for: .seconds(30))
                return nil
            }
        }
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func next() -> Int { lock.withLock { count += 1; return count } }
    }

    override func setUp() async throws {
        server = MockCodegServer()
        probe = ProbeSwitch()
        OutboxStore.rootOverride = FileManager.default.temporaryDirectory
            .appendingPathComponent("outbox-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() async throws {
        models.forEach { $0.teardown() }
        models = []
        server = nil
        if let root = OutboxStore.rootOverride { try? FileManager.default.removeItem(at: root) }
        OutboxStore.rootOverride = nil
    }

    private func makeReachability() -> ServerReachability {
        ServerReachability(serverName: "Box", timing: Self.timing, probe: probe.run)
    }

    private func openIdleSession(_ factory: StreamFactory,
                                 reachability: ServerReachability) async -> SessionDetailViewModel {
        server.on("get_folder_conversation") { _ in .body(Fixtures.detail()) }
        server.on("acp_connect") { _ in .body(#""conn-1""#) }
        let model = SessionDetailViewModel(client: server.client, conversationID: Fixtures.conversationID,
                                           makeEventStream: { _ in factory.make() },
                                           reachability: reachability)
        models.append(model)
        await model.load()
        XCTAssertEqual(model.phase, .loaded)
        return model
    }

    private func promptIDs() -> [String] {
        server.calls("acp_prompt").compactMap { $0.body["clientMessageId"] as? String }
    }

    // MARK: - A send

    func testASendTheServerNeverAnswersWaitsAsNotSentWithinSeconds() async {
        // The box takes the prompt, but its answer never reaches the phone.
        let gate = ReplyGate()
        server.on("acp_prompt") { _ in .held(gate, .body("null")) }
        let reachability = makeReachability()
        let model = await openIdleSession(StreamFactory([.attach(Fixtures.snapshot(status: "connected"))]),
                                          reachability: reachability)

        let started = Date()
        model.draft = "Run the tests"
        model.sendFromComposer()
        XCTAssertTrue(model.isInFlight)

        let kept = await eventually(timeout: 5) {
            model.queuedMessages.first?.failure != nil && model.serverUnreachable
        }
        XCTAssertTrue(kept, "kept as Not sent, not a spinner")
        XCTAssertLessThan(Date().timeIntervalSince(started), 3, "within the probe's deadline, not the request's timeout")
        XCTAssertEqual(model.queuedMessages.first?.text, "Run the tests")
        XCTAssertFalse(model.isInFlight)
        XCTAssertTrue(model.pendingUserTurns.isEmpty, "out of the conversation until it is sent")
        XCTAssertNil(model.notice, "the row says it, and that it goes by itself")
        XCTAssertEqual(model.unreachableServerName, "Box")
        XCTAssertEqual(model.queuedMessages.first?.failure?.label(unreachableServer: model.unreachableServerName),
                       "Can't reach Box — will send when it's back")
        XCTAssertEqual(model.draft, "")
        XCTAssertGreaterThanOrEqual(probe.calls, 1)
        gate.open()
    }

    func testTheMessageGoesTheMomentTheServerAnswersAndIsNotDeliveredTwice() async {
        // The first prompt reached the box (its answer was lost); the resend
        // is answered as the duplicate it is.
        let gate = ReplyGate()
        let attempts = Counter()
        server.on("acp_prompt") { _ in
            attempts.next() == 1 ? .held(gate, .body("null")) : .body(#"{"duplicate": true}"#)
        }
        let reachability = makeReachability()
        let model = await openIdleSession(StreamFactory([
            .attach(Fixtures.snapshot(status: "connected")),
            .attach(Fixtures.snapshot(status: "connected")),
        ]), reachability: reachability)

        model.draft = "Deploy it"
        model.sendFromComposer()
        let kept = await eventually(timeout: 5) { model.queuedMessages.first?.failure != nil }
        XCTAssertTrue(kept)
        try? await Task.sleep(for: .milliseconds(800))
        XCTAssertEqual(server.calls("acp_prompt").count, 1, "nothing is sent while the server doesn't answer")
        XCTAssertGreaterThan(probe.calls, 1, "it is asked every few seconds meanwhile")

        probe.answers = true
        let resent = await eventually(timeout: 5) { self.server.calls("acp_prompt").count == 2 }
        XCTAssertTrue(resent, "sent again by itself once the server answers")
        let ids = promptIDs()
        XCTAssertEqual(ids.count, 2)
        XCTAssertEqual(ids.first, ids.last, "under the same client id")
        let settled = await eventually { model.queuedMessages.isEmpty && !model.isInFlight }
        XCTAssertTrue(settled, "taken as delivered: nothing left to send")
        XCTAssertTrue(model.pendingUserTurns.isEmpty, "no second copy on screen")
        XCTAssertFalse(model.serverUnreachable)
        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(server.calls("acp_prompt").count, 2, "and never a third time")
        gate.open()
    }

    func testAMessageWrittenMeanwhileWaitsBehindTheUnsentOne() async {
        let gate = ReplyGate()
        server.on("acp_prompt") { _ in .held(gate, .body("null")) }
        let reachability = makeReachability()
        let model = await openIdleSession(StreamFactory([.attach(Fixtures.snapshot(status: "connected"))]),
                                          reachability: reachability)
        model.draft = "First"
        model.sendFromComposer()
        let kept = await eventually(timeout: 5) { model.queuedMessages.first?.failure != nil }
        XCTAssertTrue(kept)

        model.draft = "Second"
        model.sendFromComposer()
        let ordered = await eventually(timeout: 5) {
            model.queuedMessages.map(\.text) == ["First", "Second"] && !model.isInFlight
                && model.queuedMessages.first?.failure != nil
        }
        XCTAssertTrue(ordered, "the second waits behind the first, which was tried again")
        XCTAssertEqual(model.draft, "")
        XCTAssertEqual(server.calls("acp_prompt").count, 1, "no request into a server known not to answer")
        gate.open()
    }

    func testASendRightAfterTheServerWasFoundSilentFailsAtOnce() async {
        let reachability = makeReachability()
        let model = await openIdleSession(StreamFactory([.attach(Fixtures.snapshot(status: "connected"))]),
                                          reachability: reachability)
        // A socket's probe just went unanswered.
        _ = await reachability.probe()
        XCTAssertEqual(reachability.verdict, .unreachable)

        let started = Date()
        model.draft = "Are you there?"
        model.sendFromComposer()
        let kept = await eventually(timeout: 3) { model.queuedMessages.first?.failure != nil }
        XCTAssertTrue(kept)
        XCTAssertLessThan(Date().timeIntervalSince(started), 1.5)
        XCTAssertTrue(server.calls("acp_prompt").isEmpty)
    }

    // MARK: - The socket of a running turn

    func testADroppedSocketKeepsTryingAndTriesAtOnceWhenTheServerAnswers() async throws {
        let prompting = ScriptedStream.Script.attach(Fixtures.snapshot(status: "prompting", liveText: "Reading the logs"))
        let factory = StreamFactory([prompting], fallback: .silent)
        let monitor = ConnectivityMonitor(source: nil)
        monitor.apply(NetworkPath(status: .satisfied, interfaces: ["cellular"]))
        let status = LinkStatus(connectivity: monitor)
        let reachability = makeReachability()
        server.on("get_folder_conversation") { _ in .body(Fixtures.detail(turnState: "running")) }
        server.on("acp_find_connection_for_conversation") { _ in .body(Fixtures.connectionInfo) }
        let model = SessionDetailViewModel(client: server.client, conversationID: Fixtures.conversationID,
                                           makeEventStream: { _ in factory.make() },
                                           connectivity: monitor, linkStatus: status, reachability: reachability)
        models.append(model)
        model.reconnectTiming = .quick
        await model.load()
        let live = await eventually { model.isInFlight }
        XCTAssertTrue(live)

        // The socket's pong went unanswered and so did the probe: dead, and
        // the server can't be reached.
        _ = await reachability.probe()
        factory.opened[0].drop(EventStream.noAnswerReason)
        try await Task.sleep(for: .milliseconds(1_200))
        XCTAssertEqual(factory.opened.count, 2, "one stream, which tries by itself")
        XCTAssertTrue(factory.opened[1].isRetrying)
        XCTAssertTrue(model.isInFlight, "the turn stays on screen")
        XCTAssertNil(model.liveTurn?.errorMessage)
        XCTAssertTrue(status.inputs.down, "the capsule says it is reconnecting")
        XCTAssertGreaterThan(probe.calls, 1, "the server is asked every few seconds")

        probe.answers = true
        let tried = await eventually(timeout: 5) { factory.opened[1].triesNow > 0 }
        XCTAssertTrue(tried, "an attempt the moment the server answers")
        factory.opened[1].open(prompting)
        let reattached = await eventually(timeout: 5) { !status.inputs.down }
        XCTAssertTrue(reattached)
        XCTAssertEqual(factory.opened.count, 2)
        XCTAssertEqual(factory.opened[1].attachedConnections, ["conn-1"])
        XCTAssertTrue(model.isInFlight)
    }
}
