import XCTest
@testable import Codeg

/// "Rename…" in a session row's long-press menu: the alert starts from the
/// name the session has; the new one shows at once in the lists and on the
/// session's own screen and goes to the server; a refusal puts the old one
/// back with an alert; an empty or unchanged name does nothing.
@MainActor
final class SessionRenameTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite = ""
    private let boxID = UUID()

    override func setUp() async throws {
        suite = "session-rename-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        AttentionStore.shared.clear()
    }

    private func summaryJSON(_ id: Int, title: String) -> String {
        let updated = TranscriptTime.string(date: Date().addingTimeInterval(-3600))
        return """
        {"id": \(id), "folder_id": 1, "title": "\(title)", "agent_type": "claude_code", "status": "completed",
         "message_count": 4, "created_at": "2026-12-01T08:00:00Z", "updated_at": "\(updated)", "turn_state": null}
        """
    }

    /// Sessions 10 "Plans" and 11 "Invoices"; the app's lists and the screen
    /// of session 10 loaded.
    private func loaded(_ box: MockCodegServer) async throws
        -> (app: AppModel, list: SessionListViewModel, screen: SessionDetailViewModel, row: ConversationSummary) {
        let rows = "[" + summaryJSON(10, title: "Plans") + "," + summaryJSON(11, title: "Invoices") + "]"
        box.on("list_all_conversations") { _ in .body(rows) }
        box.on("list_all_folder_details") { _ in .body("[]") }
        box.on("list_open_folder_details") { _ in .body("[]") }
        box.on("list_folder_groups") { _ in .body("[]") }
        box.on("list_conversation_attention") { _ in .body("[]") }
        let profile = ServerProfile(id: boxID, name: "Box", urlString: "http://\(box.host)")
        defaults.set(try JSONEncoder().encode([profile]), forKey: ServerStore.storageKey)
        let store = ServerStore(defaults: defaults)
        store.clientFactory = { _ in box.client }
        let app = AppModel(serverStore: store, defaults: defaults, transcriptCache: nil)
        app.setLayout(compact: true, initial: true)
        let list = try XCTUnwrap(app.spaces.listModel(for: profile))
        await list.reload(client: box.client)
        await app.activity.refresh(client: box.client)
        let row = try XCTUnwrap(list.conversations.first { $0.id == 10 })
        let screen = app.sessions.model(server: profile, client: box.client, conversationID: 10)
        screen.prime(summary: row)
        return (app, list, screen, row)
    }

    private func titles(_ loaded: (app: AppModel, list: SessionListViewModel, screen: SessionDetailViewModel,
                                   row: ConversationSummary)) -> [String?] {
        [loaded.list.conversations.first { $0.id == 10 }?.title,
         loaded.app.activity.conversations.first { $0.id == 10 }?.title,
         loaded.screen.summary?.title]
    }

    func testTheNewNameShowsEverywhereAtOnceAndGoesToTheServer() async throws {
        let box = MockCodegServer()
        let gate = ReplyGate()
        box.on("update_conversation_title") { _ in .held(gate, .body("null")) }
        let it = try await loaded(box)
        XCTAssertEqual(titles(it), ["Plans", "Plans", "Plans"])

        it.app.actions.requestRename(it.row)
        XCTAssertEqual(it.app.actions.renameText, "Plans", "the field starts with the name it has")
        let request = try XCTUnwrap(it.app.actions.renameRequest)
        XCTAssertEqual(request.conversation.id, 10)
        XCTAssertEqual(request.serverID, boxID)

        it.app.actions.rename(request, to: "  Holiday plans \n")
        XCTAssertEqual(titles(it), ["Holiday plans", "Holiday plans", "Holiday plans"], "before the server answers")
        XCTAssertEqual(it.list.conversations.first { $0.id == 11 }?.title, "Invoices")
        gate.open()
        let told = await eventually { !box.calls("update_conversation_title").isEmpty }
        XCTAssertTrue(told)
        let call = try XCTUnwrap(box.calls("update_conversation_title").first)
        XCTAssertEqual(call.body["conversationId"] as? Int, 10)
        XCTAssertEqual(call.body["title"] as? String, "Holiday plans")
        XCTAssertNil(it.app.actions.alert)
    }

    func testARefusedNameIsPutBackAndSaysWhy() async throws {
        let box = MockCodegServer()
        box.on("update_conversation_title") { _ in .status(500, #"{"code": "internal", "message": "database is locked"}"#) }
        let it = try await loaded(box)
        it.app.actions.requestRename(it.row)
        it.app.actions.rename(try XCTUnwrap(it.app.actions.renameRequest), to: "Holiday plans")
        let alerted = await eventually { it.app.actions.alert != nil }
        XCTAssertTrue(alerted)
        XCTAssertEqual(it.app.actions.alert?.title, String(localized: "Couldn’t Rename the Session"))
        XCTAssertEqual(titles(it), ["Plans", "Plans", "Plans"])
    }

    func testTheSearchResultsOnScreenShowTheNewName() async throws {
        let box = MockCodegServer()
        box.on("update_conversation_title") { _ in .body("null") }
        let it = try await loaded(box)
        let profile = try XCTUnwrap(it.app.serverStore.servers.first)
        let other = UUID()
        func part(_ server: UUID) -> ServerSearchPart {
            var part = ServerSearchPart(server: server, serverName: "Box", messages: nil)
            part.titles = .found([it.row])
            return part
        }
        it.app.search.show([part(profile.id), part(other)], term: "plans", targets: [])
        it.app.actions.requestRename(it.row)
        it.app.actions.rename(try XCTUnwrap(it.app.actions.renameRequest), to: "Holiday plans")
        let shown = it.app.search.results(selectedServerID: profile.id).sessions
        XCTAssertEqual(shown.first { $0.server == profile.id }?.conversation.title, "Holiday plans")
        XCTAssertEqual(shown.first { $0.server == other }?.conversation.title, "Plans",
                       "the same number on another server is another session")
    }

    func testAnEmptyOrUnchangedNameChangesNothing() async throws {
        let box = MockCodegServer()
        box.on("update_conversation_title") { _ in .body("null") }
        let it = try await loaded(box)
        it.app.actions.requestRename(it.row)
        let request = try XCTUnwrap(it.app.actions.renameRequest)
        it.app.actions.rename(request, to: "   ")
        it.app.actions.rename(request, to: " Plans ")
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(titles(it), ["Plans", "Plans", "Plans"])
        XCTAssertTrue(box.calls("update_conversation_title").isEmpty)
    }
}
