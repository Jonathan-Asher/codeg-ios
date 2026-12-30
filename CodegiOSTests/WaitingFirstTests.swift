import XCTest
@testable import Codeg

/// Opening a session that waits for the user (a tap on its notification): the
/// request shows, and can be answered, before the transcript and the running
/// turn are in. The attach then has the last word.
@MainActor
final class WaitingFirstTests: XCTestCase {
    private var server: MockCodegServer!
    private var models: [SessionDetailViewModel] = []

    override func setUp() async throws {
        server = MockCodegServer()
        OutboxStore.rootOverride = FileManager.default.temporaryDirectory
            .appendingPathComponent("outbox-\(UUID().uuidString)", isDirectory: true)
        AttentionStore.shared.set(nil, for: Fixtures.conversationID)
        server.on("acp_find_connection_for_conversation") { _ in .body(Fixtures.connectionInfo) }
    }

    override func tearDown() async throws {
        models.forEach { $0.teardown() }
        models = []
        server = nil
        AttentionStore.shared.set(nil, for: Fixtures.conversationID)
        if let root = OutboxStore.rootOverride { try? FileManager.default.removeItem(at: root) }
        OutboxStore.rootOverride = nil
    }

    private func makeModel(_ factory: StreamFactory) -> SessionDetailViewModel {
        let model = SessionDetailViewModel(client: server.client, conversationID: Fixtures.conversationID,
                                           makeEventStream: { _ in factory.make() })
        models.append(model)
        return model
    }

    private static let permission = """
    "pending_permission": {"request_id": "perm-1", "tool_call": {"toolCallId": "t1", "title": "npm install", \
    "kind": "execute", "rawInput": {"command": "npm install"}}, "options": [\
    {"option_id": "allow", "name": "Allow", "kind": "allow_once"}, \
    {"option_id": "reject", "name": "Reject", "kind": "reject_once"}]}
    """

    private static let question = """
    "pending_question": {"question_id": "set-1", "questions": [{"id": "q1", "question": "Water the garden?", \
    "header": "Garden", "multi_select": false, "options": [{"label": "Yes", "description": ""}, \
    {"label": "No", "description": ""}]}]}
    """

    /// A prompting session's snapshot with this waiting (nil: nothing).
    private static func snapshotJSON(_ waiting: String?) -> String {
        let plain = Fixtures.snapshotJSON(status: "prompting", liveText: "Installing")
        guard let waiting else { return plain }
        return String(plain.dropLast()) + ", " + waiting + "}"
    }

    private static func snapshot(_ waiting: String?) throws -> LiveSessionSnapshot {
        try CodegJSON.decoder.decode(LiveSessionSnapshot.self, from: Data(snapshotJSON(waiting).utf8))
    }

    /// Open the session with its transcript held back until the gate opens.
    private func open(_ factory: StreamFactory) -> (SessionDetailViewModel, ReplyGate, Task<Void, Never>) {
        let gate = ReplyGate()
        server.on("get_folder_conversation") { _ in .held(gate, .body(Fixtures.detail(status: "in_progress"))) }
        let model = makeModel(factory)
        return (model, gate, Task { await model.load() })
    }

    func testAPermissionShowsAndIsAnsweredBeforeTheTranscriptIsIn() async throws {
        server.on("acp_get_session_snapshot_by_conversation") { _ in .body(Self.snapshotJSON(Self.permission)) }
        server.on("acp_respond_permission") { _ in .body("null") }
        // The running turn's snapshot was made before the answer.
        let factory = StreamFactory([.attach(try Self.snapshot(Self.permission))])
        let (model, gate, load) = open(factory)

        let shown = await eventually { model.pendingPermission != nil }
        XCTAssertTrue(shown)
        XCTAssertEqual(model.phase, .loading, "nothing else is in yet")
        XCTAssertTrue(factory.opened.isEmpty)
        XCTAssertEqual(model.pendingPermission?.options.map(\.optionId), ["allow", "reject"])
        let asked = try XCTUnwrap(server.calls("acp_get_session_snapshot_by_conversation").first)
        XCTAssertEqual(asked.body["conversationId"] as? Int, Fixtures.conversationID)
        XCTAssertEqual(asked.body["omitLive"] as? Bool, true, "without the running reply")

        let answered = await model.respondPermission(optionId: "allow")
        XCTAssertTrue(answered)
        let answer = try XCTUnwrap(server.calls("acp_respond_permission").first)
        XCTAssertEqual(answer.body["connectionId"] as? String, "conn-1")
        XCTAssertEqual(answer.body["requestId"] as? String, "perm-1")
        XCTAssertEqual(answer.body["optionId"] as? String, "allow")
        XCTAssertNil(model.pendingPermission)

        gate.open()
        await load.value
        let attached = await eventually { model.liveTurn != nil }
        XCTAssertTrue(attached)
        XCTAssertNil(model.pendingPermission, "an older snapshot doesn't bring it back")
    }

