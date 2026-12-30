import XCTest
@testable import Codeg

/// Archiving one session (codeg `feat/session-archive`): `archived_at`
/// decodes, and its presence (even as null) is what offers Archive Session;
/// an archived session leaves the normal lists for the folded "Archived"
/// rows and stays findable; the long-press archive shows at once (clearing
/// the pin and closing its tabs in every space, as the server does), tells
/// the server, and is put back with an alert when refused.
@MainActor
final class SessionArchiveTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite = ""
    private let boxID = UUID()
    private let macID = UUID()

    override func setUp() async throws {
        suite = "session-archive-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        AttentionStore.shared.clear()
    }

    // MARK: - Fixtures

    /// `archived`: nil leaves the key out (an older server), "null" sends it
    /// empty, else the time.
    private func summaryJSON(_ id: Int, folder: Int = 1, hoursAgo: Double = 1, archived: String? = "null",
                             pinned: Bool = false, running: Bool = false) -> String {
        let updated = TranscriptTime.string(date: Date().addingTimeInterval(-hoursAgo * 3600))
        var json = """
        {"id": \(id), "folder_id": \(folder), "title": "Session \(id)", "agent_type": "claude_code",
         "status": "\(running ? "in_progress" : "completed")", "message_count": 4,
         "created_at": "2026-12-01T08:00:00Z", "updated_at": "\(updated)",
         "turn_state": \(running ? "\"running\"" : "null")
        """
        if let archived { json += #", "archived_at": \#(archived == "null" ? "null" : "\"\(archived)\"")"# }
        if pinned { json += #", "pinned_at": "2026-12-02T08:00:00Z""# }
        return json + "}"
    }

    private func folderJSON(_ id: Int) -> String {
        """
        {"id": \(id), "name": "f\(id)", "path": "/p/\(id)", "git_branch": null, "default_agent_type": null,
         "last_opened_at": "2026-12-01T08:00:00Z", "sort_order": \(id), "color": "inherit", "parent_id": null,
         "kind": "regular", "group_id": null, "archived": false}
        """
    }

    private func tabJSON(_ conversation: Int, position: Int) -> String {
        """
        {"id": \(1000 + conversation), "folder_id": 1, "conversation_id": \(conversation), "agent_type": "claude_code",
         "position": \(position), "is_active": false, "is_pinned": true, "is_anchored": false}
        """
    }

    /// Folders 1 and 2. Sessions 10 (pinned), 11, 12 (archived), 13 in folder
    /// 1; 20, 21 (archived) in folder 2; 30 (archived, running) in folder 1.
    /// Spaces Work (5: 10, 11) and Default (1: 13).
    private func server(archive: Bool = true) -> MockCodegServer {
        let server = MockCodegServer()
        let folders = "[" + folderJSON(1) + "," + folderJSON(2) + "]"
        server.on("list_all_folder_details") { _ in .body(folders) }
        server.on("list_open_folder_details") { _ in .body(folders) }
        server.on("list_folder_groups") { _ in .body("[]") }
        server.on("list_conversation_attention") { _ in .body("[]") }
        let flag: (String) -> String? = { archive ? $0 : nil }
        let sessions = [
            summaryJSON(10, archived: flag("null"), pinned: true),
            summaryJSON(11, hoursAgo: 2, archived: flag("null")),
            summaryJSON(12, hoursAgo: 3, archived: flag("2026-12-10T08:00:00Z")),
            summaryJSON(13, hoursAgo: 4, archived: flag("null")),
            summaryJSON(20, folder: 2, archived: flag("null")),
            summaryJSON(21, folder: 2, hoursAgo: 30, archived: flag("2026-12-11T08:00:00Z")),
            summaryJSON(30, hoursAgo: 0.1, archived: flag("2026-12-12T08:00:00Z"), running: true),
        ]
        server.on("list_all_conversations") { _ in .body("[" + sessions.joined(separator: ",") + "]") }
        server.on("list_spaces") { _ in
            .body(#"""
            [{"id": 5, "name": "Work", "color": "blue", "icon": null, "sortOrder": 0, "isDefault": false, "tabsVersion": 3},
             {"id": 1, "name": "Default", "color": null, "icon": null, "sortOrder": 1, "isDefault": true, "tabsVersion": 9}]
            """#)
        }
        server.on("list_space_tabs") { call in
            if call.body["spaceId"] as? Int == 5 {
                return .body(#"{"version": 3, "tabs": [\#(self.tabJSON(10, position: 0)), \#(self.tabJSON(11, position: 1))]}"#)
            }
            return .body(#"{"version": 9, "tabs": [\#(self.tabJSON(13, position: 0))]}"#)
        }
        return server
    }

    private func makeApp(box: MockCodegServer) -> AppModel {
        let mac = MockCodegServer()
        let servers = [ServerProfile(id: boxID, name: "Box", urlString: "http://\(box.host)"),
                       ServerProfile(id: macID, name: "Mac", urlString: "http://\(mac.host)")]
        defaults.set(try? JSONEncoder().encode(servers), forKey: ServerStore.storageKey)
        defaults.set(boxID.uuidString, forKey: "codeg.lastSelectedServerID")
        let store = ServerStore(defaults: defaults)
        store.clientFactory = { profile in profile.id == self.boxID ? box.client : mac.client }
        let app = AppModel(serverStore: store, defaults: defaults, transcriptCache: nil)
        app.setLayout(compact: true, initial: true)
        return app
    }

    private func decode(_ json: String) throws -> ConversationSummary {
        try CodegJSON.decoder.decode(ConversationSummary.self, from: Data(json.utf8))
    }

    // MARK: - Decoding and gating

    func testArchivedAtDecodesAndItsPresenceOffersTheArchive() throws {
        let archived = try decode(summaryJSON(1, archived: "2026-12-10T08:00:00Z"))
        XCTAssertTrue(archived.isArchived)
        XCTAssertTrue(archived.archiveReported)

        let live = try decode(summaryJSON(1, archived: "null"))
        XCTAssertFalse(live.isArchived)
        XCTAssertTrue(live.archiveReported, "null still says the server can archive a session")

        let old = try decode(summaryJSON(1, archived: nil))
        XCTAssertFalse(old.isArchived)
        XCTAssertFalse(old.archiveReported, "an older server sends no key: no Archive Session")
    }

    func testTheSavedCopyKeepsTheKey() throws {
        for json in [summaryJSON(1, archived: "null"), summaryJSON(1, archived: "2026-12-10T08:00:00Z"),
                     summaryJSON(1, archived: nil)] {
            let summary = try decode(json)
            let again = try CodegJSON.decoder.decode(ConversationSummary.self,
                                                     from: try CodegJSON.encoder.encode(summary))
            XCTAssertEqual(again.archiveReported, summary.archiveReported)
            XCTAssertEqual(again.isArchived, summary.isArchived)
        }
    }

    func testAListKnowsWhetherItsServerArchivesSessions() async throws {
        let new = SessionListViewModel(client: server().client)
        await new.load()
        XCTAssertTrue(new.sessionArchiveSupported)

        let old = SessionListViewModel(client: server(archive: false).client)
        await old.load()
        XCTAssertFalse(old.sessionArchiveSupported)
        XCTAssertTrue(old.archivedSessions(searchText: "").isEmpty)
    }

    func testTheClientSendsTheArchiveRoute() async throws {
        let box = server()
        box.on("update_conversation_archived") { _ in .body("null") }
        try await box.client.setArchived(conversationId: 11, archived: true)
        let call = try XCTUnwrap(box.calls("update_conversation_archived").first)
        XCTAssertEqual(call.body["conversationId"] as? Int, 11)
        XCTAssertEqual(call.body["archived"] as? Bool, true)
    }

    // MARK: - Lists

    func testArchivedSessionsLeaveTheListsForTheArchivedRows() async throws {
        let model = SessionListViewModel(client: server().client)
        await model.load()

        XCTAssertEqual(model.pinned(searchText: "").map(\.id), [10])
        let groups = model.folderGroups(searchText: "")
        XCTAssertEqual(groups.first { $0.folder.id == 1 }?.conversations.map(\.id), [11, 13])
        XCTAssertEqual(groups.first { $0.folder.id == 2 }?.conversations.map(\.id), [20])
        XCTAssertEqual(Set(model.archivedSessions(searchText: "").map(\.id)), [12, 21, 30])
        XCTAssertEqual(model.archivedSessions(searchText: "Session 21").map(\.id), [21], "search still finds them")

        let folder = SessionGroupContent(group: .folder(1), viewModel: model)
        XCTAssertEqual(folder.conversations.map(\.id), [11, 13])
        XCTAssertEqual(Set(folder.archived.map(\.id)), [12, 30], "the folder's own Archived row")
        let all = SessionGroupContent(group: .archived, viewModel: model)
        XCTAssertEqual(all.conversations.count, 3)
        XCTAssertTrue(SessionGroupContent(group: .pinned, viewModel: model).archived.isEmpty)

        let onlyArchived = Set([10, 11, 13, 20])
        XCTAssertFalse(SessionFolderCards.isEmpty(model, hidden: onlyArchived),
                       "the Archived row still shows when everything else is in a space")
    }

    func testActivityLeavesArchivedSessionsOutButKeepsARunningOne() async throws {
        let activity = ActivityModel()
        await activity.refresh(client: server().client)
        XCTAssertFalse(activity.recent.contains { $0.id == 12 })
        XCTAssertFalse(activity.earlier.contains { $0.id == 21 })
        XCTAssertTrue(activity.running.contains { $0.id == 30 }, "an archived session that runs still shows")
    }

    // MARK: - The long-press archive

    func testArchivingShowsAtOnceClearsThePinClosesItsTabsAndTellsTheServer() async throws {
        let box = server()
        let gate = ReplyGate()
        box.on("update_conversation_archived") { _ in .held(gate, .body("null")) }
        let app = makeApp(box: box)
        await app.spaces.refreshAll()
        let profile = try XCTUnwrap(app.serverStore.servers.first)
        let list = try XCTUnwrap(app.spaces.listModel(for: profile))
        await list.reload(client: box.client)
        let pinned = try XCTUnwrap(list.conversations.first { $0.id == 10 })

        app.actions.setSessionArchived(pinned, true)
        // Before the server answers.
        let shown = try XCTUnwrap(list.conversations.first { $0.id == 10 })
        XCTAssertTrue(shown.isArchived)
        XCTAssertFalse(shown.isPinned, "archiving clears the pin")
        XCTAssertFalse(list.pinned(searchText: "").contains { $0.id == 10 })
        XCTAssertEqual(app.spaces.state(boxID).tabs[5]?.tabs.compactMap(\.conversationId), [11],
                       "its tab leaves the space at once")

        gate.open()
        let told = await eventually { !box.calls("update_conversation_archived").isEmpty }
        XCTAssertTrue(told)
        let call = try XCTUnwrap(box.calls("update_conversation_archived").first)
        XCTAssertEqual(call.body["conversationId"] as? Int, 10)
        XCTAssertEqual(call.body["archived"] as? Bool, true)
        XCTAssertNil(app.actions.alert)
    }

    func testARefusedArchiveIsPutBackWithTheArchiveAlert() async throws {
        let box = server()
        box.on("update_conversation_archived") { _ in .status(500, #"{"code": "internal", "message": "nope"}"#) }
        let app = makeApp(box: box)
        await app.spaces.refreshAll()
        let profile = try XCTUnwrap(app.serverStore.servers.first)
        let list = try XCTUnwrap(app.spaces.listModel(for: profile))
        await list.reload(client: box.client)
        let session = try XCTUnwrap(list.conversations.first { $0.id == 10 })

        app.actions.setSessionArchived(session, true)
        let alerted = await eventually { app.actions.alert != nil }
        XCTAssertTrue(alerted)
        XCTAssertEqual(app.actions.alert?.title, String(localized: "Couldn’t Change the Archive"))
        let back = try XCTUnwrap(list.conversations.first { $0.id == 10 })
        XCTAssertFalse(back.isArchived)
        XCTAssertTrue(back.isPinned, "the pin comes back too")
        XCTAssertEqual(app.spaces.state(boxID).tabs[5]?.tabs.compactMap(\.conversationId), [10, 11])
    }

    func testUnarchivingBringsItBackWithoutReopeningTabs() async throws {
        let box = server()
        box.on("update_conversation_archived") { _ in .body("null") }
        let app = makeApp(box: box)
        await app.spaces.refreshAll()
        let profile = try XCTUnwrap(app.serverStore.servers.first)
        let list = try XCTUnwrap(app.spaces.listModel(for: profile))
        await list.reload(client: box.client)
        let archived = try XCTUnwrap(list.conversations.first { $0.id == 12 })

        app.actions.setSessionArchived(archived, false)
        let folder = list.folderGroups(searchText: "").first { $0.folder.id == 1 }
        XCTAssertEqual(folder?.conversations.contains { $0.id == 12 }, true)
        XCTAssertFalse(list.archivedSessions(searchText: "").contains { $0.id == 12 })
        let told = await eventually { box.calls("update_conversation_archived").first?.body["archived"] as? Bool == false }
        XCTAssertTrue(told)
        XCTAssertEqual(app.spaces.sessionsInAnySpace(boxID), [10, 11, 13], "no tab opens for it")
    }

    func testPinningAnArchivedSessionTakesItOutOfTheArchive() async throws {
        let box = server()
        box.on("update_conversation_pinned") { _ in .body("null") }
        let model = SessionListViewModel(client: box.client)
        await model.load()
        let archived = try XCTUnwrap(model.conversations.first { $0.id == 12 })
        await model.setPinned(archived, pinned: true)
        // A call that failed puts the pin back, and says why here.
        XCTAssertNil(model.error)
        XCTAssertTrue(model.pinned(searchText: "").contains { $0.id == 12 })
        XCTAssertFalse(model.archivedSessions(searchText: "").contains { $0.id == 12 })
    }
}
