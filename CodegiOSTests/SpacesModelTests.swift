import XCTest
@testable import Codeg

/// The Sessions pager's model: every server's spaces and tab sets loaded
/// and kept in step with the server's change events, a server without
/// spaces showing one list page, the page settled on selecting its server,
/// the edits the phone makes (shown at once, put back when refused), and the
/// saved copy that gives the first frame every page.
@MainActor
final class SpacesModelTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite = ""

    override func setUp() async throws {
        suite = "spaces-model-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        AttentionStore.shared.clear()
    }

    private let boxID = UUID()
    private let macID = UUID()

    private func summaryJSON(_ id: Int, folder: Int = 1, running: Bool = false) -> String {
        """
        {"id": \(id), "folder_id": \(folder), "title": "Session \(id)", "agent_type": "claude_code",
         "status": "\(running ? "in_progress" : "completed")", "message_count": 4,
         "created_at": "2026-12-01T08:00:00Z", "updated_at": "2026-12-01T09:00:00Z",
         "turn_state": \(running ? "\"running\"" : "null")}
        """
    }

    private func tabJSON(_ conversation: Int, position: Int, anchored: Bool = false) -> String {
        """
        {"id": \(1000 + conversation), "folder_id": 1, "conversation_id": \(conversation), "agent_type": "claude_code",
         "position": \(position), "is_active": false, "is_pinned": true, "is_anchored": \(anchored)}
        """
    }

    /// A server with spaces Work (5: sessions 10, 11), Home (6: 12) and
    /// Default (1: 13), and sessions 10…15.
    private func spacesServer(attention: String = "[]") -> MockCodegServer {
        let server = MockCodegServer()
        server.on("list_spaces") { _ in
            .body(#"""
            [{"id": 5, "name": "Work", "color": "blue", "icon": "💼", "sortOrder": 0, "isDefault": false, "tabsVersion": 3},
             {"id": 6, "name": "Home", "color": null, "icon": null, "sortOrder": 1, "isDefault": false, "tabsVersion": 1},
             {"id": 1, "name": "Default", "color": null, "icon": null, "sortOrder": 2, "isDefault": true, "tabsVersion": 40}]
            """#)
        }
        server.on("list_space_tabs") { call in
            switch call.body["spaceId"] as? Int {
            case 5: return .body(#"{"version": 3, "tabs": [\#(self.tabJSON(10, position: 0, anchored: true)), \#(self.tabJSON(11, position: 1))]}"#)
            case 6: return .body(#"{"version": 1, "tabs": [\#(self.tabJSON(12, position: 0))]}"#)
            default: return .body(#"{"version": 40, "tabs": [\#(self.tabJSON(13, position: 0))]}"#)
            }
        }
        listRoutes(on: server, attention: attention)
        return server
    }

    private func listRoutes(on server: MockCodegServer, attention: String = "[]") {
        let sessions = (10...15).map { summaryJSON($0, running: $0 == 11) }.joined(separator: ",")
        server.on("list_all_conversations") { _ in .body("[\(sessions)]") }
        server.on("list_open_folder_details") { _ in .body("[]") }
        server.on("list_folder_groups") { _ in .body("[]") }
        server.on("list_conversation_attention") { _ in .body(attention) }
    }

    private func makeApp(box: MockCodegServer, mac: MockCodegServer) -> AppModel {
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

    private func oldServer() -> MockCodegServer {
        let server = MockCodegServer()
        server.on("list_spaces") { _ in
            .status(501, #"{"code": "not_implemented", "message": "API endpoint 'list_spaces' is not available"}"#)
        }
        listRoutes(on: server)
        return server
    }

    // MARK: - Loading

    func testEveryServersSpacesBecomePagesAndAnOldServerKeepsOneList() async throws {
        let app = makeApp(box: spacesServer(), mac: oldServer())
        let spaces = app.spaces
        XCTAssertEqual(spaces.pages.count, 2, "before anything is known: one list page per server")
        await spaces.refreshAll()

        XCTAssertEqual(spaces.pages.map(\.title), ["Work", "Home", "Default", "Mac"])
        XCTAssertTrue(spaces.pages[3].isList)
        XCTAssertEqual(spaces.state(macID).supported, false)
        XCTAssertEqual(spaces.state(boxID).tabs[5]?.version, 3)
        XCTAssertEqual(spaces.state(boxID).tabs[1]?.tabs.first?.conversationId, 13)
    }

    func testARefreshReadsOnlyTheTabSetsWhoseVersionMoved() async throws {
        let box = spacesServer()
        let app = makeApp(box: box, mac: oldServer())
        await app.spaces.refreshAll()
        XCTAssertEqual(box.calls("list_space_tabs").count, 3)
        await app.spaces.refresh(boxID)
        XCTAssertEqual(box.calls("list_space_tabs").count, 3, "no version moved: nothing read again")
    }

    func testAPageListsItsTabsSessionsOnceTheListIsIn() async throws {
        let app = makeApp(box: spacesServer(attention: #"[{"conversation_id": 12, "kind": "permission"}]"#),
                          mac: oldServer())
        let spaces = app.spaces
        await spaces.refreshAll()
        let box = try XCTUnwrap(app.serverStore.servers.first)
        let list = try XCTUnwrap(spaces.listModel(for: box))
        await list.reload(client: try XCTUnwrap(app.serverStore.client(for: box)))

        let work = try XCTUnwrap(spaces.pages.first { $0.space?.id == 5 })
        let content = spaces.content(of: work)
        XCTAssertEqual(content.pinned.map(\.id), [10])
        XCTAssertEqual(content.tabs.map(\.id), [11])
        XCTAssertEqual(spaces.sessionsInAnySpace(boxID), [10, 11, 12, 13])

        let badges = spaces.badges(for: spaces.pages)
        XCTAssertEqual(badges[work.key]?.running, 1)
        let home = try XCTUnwrap(spaces.pages.first { $0.space?.id == 6 })
        XCTAssertEqual(badges[home.key]?.waiting, 1, "session 12 asks for permission")
        let defaultPage = try XCTUnwrap(spaces.pages.first(where: \.isDefault))
        XCTAssertEqual(badges[defaultPage.key]?.waiting, 0)
    }

    func testAnotherServersListKeepsItsAttentionToItself() async throws {
        let mac = spacesServer(attention: #"[{"conversation_id": 14, "kind": "question"}]"#)
        let app = makeApp(box: spacesServer(), mac: mac)
        let macProfile = try XCTUnwrap(app.serverStore.servers.last)
        let list = try XCTUnwrap(app.spaces.listModel(for: macProfile))
        await list.reload(client: mac.client)
        XCTAssertEqual(list.attention[14], "question")
        XCTAssertNil(AttentionStore.shared.kind(for: 14), "the shared store is the selected server's")
        XCTAssertEqual(app.spaces.attention(macID, 14), "question")
    }

    // MARK: - Change events

    func testTheServersEventsKeepSpacesAndTabsInStep() async throws {
        let box = spacesServer()
        let app = makeApp(box: box, mac: oldServer())
        let spaces = app.spaces
        await spaces.refreshAll()
        let url = box.client.baseURL

        spaces.receive(channel: "space-tabs://changed",
                       payload: Data(#"{"spaceId": 5, "version": 4, "origin": "win-a", "tabs": [\#(tabJSON(15, position: 0))]}"#.utf8),
                       from: url)
        XCTAssertEqual(spaces.state(boxID).tabs[5]?.tabs.map(\.conversationId), [15])
        XCTAssertEqual(spaces.state(boxID).spaces.first { $0.id == 5 }?.tabsVersion, 4)

        // An older set arriving late changes nothing.
        spaces.receive(channel: "space-tabs://changed",
                       payload: Data(#"{"spaceId": 5, "version": 3, "origin": "win-b", "tabs": []}"#.utf8), from: url)
        XCTAssertEqual(spaces.state(boxID).tabs[5]?.tabs.map(\.conversationId), [15])

        // The Default space's set comes on `tabs://changed`, without an id.
        spaces.receive(channel: "tabs://changed",
                       payload: Data(#"{"version": 41, "origin": "phone", "tabs": [\#(tabJSON(14, position: 0))]}"#.utf8),
                       from: url)
        XCTAssertEqual(spaces.state(boxID).tabs[1]?.tabs.map(\.conversationId), [14])

        // A space renamed and one deleted.
        spaces.receive(channel: "spaces://changed", payload: Data(#"""
            {"spaces": [{"id": 5, "name": "Office", "color": "red", "icon": null, "sortOrder": 0, "isDefault": false, "tabsVersion": 4},
                        {"id": 1, "name": "Default", "color": null, "icon": null, "sortOrder": 1, "isDefault": true, "tabsVersion": 41}]}
            """#.utf8), from: url)
        XCTAssertEqual(spaces.pages.map(\.title), ["Office", "Default", "Mac"])
        XCTAssertNil(spaces.state(boxID).tabs[6], "a deleted space's tabs are dropped")

        // Another server's address changes nothing here.
        spaces.receive(channel: "tabs://changed", payload: Data(#"{"version": 99, "tabs": []}"#.utf8),
                       from: URL(string: "http://elsewhere.test")!)
        XCTAssertEqual(spaces.state(boxID).tabs[1]?.version, 41)
    }

    func testTheSpaceChannelsComeOffTheSocketWithTheirPayload() {
        for channel in ["spaces://changed", "space-tabs://changed", "tabs://changed"] {
            let frame = #"{"channel": "\#(channel)", "payload": {"version": 1, "tabs": []}}"#
            let routed = EventStream.route(Data(frame.utf8))
            XCTAssertEqual(routed.global?.channel, channel)
            XCTAssertFalse(routed.global?.payload.isEmpty ?? true, channel)
        }
    }

    // MARK: - The page and the selected server

    func testSettlingOnAnotherServersPageSelectsItAndASwitchElsewhereLeadsBack() async throws {
        let app = makeApp(box: spacesServer(), mac: spacesServer())
        let spaces = app.spaces
        await spaces.refreshAll()
        XCTAssertEqual(app.selectedServerID, boxID)

        let macHome = SpacePageKey(server: macID, space: 6)
        spaces.settle(on: macHome)
        XCTAssertEqual(app.selectedServerID, macID, "the page settled on selects its server")
        XCTAssertEqual(spaces.shownKey, macHome)
        XCTAssertEqual(defaults.data(forKey: SpacesModel.currentKeyDefaultsKey).flatMap {
            try? JSONDecoder().decode(SpacePageKey.self, from: $0)
        }, macHome, "remembered on this device")

        // A notification from the box selects it elsewhere: its Default (it
        // was never shown), then the Mac's Home again (shown last).
        app.selectedServerID = boxID
        XCTAssertEqual(spaces.shownKey, SpacePageKey(server: boxID, space: 1))
        XCTAssertEqual(spaces.jumpRequest?.key, SpacePageKey(server: boxID, space: 1))
        app.selectedServerID = macID
        XCTAssertEqual(spaces.shownKey, macHome)
    }

    func testTheRememberedPageComesBackWithTheNextModel() async throws {
        let app = makeApp(box: spacesServer(), mac: oldServer())
        await app.spaces.refreshAll()
        app.spaces.settle(on: SpacePageKey(server: boxID, space: 6))
        let again = SpacesModel(serverStore: app.serverStore, defaults: defaults, cache: nil, listensToEvents: false)
        XCTAssertEqual(again.currentKey, SpacePageKey(server: boxID, space: 6))
    }

    // MARK: - Editing

    func testCreatingASpaceAddsItAndShowsIt() async throws {
        let box = spacesServer()
        box.on("create_space") { _ in
            .body(#"{"id": 9, "name": "Ops", "color": "oklch(0.7 0.18 50)", "icon": "🛠️", "sortOrder": 3, "isDefault": false, "tabsVersion": 0}"#)
        }
        let app = makeApp(box: box, mac: oldServer())
        await app.spaces.refreshAll()
        let made = await app.spaces.createSpace(server: boxID, name: "Ops", color: "oklch(0.7 0.18 50)", icon: "🛠️")
        XCTAssertEqual(made?.id, 9)
        let call = try XCTUnwrap(box.calls("create_space").first)
        XCTAssertEqual(call.body["name"] as? String, "Ops")
        XCTAssertEqual(call.body["color"] as? String, "oklch(0.7 0.18 50)")
        XCTAssertEqual(call.body["icon"] as? String, "🛠️")
        XCTAssertEqual(app.spaces.pages.map(\.title), ["Work", "Home", "Default", "Ops", "Mac"])
        XCTAssertEqual(app.spaces.shownKey, SpacePageKey(server: boxID, space: 9))
    }

    func testARefusedRenameIsPutBackWithAnAlert() async throws {
        let box = spacesServer()
        box.on("update_space") { _ in .status(400, #"{"code": "invalid_input", "message": "Space name cannot be empty"}"#) }
        let app = makeApp(box: box, mac: oldServer())
        await app.spaces.refreshAll()
        let ok = await app.spaces.updateSpace(server: boxID, id: 5, name: "Office", color: nil, icon: nil)
        XCTAssertFalse(ok)
        XCTAssertEqual(app.spaces.state(boxID).spaces.first { $0.id == 5 }?.name, "Work")
        XCTAssertNotNil(app.actions.alert)
        XCTAssertEqual(box.calls("update_space").first?.body["name"] as? String, "Office")
        XCTAssertNil(box.calls("update_space").first?.body["color"], "a field left alone isn't sent")
    }

    func testReorderingShowsTheNewOrderAndTakesTheServersAnswer() async throws {
        let box = spacesServer()
        box.on("reorder_spaces") { _ in
            .body(#"""
            [{"id": 6, "name": "Home", "color": null, "icon": null, "sortOrder": 0, "isDefault": false, "tabsVersion": 1},
             {"id": 5, "name": "Work", "color": "blue", "icon": "💼", "sortOrder": 1, "isDefault": false, "tabsVersion": 3},
             {"id": 1, "name": "Default", "color": null, "icon": null, "sortOrder": 2, "isDefault": true, "tabsVersion": 40}]
            """#)
        }
        let app = makeApp(box: box, mac: oldServer())
        await app.spaces.refreshAll()
        await app.spaces.reorderSpaces(server: boxID, orderedIDs: [6, 5, 1])
        XCTAssertEqual(box.calls("reorder_spaces").first?.body["orderedIds"] as? [Int], [6, 5, 1])
        XCTAssertEqual(app.spaces.pages.prefix(3).map(\.title), ["Home", "Work", "Default"])
    }

    func testDeletingTheShownSpaceGoesToItsServersDefault() async throws {
        let box = spacesServer()
        box.on("delete_space") { _ in .body(#"{"closedTabs": 1}"#) }
        let app = makeApp(box: box, mac: oldServer())
        await app.spaces.refreshAll()
        app.spaces.settle(on: SpacePageKey(server: boxID, space: 6))
        let ok = await app.spaces.deleteSpace(server: boxID, id: 6)
        XCTAssertTrue(ok)
        XCTAssertEqual(box.calls("delete_space").first?.body["id"] as? Int, 6)
        XCTAssertEqual(app.spaces.shownKey, SpacePageKey(server: boxID, space: 1))
        XCTAssertFalse(app.spaces.pages.contains { $0.space?.id == 6 })
    }

    func testMovingASessionShowsAtOnceAndSettlesOnTheServersSets() async throws {
        let box = spacesServer()
        box.on("append_space_tabs") { _ in .body(#"{"version": 2, "tabs": [\#(self.tabJSON(12, position: 0)), \#(self.tabJSON(11, position: 1))]}"#) }
        let gate = ReplyGate()
        box.on("save_space_tabs") { _ in .held(gate, .body(#"{"accepted": true, "version": 4, "tabs": [\#(self.tabJSON(10, position: 0, anchored: true))]}"#)) }
        let app = makeApp(box: box, mac: oldServer())
        await app.spaces.refreshAll()
        let list = try XCTUnwrap(app.spaces.listModel(for: try XCTUnwrap(app.serverStore.servers.first)))
        await list.reload(client: box.client)
        let session = try XCTUnwrap(list.conversations.first { $0.id == 11 })

        let move = Task { await app.spaces.move(session, server: boxID, from: 5, to: 6) }
        let shown = await eventually {
            app.spaces.state(self.boxID).tabs[6]?.tabs.contains { $0.conversationId == 11 } == true
                && app.spaces.state(self.boxID).tabs[5]?.tabs.contains { $0.conversationId == 11 } == false
        }
        XCTAssertTrue(shown, "moved on screen before the server answers")
        gate.open()
        await move.value
        XCTAssertEqual(app.spaces.state(boxID).tabs[5]?.version, 4)
        XCTAssertEqual(app.spaces.state(boxID).tabs[6]?.version, 2)
        XCTAssertNil(app.actions.alert)
    }

    func testARefusedMoveIsPutBack() async throws {
        let box = spacesServer()
        box.on("append_space_tabs") { _ in .status(500, #"{"code": "internal", "message": "database is locked"}"#) }
        let app = makeApp(box: box, mac: oldServer())
        await app.spaces.refreshAll()
        let list = try XCTUnwrap(app.spaces.listModel(for: try XCTUnwrap(app.serverStore.servers.first)))
        await list.reload(client: box.client)
        let session = try XCTUnwrap(list.conversations.first { $0.id == 11 })
        await app.spaces.move(session, server: boxID, from: 5, to: 6)
        XCTAssertEqual(app.spaces.state(boxID).tabs[5]?.tabs.compactMap(\.conversationId), [10, 11])
        XCTAssertEqual(app.spaces.state(boxID).tabs[6]?.tabs.compactMap(\.conversationId), [12])
        XCTAssertNotNil(app.actions.alert)
    }

    // MARK: - Forks

    private func target(_ id: Int) -> ForkTarget {
        ForkTarget(conversationID: id, folderID: 1, agentType: .claudeCode, sessionID: "ext-\(id)", workingDir: "/w/repo")
    }

    private func newFork(_ id: Int = 20, of original: Int) -> ForkOutcome {
        .newConversation(ForkToNewConversationResult(forkedSessionId: "s-\(id)", originalSessionId: "ext-\(original)",
                                                     conversationId: id, folderId: 2, title: "[Fork] Session \(original)"),
                         originalID: original)
    }

    /// Answers an added tab with the space's set and `fork` at its end.
    private func serveAdding(_ fork: Int, to tabs: [String], on server: MockCodegServer) {
        let all = (tabs + [tabJSON(fork, position: tabs.count)]).joined(separator: ", ")
        server.on("append_space_tabs") { _ in .body(#"{"version": 9, "tabs": [\#(all)]}"#) }
    }

    private func added(_ server: MockCodegServer) -> [(space: Int?, conversation: Int?, folder: Int?)] {
        server.calls("append_space_tabs").map { call in
            let tab = (call.body["tabs"] as? [[String: Any]])?.first
            return (call.body["spaceId"] as? Int, tab?["conversation_id"] as? Int, tab?["folder_id"] as? Int)
        }
    }

    func testAForkFromARowJoinsTheSpaceOfItsOriginal() async throws {
        ForkCapabilities.shared.reset()
        defer { ForkCapabilities.shared.reset() }
        let box = spacesServer()
        let missing = #"{"code": "task_execution_failed", "message": "connection not found: "}"#
        box.on("acp_fork") { _ in .status(500, missing) }
        box.on("acp_fork_to_new_conversation") { _ in .status(500, missing) }
        box.on("acp_fork_conversation") { call in
            (call.body["conversationId"] as? Int) == 0
                ? .status(500, #"{"code": "task_execution_failed", "message": "Conversation not found: 0"}"#)
                : .body(#"{"forkedSessionId": "s-20", "originalSessionId": "ext-11", "conversationId": 20, "folderId": 2, "title": "[Fork] Session 11"}"#)
        }
        serveAdding(20, to: [tabJSON(10, position: 0, anchored: true), tabJSON(11, position: 1)], on: box)
        let app = makeApp(box: box, mac: oldServer())
        await app.spaces.refreshAll()
        let list = try XCTUnwrap(app.spaces.listModel(for: try XCTUnwrap(app.serverStore.servers.first)))
        await list.reload(client: box.client)

        app.actions.fork(try XCTUnwrap(list.conversations.first { $0.id == 11 }))
        let joined = await eventually { app.spaces.state(self.boxID).tabs[5]?.version == 9 }
        XCTAssertTrue(joined, "the fork is in Work, where session 11 is")
        XCTAssertEqual(app.spaces.state(boxID).tabs[5]?.tabs.compactMap(\.conversationId), [10, 11, 20])
        let calls = added(box)
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(calls.first?.space, 5)
        XCTAssertEqual(calls.first?.conversation, 20)
        XCTAssertEqual(calls.first?.folder, 2, "the fork's own folder")
        XCTAssertNil(app.actions.alert)
    }

    func testAnInPlaceForkAddsTheKeptOriginalBesideTheFork() async throws {
        let box = spacesServer()
        serveAdding(21, to: [tabJSON(12, position: 0)], on: box)
        let app = makeApp(box: box, mac: oldServer())
        let outcome = ForkOutcome.inPlace(
            ForkResult(forkedSessionId: "s-2", originalSessionId: "ext-12", siblingConversationId: 21), conversationID: 12)
        // Nothing read yet (the session was opened from a notification).
        await app.spaces.addFork(outcome, of: target(12), client: box.client)
        XCTAssertEqual(added(box).first?.space, 6, "Home holds session 12, which is the fork now")
        XCTAssertEqual(added(box).first?.conversation, 21)
        XCTAssertEqual(app.spaces.state(boxID).tabs[6]?.tabs.compactMap(\.conversationId), [12, 21])
    }

    func testAForkOfASessionInTwoSpacesJoinsTheOneOnScreen() async throws {
        let box = spacesServer()
        box.on("list_space_tabs") { call in
            let id = call.body["spaceId"] as? Int
            return .body(#"{"version": \#(id == 5 ? 3 : id == 6 ? 1 : 40), "tabs": [\#(id == 1 ? "" : self.tabJSON(10, position: 0))]}"#)
        }
        serveAdding(20, to: [tabJSON(10, position: 0)], on: box)
        let app = makeApp(box: box, mac: oldServer())
        await app.spaces.refreshAll()
        app.spaces.settle(on: SpacePageKey(server: boxID, space: 6))
        await app.spaces.addFork(newFork(of: 10), of: target(10), client: box.client)
        app.spaces.settle(on: SpacePageKey(server: boxID, space: 1))
        await app.spaces.addFork(newFork(of: 10), of: target(10), client: box.client)
        XCTAssertEqual(added(box).map { $0.space }, [6, 5], "the page shown, else the first space holding it")
    }

    func testAForkOfASessionInNoSpaceStaysInNone() async throws {
        let box = spacesServer()
        let app = makeApp(box: box, mac: oldServer())
        await app.spaces.refreshAll()
        await app.spaces.addFork(newFork(of: 14), of: target(14), client: box.client)
        XCTAssertTrue(added(box).isEmpty)
        XCTAssertNil(app.actions.alert)
    }

    func testAForkTheSpaceRefusesIsTakenOutAgainAndSaysWhy() async throws {
        let box = spacesServer()
        box.on("append_space_tabs") { _ in .status(500, #"{"code": "internal", "message": "database is locked"}"#) }
        let app = makeApp(box: box, mac: oldServer())
        await app.spaces.refreshAll()
        await app.spaces.addFork(newFork(of: 11), of: target(11), client: box.client)
        XCTAssertEqual(app.spaces.state(boxID).tabs[5]?.tabs.compactMap(\.conversationId), [10, 11])
        XCTAssertNotNil(app.actions.alert)
    }

    func testTheLongPressOffersMoveAndRemoveInASpaceAndAddForASessionInNone() async throws {
        let app = makeApp(box: spacesServer(), mac: oldServer())
        await app.spaces.refreshAll()
        let list = try XCTUnwrap(app.spaces.listModel(for: try XCTUnwrap(app.serverStore.servers.first)))
        await list.reload(client: try XCTUnwrap(app.serverStore.client(for: app.serverStore.servers[0])))
        let session = try XCTUnwrap(list.conversations.first)
        let work = try XCTUnwrap(app.spaces.pages.first { $0.space?.id == 5 })
        let inTabs = try XCTUnwrap(app.spaces.rowMenu(for: session, on: work, inTabs: true))
        XCTAssertNotNil(inTabs.move)
        XCTAssertNotNil(inTabs.remove)
        XCTAssertNil(inTabs.add)
        XCTAssertEqual(inTabs.spaceName, "Work")
        inTabs.move?()
        XCTAssertEqual(app.spaces.picker?.mode, .move(from: 5))

        let defaultPage = try XCTUnwrap(app.spaces.pages.first(where: \.isDefault))
        let inNone = try XCTUnwrap(app.spaces.rowMenu(for: session, on: defaultPage, inTabs: false))
        XCTAssertNotNil(inNone.add)
        XCTAssertNil(inNone.move)
        XCTAssertNil(inNone.remove)
        let macList = try XCTUnwrap(app.spaces.pages.last)
        XCTAssertNil(app.spaces.rowMenu(for: session, on: macList, inTabs: false), "no spaces on that server")
    }

    // MARK: - The saved copy

    func testTheSavedCopyGivesTheNextStartEveryPage() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("spaces-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let cache = SpacesCache(root: root, files: ProtectedFiles())
        let box = spacesServer()
        let mac = oldServer()
        let app = makeApp(box: box, mac: mac)
        let model = SpacesModel(serverStore: app.serverStore, defaults: defaults, cache: cache, listensToEvents: false)
        await model.refreshAll()
        cache.flush()

        let next = SpacesModel(serverStore: app.serverStore, defaults: defaults, cache: cache, listensToEvents: false)
        XCTAssertEqual(next.pages.map(\.title), ["Work", "Home", "Default", "Mac"], "every page in the first frame")
        XCTAssertEqual(next.state(boxID).tabs[5]?.tabs.map(\.conversationId), [10, 11])
        XCTAssertTrue(next.state(boxID).fromSavedCopy)
        XCTAssertEqual(next.state(macID).supported, false)
    }

    // MARK: - Sheets

    /// One sheet at a time from the pager: the space list while it shows
    /// (its editor goes over it), else the editor, else the space picker;
    /// dismissing clears what was showing.
    func testThePagerPresentsOneSheetAtATime() async throws {
        let app = makeApp(box: spacesServer(), mac: oldServer())
        let spaces = app.spaces
        await spaces.refreshAll()
        XCTAssertNil(spaces.pagerSheet)

        spaces.listPresented = true
        spaces.editor = SpaceEditorRequest(server: boxID, space: nil)
        guard case .list = spaces.pagerSheet else { return XCTFail("the list stays, the editor goes over it") }
        spaces.pagerSheet = nil
        XCTAssertFalse(spaces.listPresented)
        XCTAssertNil(spaces.editor, "closing the list closes its editor")

        spaces.editor = SpaceEditorRequest(server: boxID, space: nil)
        guard case .editor = spaces.pagerSheet else { return XCTFail("the editor on its own") }
        spaces.pagerSheet = nil
        XCTAssertNil(spaces.editor)

        let list = try XCTUnwrap(spaces.listModel(for: try XCTUnwrap(app.serverStore.servers.first)))
        await list.reload(client: try XCTUnwrap(app.serverStore.client(for: app.serverStore.servers[0])))
        let session = try XCTUnwrap(list.conversations.first)
        spaces.picker = SpacePickerRequest(server: boxID, conversation: session, mode: .add)
        guard case .picker = spaces.pagerSheet else { return XCTFail("the picker") }
        spaces.pagerSheet = nil
        XCTAssertNil(spaces.picker)
    }
}
