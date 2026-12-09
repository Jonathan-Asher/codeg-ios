import XCTest
@testable import Codeg

/// The session screen keeping its event socket ready for the next message
/// (``SessionDetailViewModel/keepsSocketWarm``), against a mock codeg server
/// and scripted sockets: a message goes out over the socket kept from the
/// open or the last turn (no second socket, no second attach), messages keep
/// their order and go once each, a socket lost mid-turn is recovered, the
/// agent is opened ahead (`acp_preconnect`) and connected once when the
/// message bar gets focus, also when a send races that connect.
@MainActor
final class WarmSocketSendTests: XCTestCase {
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

    private func makeModel(_ factory: StreamFactory, warm: Bool = true) -> SessionDetailViewModel {
        let model = SessionDetailViewModel(client: server.client, conversationID: Fixtures.conversationID,
                                           makeEventStream: { _ in factory.make() }, keepsSocketWarm: warm)
        models.append(model)
        return model
    }

    /// A screen opened on a session whose agent is connected and idle.
    private func openConnectedIdleSession(_ factory: StreamFactory) async -> SessionDetailViewModel {
        server.on("get_folder_conversation") { _ in .body(Fixtures.detail()) }
        server.on("acp_find_connection_for_conversation") { _ in .body(Fixtures.connectionInfo) }
        let model = makeModel(factory)
        await model.load()
        XCTAssertEqual(model.phase, .loaded)
        let ready = await eventually { model.socketReadyForSend }
        XCTAssertTrue(ready, "the idle connection's socket is kept, attached")
        return model
    }

    private func promptTexts() -> [String] {
        server.calls("acp_prompt").compactMap { call in
            (call.body["blocks"] as? [[String: Any]])?.first?["text"] as? String
        }
    }

    // MARK: - The send goes over the kept socket

    func testAMessageGoesOverTheSocketKeptFromTheOpen() async {
        let factory = StreamFactory([.attach(Fixtures.snapshot(status: "connected"))])
        let model = await openConnectedIdleSession(factory)
        let socket = factory.opened[0]

        model.draft = "Run the tests"
        model.sendFromComposer()

        let prompted = await eventually { self.server.calls("acp_prompt").count == 1 }
        XCTAssertTrue(prompted)
        XCTAssertEqual(factory.opened.count, 1, "no second socket")
        XCTAssertEqual(socket.attachedConnections, ["conn-1"], "no second attach to wait for")
        XCTAssertEqual(model.warmSocketSends, 1)
        XCTAssertTrue(server.calls("acp_connect").isEmpty, "the connection found on open is used")
        XCTAssertTrue(model.isInFlight)

        // The reply streams into the send's turn over that socket.
        socket.push(Wire.delta("All green."))
        let streamed = await eventually {
            model.liveTurn?.snapshotAsMessageTurn().blocks.contains(.text("All green.")) == true
        }
        XCTAssertTrue(streamed)
        XCTAssertNil(model.notice)
    }

    func testTheSocketStaysAfterTheTurnAndCarriesTheNextMessage() async {
        let factory = StreamFactory([.attach(Fixtures.snapshot(status: "connected"))])
        let model = await openConnectedIdleSession(factory)
        let socket = factory.opened[0]

        model.draft = "Run the tests"
        model.sendFromComposer()
        _ = await eventually { self.server.calls("acp_prompt").count == 1 }
        server.on("get_folder_conversation") { _ in
            .body(Wire.detail([Wire.user(0, "Run the tests"), Wire.agent(1, Wire.text("All green."))]))
        }
        socket.push(Wire.delta("All green."))
        socket.push(Wire.turnComplete)
        let ended = await eventually { !model.isInFlight && model.liveTurn == nil }
        XCTAssertTrue(ended)
        XCTAssertFalse(socket.isClosed, "kept for the next message")
        let ready = await eventually { model.socketReadyForSend }
        XCTAssertTrue(ready)

        model.draft = "Ship it"
        model.sendFromComposer()
        let second = await eventually { self.server.calls("acp_prompt").count == 2 }
        XCTAssertTrue(second)
        XCTAssertEqual(factory.opened.count, 1, "still one socket")
        XCTAssertEqual(model.warmSocketSends, 2)
        XCTAssertEqual(promptTexts(), ["Run the tests", "Ship it"])
    }

