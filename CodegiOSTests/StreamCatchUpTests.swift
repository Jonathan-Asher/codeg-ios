import XCTest
@testable import Codeg

/// A turn on screen whose socket dropped goes on where it stopped: the next
/// attach asks only for the events after the last one taken in, and what the
/// server sends (nothing, a lot, or a whole snapshot after all) leaves the
/// reply whole and once, the turn running or ended as it is, and only the
/// cards that still wait. Against a mock codeg server and scripted sockets.
@MainActor
final class StreamCatchUpTests: XCTestCase {
    private var server: MockCodegServer!
    private var models: [SessionDetailViewModel] = []

    override func setUp() async throws {
        server = MockCodegServer()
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

    // MARK: - Fixtures

    /// A running turn's snapshot, as of event 3 (``Fixtures/snapshotJSON``).
    private static let running = Fixtures.snapshot(status: "prompting", liveText: "Reading")
    /// What the server would send if asked for everything after the drop.
    private static let whole = Fixtures.snapshot(status: "prompting", liveText: "Everything again")

    private func event(_ seq: UInt64, _ fields: String) -> EventEnvelope {
        Fixtures.envelope(#"{"seq": \#(seq), "connection_id": "conn-1", \#(fields)}"#)
    }

    private func delta(_ seq: UInt64, _ text: String) -> EventEnvelope {
        event(seq, #""type": "content_delta", "text": \#(Fixtures.quoted(text))"#)
    }

    private func permission(_ seq: UInt64, _ id: String) -> EventEnvelope {
        event(seq, #""type": "permission_request", "request_id": "\#(id)", "tool_call": {}, "options": [{"option_id": "allow", "name": "Allow", "kind": "allow_once"}]"#)
    }

    private func openRunningTurn(_ factory: StreamFactory, warm: Bool = false) async -> SessionDetailViewModel {
        server.on("get_folder_conversation") { _ in .body(Fixtures.detail(turnState: "running")) }
        server.on("acp_find_connection_for_conversation") { _ in .body(Fixtures.connectionInfo) }
        let monitor = ConnectivityMonitor(source: nil)
        monitor.apply(NetworkPath(status: .satisfied, interfaces: ["cellular"]))
        let model = SessionDetailViewModel(client: server.client, conversationID: Fixtures.conversationID,
                                           makeEventStream: { _ in factory.make() }, connectivity: monitor,
                                           keepsSocketWarm: warm)
        models.append(model)
        model.reconnectTiming = .quick
        await model.load()
        let live = await eventually { model.isInFlight && model.liveTurn != nil }
        XCTAssertTrue(live)
        return model
    }

    private func text(_ model: SessionDetailViewModel) -> String { model.liveTurn?.mainThreadText ?? "" }

    // MARK: - Going on where it stopped

    func testAReconnectAsksOnlyForWhatWasMissedAndTheReplyGoesOn() async {
        let factory = StreamFactory([
            .attach(Self.running),
            .catchUp([delta(6, " and the config"), delta(9, ", now the tests")], upTo: 9, else: Self.whole),
        ])
        let model = await openRunningTurn(factory)
        let turn = model.liveTurn
        factory.opened[0].push(.event(delta(4, " the logs")))
        let streamed = await eventually { self.text(model) == "Reading the logs" }
        XCTAssertTrue(streamed)

        factory.opened[0].drop("The network connection was lost.")
        let caughtUp = await eventually { self.text(model) == "Reading the logs and the config, now the tests" }
        XCTAssertTrue(caughtUp, text(model))
        XCTAssertEqual(factory.opened.count, 2)
        XCTAssertEqual(factory.opened[0].attachedSince, [nil])
        XCTAssertEqual(factory.opened[1].attachedSince, [4], "after the last event on screen")
        XCTAssertTrue(model.liveTurn === turn, "the same turn, not one built anew")
        XCTAssertEqual(model.sendState, .thinking, "no longer connecting")
        XCTAssertTrue(model.isInFlight)

        // And it streams on.
        factory.opened[1].push(.event(delta(10, ".")))
        let on = await eventually { self.text(model).hasSuffix("tests.") }
        XCTAssertTrue(on)
    }

    func testTheNextReconnectGoesOnFromTheReplay() async {
        let factory = StreamFactory([
            .attach(Self.running),
            .catchUp([delta(6, " the logs")], upTo: 8, else: Self.whole),
            .catchUp([], upTo: 8, else: Self.whole),
        ])
        let model = await openRunningTurn(factory)
        factory.opened[0].drop("lost")
        let second = await eventually { self.text(model) == "Reading the logs" }
        XCTAssertTrue(second)
        factory.opened[1].drop("lost again")
        let third = await eventually { factory.opened.count == 3 && factory.opened[2].attachedSince == [8] }
        XCTAssertTrue(third, "up to where the server said, not only the last event")
        let settled = await eventually { model.sendState == .thinking }
        XCTAssertTrue(settled, "nothing was missed: that confirms the attach too")
        XCTAssertEqual(text(model), "Reading the logs")
    }

    func testAServerThatCantSayWhatWasMissedSendsEverything() async {
        let factory = StreamFactory([.attach(Self.running), .attach(Self.whole)])
        let model = await openRunningTurn(factory)
        factory.opened[0].push(.event(delta(4, " the logs")))
        _ = await eventually { self.text(model) == "Reading the logs" }
        factory.opened[0].drop("lost")
        let rebuilt = await eventually { self.text(model) == "Everything again" }
        XCTAssertTrue(rebuilt)
        XCTAssertEqual(factory.opened[1].attachedSince, [4], "it was asked for less")
        XCTAssertTrue(model.isInFlight)
    }

    func testASendsTurnGoesOnTheSameWay() async {
        server.on("get_folder_conversation") { _ in .body(Fixtures.detail()) }
        server.on("acp_connect") { _ in .body(#""conn-1""#) }
        server.on("acp_prompt") { _ in .body("null") }
        let factory = StreamFactory([
            .attach(Fixtures.snapshot(status: "connected")),
            .catchUp([delta(7, " are green")], upTo: 7, else: Self.whole),
        ])
        let model = SessionDetailViewModel(client: server.client, conversationID: Fixtures.conversationID,
                                           makeEventStream: { _ in factory.make() })
        models.append(model)
        model.reconnectTiming = .quick
        await model.load()
        model.draft = "Run the tests"
        model.sendFromComposer()
        _ = await eventually { self.server.calls("acp_prompt").count == 1 }
        factory.opened[0].push(.event(event(4, #""type": "status_changed", "status": "prompting""#)))
        factory.opened[0].push(.event(delta(5, "All tests")))
        _ = await eventually { self.text(model) == "All tests" }
        factory.opened[0].drop("lost")
        let caughtUp = await eventually { self.text(model) == "All tests are green" }
        XCTAssertTrue(caughtUp, text(model))
        XCTAssertEqual(factory.opened[1].attachedSince, [5])
        XCTAssertEqual(server.calls("acp_prompt").count, 1)
    }

    // MARK: - A turn that ended meanwhile

    func testATurnThatEndedMeanwhileEndsWithTheReplay() async {
        let factory = StreamFactory([
            .attach(Self.running),
            .catchUp([delta(5, " done."), event(6, #""type": "turn_complete", "stop_reason": "max_tokens""#)],
                     upTo: 6, else: Self.whole),
        ])
        let model = await openRunningTurn(factory)
        server.on("get_folder_conversation") { _ in
            .body(Wire.detail([Wire.user(0, "Read them"), Wire.agent(1, Wire.text("Reading done."))]))
        }
        factory.opened[0].drop("lost")
        let ended = await eventually { !model.isInFlight && model.liveTurn == nil }
        XCTAssertTrue(ended)
        XCTAssertEqual(model.lastStopReason, "max_tokens", "how it ended came with it")
    }

    func testATurnThatStaysSilentAfterAReconnectIsCheckedWithTheServer() async {
        // Whatever went wrong: the server says nothing was missed, and yet
        // the turn is over.
        let factory = StreamFactory([.attach(Self.running), .catchUp([], upTo: 3, else: Self.whole)])
        let model = await openRunningTurn(factory)
        let ended = Fixtures.snapshotJSON(status: "connected", lastStopReason: "end_turn")
        server.on("acp_get_session_snapshot") { _ in .body(ended) }
        factory.opened[0].drop("lost")
        let settled = await eventually { !model.isInFlight }
        XCTAssertTrue(settled, "not left working for good")
    }

    func testASilentTurnThatStillRunsIsLeftAlone() async throws {
        let factory = StreamFactory([.attach(Self.running), .catchUp([], upTo: 3, else: Self.whole)])
        let model = await openRunningTurn(factory)
        let stillRunning = Fixtures.snapshotJSON(status: "prompting")
        server.on("acp_get_session_snapshot") { _ in .body(stillRunning) }
        factory.opened[0].drop("lost")
        let asked = await eventually { !self.server.calls("acp_get_session_snapshot").isEmpty }
        XCTAssertTrue(asked)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(model.isInFlight)
        XCTAssertEqual(factory.opened.count, 2)
    }

    // MARK: - What waits

    func testACardAnsweredElsewhereMeanwhileGoesWithTheReplay() async {
        let factory = StreamFactory([
            .attach(Self.running),
            .catchUp([event(5, #""type": "permission_resolved", "request_id": "p1""#), permission(6, "p2")],
                     upTo: 6, else: Self.whole),
        ])
        let model = await openRunningTurn(factory)
        factory.opened[0].push(.event(permission(4, "p1")))
        let shown = await eventually { model.pendingPermission?.requestId == "p1" }
        XCTAssertTrue(shown)
        factory.opened[0].drop("lost")
        let next = await eventually { model.pendingPermission?.requestId == "p2" }
        XCTAssertTrue(next)
    }

    func testACardAnsweredElsewhereMeanwhileGoesWithASnapshotToo() async {
        let factory = StreamFactory([.attach(Self.running), .attach(Self.whole)])
        let model = await openRunningTurn(factory)
        factory.opened[0].push(.event(permission(4, "p1")))
        _ = await eventually { model.pendingPermission != nil }
        factory.opened[0].drop("lost")
        let gone = await eventually { self.text(model) == "Everything again" && model.pendingPermission == nil }
        XCTAssertTrue(gone, "the snapshot says nothing waits")
    }

    func testACardAnsweredHereWhileTheSocketWasAwayIsNotAskedAgain() async {
        server.on("acp_respond_permission") { _ in .body("null") }
        let factory = StreamFactory([.attach(Self.running)], fallback: .silent)
        let model = await openRunningTurn(factory)
        factory.opened[0].push(.event(permission(4, "p1")))
        _ = await eventually { model.pendingPermission != nil }
        factory.opened[0].drop("lost")
        _ = await eventually { factory.opened.count == 2 }
        let answered = await model.respondPermission(optionId: "allow")
        XCTAssertTrue(answered)
        // The server repeats the request, then says it was answered.
        factory.opened[1].open(.catchUp([permission(5, "p1"), delta(6, " on")], upTo: 6, else: Self.whole))
        let on = await eventually { self.text(model) == "Reading on" }
        XCTAssertTrue(on)
        XCTAssertNil(model.pendingPermission)
    }

    func testTheHeadOfALargeSnapshotShowsWhatWaitsAndNothingElse() async throws {
        let json = #"{"connection_id": "conn-1", "status": "prompting", "event_seq": 90, "pending_permission": {"request_id": "p9", "tool_call": {}, "options": []}}"#
        let head = try CodegJSON.decoder.decode(LiveSessionSnapshot.self, from: Data(json.utf8))
        let factory = StreamFactory([.attach(Self.running)], fallback: .silent)
        let model = await openRunningTurn(factory)
        factory.opened[0].drop("lost")
        _ = await eventually { factory.opened.count == 2 }
        factory.opened[1].push(.snapshotHead(head))
        let shown = await eventually { model.pendingPermission?.requestId == "p9" }
        XCTAssertTrue(shown)
        XCTAssertEqual(text(model), "Reading", "the reply stays as it is until the rest is in")

        // The socket goes before the rest: the head was no position.
        factory.opened[1].drop("lost")
        _ = await eventually { factory.opened.count == 3 }
        factory.opened[2].open(.catchUp([], upTo: 3, else: Self.whole))
        let asked = await eventually { factory.opened[2].attachedSince == [3] }
        XCTAssertTrue(asked)
    }

    // MARK: - The socket kept between turns

    func testTheIdleSocketAsksWhatItMissedAndATurnThatStartedArrivesWhole() async {
        let factory = StreamFactory([
            .attach(Fixtures.snapshot(status: "connected")),
            .catchUp([event(5, #""type": "status_changed", "status": "prompting""#), delta(6, "never shown")],
                     upTo: 6, else: Self.whole),
        ])
        server.on("get_folder_conversation") { _ in .body(Fixtures.detail()) }
        server.on("acp_find_connection_for_conversation") { _ in .body(Fixtures.connectionInfo) }
        let model = SessionDetailViewModel(client: server.client, conversationID: Fixtures.conversationID,
                                           makeEventStream: { _ in factory.make() }, keepsSocketWarm: true)
        models.append(model)
        model.reconnectTiming = .quick
        await model.load()
        _ = await eventually { model.socketReadyForSend }
        factory.opened[0].drop("lost")
        let adopted = await eventually { self.text(model) == "Everything again" }
        XCTAssertTrue(adopted, text(model))
        XCTAssertEqual(factory.opened[1].attachedSince, [3, nil], "what was missed, then the turn that started")
        XCTAssertTrue(model.isInFlight)
    }

    func testASnapshotLeftUnreadWhileThePromptIsOnItsWayIsAskedForAgain() async {
        let gate = ReplyGate()
        server.on("get_folder_conversation") { _ in .body(Fixtures.detail()) }
        server.on("acp_connect") { _ in .body(#""conn-1""#) }
        server.on("acp_prompt") { _ in .held(gate, .body("null")) }
        let factory = StreamFactory([.attach(Fixtures.snapshot(status: "connected"))])
        let model = SessionDetailViewModel(client: server.client, conversationID: Fixtures.conversationID,
                                           makeEventStream: { _ in factory.make() })
        models.append(model)
        await model.load()
        model.draft = "Run the tests"
        model.sendFromComposer()
        _ = await eventually { self.server.calls("acp_prompt").count == 1 }
        // The stream changed sockets and the server could only send a snapshot,
        // which may predate the turn.
        factory.opened[0].push(.snapshot(Self.whole))
        factory.opened[0].push(.event(delta(9, "tail")))
        _ = await eventually { self.text(model) == "tail" }
        XCTAssertEqual(factory.opened[0].attachedSince, [nil])
        gate.open()
        let again = await eventually { factory.opened[0].attachedSince == [nil, nil] }
        XCTAssertTrue(again, "the reply's beginning may be in it")
    }

    // MARK: - Watched

    func testOnlyASessionSomeoneSeesOrHearsIsPinged() async {
        let factory = StreamFactory([.attach(Self.running)])
        let model = await openRunningTurn(factory)
        XCTAssertEqual(factory.opened[0].isWatched, false)
        model.setOnScreen(true)
        XCTAssertEqual(factory.opened[0].isWatched, true)
        model.setOnScreen(false)
        XCTAssertEqual(factory.opened[0].isWatched, false)
        model.isTalking = true
        XCTAssertEqual(factory.opened[0].isWatched, true, "Talk goes on with the screen locked")
        model.isTalking = false
    }

    // MARK: - The position itself

    func testThePositionBelongsToOneConnectionAndOnlyMovesForward() {
        var cursor = StreamCursor()
        XCTAssertNil(cursor.position(in: "a"))
        cursor.took(eventAt: 5, of: "a")
        XCTAssertNil(cursor.position(in: "a"), "an event alone vouches for nothing before it")
        cursor.took(snapshotAt: 7, of: "a")
        cursor.took(eventAt: 9, of: "a")
        cursor.took(eventAt: 8, of: "a")
        XCTAssertEqual(cursor.position(in: "a"), 9)
        XCTAssertNil(cursor.position(in: "b"))
        cursor.took(eventAt: 20, of: "b")
        XCTAssertEqual(cursor.position(in: "a"), 9)
        cursor.took(snapshotAt: nil, of: "a")
        XCTAssertNil(cursor.position(in: "a"), "an older server's snapshot has no number")
        cursor.took(eventAt: 3, of: "a")
        XCTAssertEqual(cursor.position(in: "a"), 3)
        cursor.forget()
        XCTAssertNil(cursor.position(in: "a"))
    }
}