    func testAQuestionShowsFirstToo() async throws {
        server.on("acp_get_session_snapshot_by_conversation") { _ in .body(Self.snapshotJSON(Self.question)) }
        server.on("acp_answer_question") { _ in .body("null") }
        let (model, gate, load) = open(StreamFactory([.attach(try Self.snapshot(nil))]))
        let shown = await eventually { model.pendingQuestion != nil }
        XCTAssertTrue(shown)
        XCTAssertEqual(model.phase, .loading)
        let answered = await model.answerQuestion(
            QuestionAnswer(answers: [QuestionAnswerItem(questionId: "q1", labels: ["No"])], declined: false))
        XCTAssertTrue(answered)
        XCTAssertEqual(server.calls("acp_answer_question").first?.body["questionId"] as? String, "set-1")
        XCTAssertEqual(server.calls("acp_answer_question").first?.body["connectionId"] as? String, "conn-1")
        gate.open()
        await load.value
    }

    func testTheAttachTakesAwayWhatWasAnsweredMeanwhile() async throws {
        server.on("acp_get_session_snapshot_by_conversation") { _ in .body(Self.snapshotJSON(Self.permission)) }
        let (model, gate, load) = open(StreamFactory([.attach(try Self.snapshot(nil))]))
        let shown = await eventually { model.pendingPermission != nil }
        XCTAssertTrue(shown)
        gate.open()
        await load.value
        let gone = await eventually { model.liveTurn != nil && model.pendingPermission == nil }
        XCTAssertTrue(gone)
    }

    func testTheAttachKeepsWhatStillWaits() async throws {
        server.on("acp_get_session_snapshot_by_conversation") { _ in .body(Self.snapshotJSON(Self.permission)) }
        let (model, gate, load) = open(StreamFactory([.attach(try Self.snapshot(Self.permission))]))
        let shown = await eventually { model.pendingPermission != nil }
        XCTAssertTrue(shown)
        gate.open()
        await load.value
        let attached = await eventually { model.liveTurn != nil }
        XCTAssertTrue(attached)
        XCTAssertEqual(model.pendingPermission?.requestId, "perm-1")
    }

    func testAnAnswerOnTheDesktopTakesTheEarlyCardAway() async throws {
        server.on("acp_get_session_snapshot_by_conversation") { _ in .body(Self.snapshotJSON(Self.permission)) }
        let factory = StreamFactory([])
        let gate = ReplyGate()
        server.on("get_folder_conversation") { _ in .held(gate, .body(Fixtures.detail(status: "in_progress"))) }
        let model = makeModel(factory)
        model.earlyWaitRecheck = .milliseconds(40)
        let load = Task { await model.load() }
        let shown = await eventually { model.pendingPermission != nil }
        XCTAssertTrue(shown)
        server.on("acp_get_session_snapshot_by_conversation") { _ in .body(Self.snapshotJSON(nil)) }
        let gone = await eventually { model.pendingPermission == nil }
        XCTAssertTrue(gone)
        XCTAssertEqual(model.phase, .loading)
        gate.open()
        await load.value
    }

    func testItAsksAgainAfterABrokenRequest() async throws {
        var tries = 0
        server.on("acp_get_session_snapshot_by_conversation") { _ in
            tries += 1
            return tries == 1 ? .fail(.networkConnectionLost) : .body(Self.snapshotJSON(Self.permission))
        }
        let (model, gate, load) = open(StreamFactory([.attach(try Self.snapshot(Self.permission))]))
        let shown = await eventually { model.pendingPermission != nil }
        XCTAssertTrue(shown)
        XCTAssertEqual(model.phase, .loading)
        gate.open()
        await load.value
    }

    /// The other reads of a running session leave its reply out as well.
    func testTheOtherSnapshotReadsAreSmall() async throws {
        server.on("acp_get_session_snapshot") { _ in .body(Fixtures.snapshotJSON(status: "connected")) }
        _ = try await server.client.liveSessionSnapshot(connectionId: "conn-1")
        _ = try? await server.client.connectionSnapshot(connectionId: "conn-1")
        _ = try? await server.client.sessionSnapshot(conversationId: 7)
        let calls = server.calls("acp_get_session_snapshot") + server.calls("acp_get_session_snapshot_by_conversation")
        XCTAssertEqual(calls.count, 3)
        XCTAssertTrue(calls.allSatisfy { $0.body["omitLive"] as? Bool == true })
    }
}