    func testWithoutAKeptSocketASendOpensOneAsBefore() async {
        server.on("get_folder_conversation") { _ in .body(Fixtures.detail()) }
        server.on("acp_find_connection_for_conversation") { _ in .body(Fixtures.connectionInfo) }
        let factory = StreamFactory([.attach(Fixtures.snapshot(status: "connected"))])
        let model = makeModel(factory, warm: false)
        await model.load()
        let closed = await eventually { factory.opened.count == 1 && factory.opened[0].isClosed }
        XCTAssertTrue(closed, "an idle connection's socket is let go when nothing keeps it")

        model.draft = "Run the tests"
        model.sendFromComposer()
        let prompted = await eventually { self.server.calls("acp_prompt").count == 1 }
        XCTAssertTrue(prompted)
        XCTAssertEqual(factory.opened.count, 2, "a fresh socket for the send")
        XCTAssertEqual(model.warmSocketSends, 0)
    }

    // MARK: - Order, and never twice

    func testMessagesKeepTheirOrderAndGoOnceEach() async {
        let factory = StreamFactory([.attach(Fixtures.snapshot(status: "connected"))])
        let model = await openConnectedIdleSession(factory)
        let socket = factory.opened[0]

        model.draft = "First"
        model.sendFromComposer()
        _ = await eventually { self.server.calls("acp_prompt").count == 1 }
        // Written while the agent replies: queued behind the turn.
        model.draft = "Second"
        model.sendFromComposer()
        model.draft = "Third"
        model.sendFromComposer()
        XCTAssertEqual(model.queuedMessages.map(\.text), ["Second", "Third"])

        server.on("get_folder_conversation") { _ in
            .body(Wire.detail([Wire.user(0, "First"), Wire.agent(1, Wire.text("One."))]))
        }
        socket.push(Wire.delta("One."))
        socket.push(Wire.turnComplete)
        let secondWent = await eventually { self.server.calls("acp_prompt").count == 2 }
        XCTAssertTrue(secondWent)
        socket.push(Wire.delta("Two."))
        socket.push(Wire.turnComplete)
        let thirdWent = await eventually { self.server.calls("acp_prompt").count == 3 }
        XCTAssertTrue(thirdWent)

        XCTAssertEqual(promptTexts(), ["First", "Second", "Third"])
        let ids = server.calls("acp_prompt").compactMap { $0.body["clientMessageId"] as? String }
        XCTAssertEqual(Set(ids).count, 3, "each message under its own id")
        XCTAssertEqual(factory.opened.count, 1)
        XCTAssertTrue(model.queuedMessages.isEmpty)
    }

    // MARK: - Lost mid-turn

    func testAKeptSocketLostMidTurnIsReconnectedWithoutResending() async {
        let factory = StreamFactory([
            .attach(Fixtures.snapshot(status: "connected")),
            .attach(Fixtures.snapshot(status: "prompting", liveText: "Halfway through the migration")),
        ])
        let model = await openConnectedIdleSession(factory)
        model.reconnectTiming = .init(base: .milliseconds(10), cap: .milliseconds(40), slow: .milliseconds(150))

        model.draft = "Run the migration"
        model.sendFromComposer()
        _ = await eventually { self.server.calls("acp_prompt").count == 1 }
        factory.opened[0].push(Wire.delta("Halfway"))
        _ = await eventually { model.liveTurn?.isEmpty == false }

        factory.opened[0].drop("The network connection was lost.")

        let recovered = await eventually {
            model.liveTurn?.snapshotAsMessageTurn().blocks.contains(.text("Halfway through the migration")) == true
        }
        XCTAssertTrue(recovered, "the reconnect's snapshot carries what streamed meanwhile")
        XCTAssertEqual(factory.opened.count, 2)
        XCTAssertEqual(server.calls("acp_prompt").count, 1, "never sent again")
        XCTAssertTrue(model.isInFlight)
        XCTAssertNil(model.notice)
    }

    // MARK: - Ready before the message is sent

    func testOpeningASessionWithNoLiveAgentOpensItAhead() async {
        server.on("get_folder_conversation") { _ in .body(Fixtures.detail()) }
        server.on("acp_preconnect") { _ in .body(#"{"status": "opening", "connection_id": "conn-9"}"#) }
        let model = makeModel(StreamFactory([]))
        await model.load()

        let asked = await eventually { self.server.calls("acp_preconnect").count == 1 }
        XCTAssertTrue(asked)
        let call = server.calls("acp_preconnect")[0]
        XCTAssertEqual(call.body["sessionId"] as? String, "ext-7")
        XCTAssertNotNil(call.body["agentType"])
        XCTAssertTrue(server.calls("acp_connect").isEmpty, "nothing claimed by just opening it")
    }

    func testNotOpenedAheadWhenTheAgentIsAlreadyConnectedOrNothingKeepsTheSocket() async {
        let factory = StreamFactory([.attach(Fixtures.snapshot(status: "connected"))])
        _ = await openConnectedIdleSession(factory)
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(server.calls("acp_preconnect").isEmpty)

        let other = MockCodegServer()
        other.on("get_folder_conversation") { _ in .body(Fixtures.detail()) }
        let plain = SessionDetailViewModel(client: other.client, conversationID: Fixtures.conversationID,
                                           makeEventStream: { _ in StreamFactory([]).make() })
        models.append(plain)
        await plain.load()
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(other.calls("acp_preconnect").isEmpty)
    }

    func testAPreconnectOutcomeDecodes() throws {
        func decode(_ json: String) throws -> PreconnectOutcome {
            try CodegJSON.decoder.decode(PreconnectOutcome.self, from: Data(json.utf8))
        }
        XCTAssertEqual(try decode(#"{"status": "opening", "connection_id": "c1"}"#), .opening(connectionId: "c1"))
        XCTAssertEqual(try decode(#"{"status": "already_open", "connection_id": "c2"}"#),
                       .alreadyOpen(connectionId: "c2"))
        XCTAssertEqual(try decode(#"{"status": "busy"}"#), .busy)
        XCTAssertEqual(try decode(#"{"status": "disabled"}"#), .disabled)
        XCTAssertEqual(try decode(#"{"status": "something_new"}"#), .skipped)
    }

    func testAServerWithoutPreconnectIsLeftAlone() async throws {
        server.on("acp_preconnect") { _ in .status(404, #"{"message": "Not Found"}"#) }
        let outcome = try await server.client.preconnect(agentType: .claudeCode, workingDir: "/w", sessionId: "s")
        XCTAssertEqual(outcome, .skipped)
    }

    func testFocusingTheMessageBarConnectsAndAttachesBeforeTheSend() async {
        server.on("get_folder_conversation") { _ in .body(Fixtures.detail()) }
        server.on("acp_connect") { _ in .body(#""conn-1""#) }
        let factory = StreamFactory([.attach(Fixtures.snapshot(status: "connected"))])
        let model = makeModel(factory)
        await model.load()
        XCTAssertTrue(factory.opened.isEmpty, "no live connection on open")

        model.composerFocused()
        let ready = await eventually { model.socketReadyForSend }
        XCTAssertTrue(ready, "connected and attached while the message is written")
        XCTAssertEqual(server.calls("acp_connect").count, 1)

        model.draft = "Run the tests"
        model.sendFromComposer()
        let prompted = await eventually { self.server.calls("acp_prompt").count == 1 }
        XCTAssertTrue(prompted)
        XCTAssertEqual(server.calls("acp_connect").count, 1, "the send used the focus's connect")
        XCTAssertEqual(factory.opened.count, 1)
        XCTAssertEqual(model.warmSocketSends, 1)
    }

    func testASendRacingTheFocusConnectJoinsItInsteadOfConnectingTwice() async {
        let gate = ReplyGate()
        server.on("get_folder_conversation") { _ in .body(Fixtures.detail()) }
        server.on("acp_connect") { _ in .held(gate, .body(#""conn-1""#)) }
        let factory = StreamFactory([], fallback: .attach(Fixtures.snapshot(status: "connected")))
        let model = makeModel(factory)
        await model.load()

        model.composerFocused()
        let connecting = await eventually { self.server.calls("acp_connect").count == 1 }
        XCTAssertTrue(connecting)
        model.draft = "Run the tests"
        model.sendFromComposer()
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(server.calls("acp_connect").count, 1, "the send waits for the same connect")
        XCTAssertTrue(server.calls("acp_prompt").isEmpty)

        gate.open()
        let prompted = await eventually { self.server.calls("acp_prompt").count == 1 }
        XCTAssertTrue(prompted)
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(server.calls("acp_connect").count, 1)
        XCTAssertEqual(server.calls("acp_prompt").count, 1, "sent once")
        XCTAssertEqual(promptTexts(), ["Run the tests"])
    }

    func testFocusDoesNothingWithoutAKeptSocket() async {
        server.on("get_folder_conversation") { _ in .body(Fixtures.detail()) }
        let model = makeModel(StreamFactory([]), warm: false)
        await model.load()
        model.composerFocused()
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(server.calls("acp_connect").isEmpty)
    }
}
