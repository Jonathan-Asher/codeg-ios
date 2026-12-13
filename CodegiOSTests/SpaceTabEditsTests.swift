import XCTest
@testable import Codeg

/// The phone's changes to a space's tabs, against an in-process server:
/// removing is a compare-and-set save that reads the newer set and tries
/// again when another client saved first; adding is `append_space_tabs`;
/// a move adds to the target before it removes from the source. The wire
/// shapes are the server's: camelCase bodies, snake_case tabs.
final class SpaceTabEditsTests: XCTestCase {
    private func tab(_ conversation: Int?, position: Int, active: Bool = false, anchored: Bool = false,
                     agent: AgentType = .claudeCode) -> OpenedTab {
        OpenedTab(id: 500 + position, folderId: 8, conversationId: conversation, agentType: agent,
                  position: position, isActive: active, isPinned: true, isAnchored: anchored)
    }

    private func summary(_ id: Int) -> ConversationSummary {
        let json = """
        {"id": \(id), "folder_id": 8, "title": "S\(id)", "agent_type": "pi", "status": "completed",
         "message_count": 1, "created_at": "2026-12-01T08:00:00Z", "updated_at": "2026-12-01T09:00:00Z"}
        """
        return try! CodegJSON.decoder.decode(ConversationSummary.self, from: Data(json.utf8))
    }

    private static func tabsJSON(_ tabs: [OpenedTab]) -> String {
        let data = try! JSONEncoder().encode(tabs)
        return String(data: data, encoding: .utf8)!
    }

    // MARK: - Pure

    func testRemovingRenumbersAndHandsTheFocusToTheNextTab() throws {
        let tabs = [tab(1, position: 0), tab(2, position: 1, active: true), tab(3, position: 2), tab(nil, position: 3)]
        let after = try XCTUnwrap(SpaceTabEdits.removing(2, from: tabs))
        XCTAssertEqual(after.map(\.conversationId), [1, 3, nil])
        XCTAssertEqual(after.map(\.position), [0, 1, 2])
        XCTAssertEqual(after.map(\.isActive), [false, true, false], "the tab after it takes the focus")
        let last = try XCTUnwrap(SpaceTabEdits.removing(3, from: [tab(1, position: 0), tab(3, position: 1, active: true)]))
        XCTAssertEqual(last.map(\.isActive), [true], "at the end, the one before it")
        XCTAssertNil(SpaceTabEdits.removing(9, from: tabs))
        XCTAssertEqual(SpaceTabEdits.removing(1, from: [tab(1, position: 0, active: true)]), [])
    }

    func testANewTabIsKeptOpenNotInFrontWithTheSessionsFolderAndAgent() {
        let made = SpaceTabEdits.tab(for: summary(7), anchored: true)
        XCTAssertEqual(made.conversationId, 7)
        XCTAssertEqual(made.folderId, 8)
        XCTAssertEqual(made.agentType, .pi)
        XCTAssertTrue(made.isPinned)
        XCTAssertTrue(made.isAnchored)
        XCTAssertFalse(made.isActive)
        XCTAssertEqual(made.id, 0)
    }

    func testTabsGoOutSnakeCasedAndComeBackFromTheServersShape() throws {
        let body = SaveSpaceTabsBody(spaceId: 5, tabs: [tab(3, position: 0, anchored: true)], expectedVersion: 9,
                                     origin: "ios")
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: CodegJSON.encoder.encode(body)) as? [String: Any])
        XCTAssertEqual(object["spaceId"] as? Int, 5)
        XCTAssertEqual(object["expectedVersion"] as? Int, 9)
        XCTAssertEqual(object["origin"] as? String, "ios")
        let sent = try XCTUnwrap((object["tabs"] as? [[String: Any]])?.first)
        XCTAssertEqual(sent["conversation_id"] as? Int, 3)
        XCTAssertEqual(sent["folder_id"] as? Int, 8)
        XCTAssertEqual(sent["agent_type"] as? String, "claude_code")
        XCTAssertEqual(sent["is_anchored"] as? Bool, true)
        XCTAssertEqual(sent["is_pinned"] as? Bool, true)
        XCTAssertEqual(sent["is_active"] as? Bool, false)

        // As the box server answered `list_space_tabs`.
        let answer = #"""
        {"version": 315, "tabs": [
          {"id": 195942, "folder_id": 8, "conversation_id": 385, "agent_type": "claude_code", "position": 0,
           "is_active": true, "is_pinned": true, "is_anchored": true},
          {"id": 195945, "folder_id": 8, "conversation_id": 279, "agent_type": "pi", "position": 3,
           "is_active": false, "is_pinned": false}
        ]}
        """#
        let snapshot = try CodegJSON.decoder.decode(SpaceTabsSnapshot.self, from: Data(answer.utf8))
        XCTAssertEqual(snapshot.version, 315)
        XCTAssertEqual(snapshot.tabs.map(\.conversationId), [385, 279])
        XCTAssertEqual(snapshot.tabs[1].agentType, .pi)
        XCTAssertFalse(snapshot.tabs[1].isAnchored, "absent from an older server: not pinned")
        XCTAssertFalse(snapshot.tabs[1].isPinned)
        // `list_opened_tabs` names the list `items`.
        let old = try CodegJSON.decoder.decode(SpaceTabsSnapshot.self,
                                              from: Data(#"{"version": 2, "items": []}"#.utf8))
        XCTAssertEqual(old.version, 2)
    }

    func testSpacesDecodeFromTheServersCamelCase() throws {
        let json = #"""
        [{"id": 7, "name": "Bobbiz", "color": "oklch(0.69 0.18 355);vivid", "icon": "🚀", "sortOrder": 5,
          "isDefault": false, "tabsVersion": 167},
         {"id": 1, "name": "Default", "color": null, "icon": null, "sortOrder": 6, "isDefault": true, "tabsVersion": 6646}]
        """#
        let spaces = try CodegJSON.decoder.decode([SpaceInfo].self, from: Data(json.utf8))
        XCTAssertEqual(spaces.map(\.name), ["Bobbiz", "Default"])
        XCTAssertEqual(spaces[0].trimmedIcon, "🚀")
        XCTAssertEqual(spaces[0].tabsVersion, 167)
        XCTAssertTrue(spaces[1].isDefault)
        XCTAssertNil(spaces[1].color)
        XCTAssertEqual(SpaceColors.parse(spaces[0].color)?.intensity, .vivid)
    }

    func testAnUpdateSendsOnlyTheFieldsItChanges() throws {
        let body = UpdateSpaceBody(id: 4, name: nil, color: "", icon: nil)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: CodegJSON.encoder.encode(body)) as? [String: Any])
        XCTAssertEqual(object.count, 2)
        XCTAssertEqual(object["color"] as? String, "", "empty clears the color")
        XCTAssertNil(object["name"])
    }

    // MARK: - Against the server

    func testARemovalRetriesOnTheNewerSetWhenAnotherClientSavedFirst() async throws {
        let server = MockCodegServer()
        let theirs = [tab(1, position: 0), tab(2, position: 1), tab(4, position: 2, active: true)]
        var saves = 0
        server.on("save_space_tabs") { call in
            saves += 1
            if saves == 1 {
                // The desktop saved first (it opened session 4).
                return .body(#"{"accepted": false, "version": 11, "tabs": \#(Self.tabsJSON(theirs))}"#)
            }
            return .body(#"{"accepted": true, "version": 12, "tabs": \#(Self.tabsJSON(Array(theirs.dropFirst())))}"#)
        }
        let known = SpaceTabsSnapshot(version: 10, tabs: [tab(1, position: 0), tab(2, position: 1)])
        let after = try await SpaceTabEdits.remove(1, from: 5, known: known, client: server.client)

        XCTAssertEqual(after.version, 12)
        let calls = server.calls("save_space_tabs")
        XCTAssertEqual(calls.count, 2)
        XCTAssertEqual(calls[0].body["expectedVersion"] as? Int, 10)
        XCTAssertEqual(calls[1].body["expectedVersion"] as? Int, 11, "the second try is built on the newer set")
        XCTAssertEqual(calls[1].body["spaceId"] as? Int, 5)
        XCTAssertEqual(calls[1].body["origin"] as? String, "ios")
        let sent = try XCTUnwrap(calls[1].body["tabs"] as? [[String: Any]])
        XCTAssertEqual(sent.compactMap { $0["conversation_id"] as? Int }, [2, 4], "the desktop's new tab is kept")
    }

    func testARemovalOfATabAlreadyGoneSavesNothing() async throws {
        let server = MockCodegServer()
        server.on("list_space_tabs") { _ in .body(#"{"version": 3, "tabs": []}"#) }
        let after = try await SpaceTabEdits.remove(1, from: 5, known: nil, client: server.client)
        XCTAssertEqual(after.version, 3)
        XCTAssertEqual(server.calls("list_space_tabs").first?.body["spaceId"] as? Int, 5)
        XCTAssertTrue(server.calls("save_space_tabs").isEmpty)
    }

    func testASpaceThatKeepsChangingGivesUp() async throws {
        let server = MockCodegServer()
        var version = 20
        server.on("save_space_tabs") { _ in
            version += 1
            return .body(#"{"accepted": false, "version": \#(version), "tabs": \#(Self.tabsJSON([self.tab(1, position: 0)]))}"#)
        }
        do {
            try await SpaceTabEdits.remove(1, from: 5, known: SpaceTabsSnapshot(version: 20, tabs: [tab(1, position: 0)]),
                                           client: server.client)
            XCTFail("expected a conflict")
        } catch let error as SpaceTabEdits.Conflict {
            XCTAssertEqual(error, SpaceTabEdits.Conflict())
        }
        XCTAssertEqual(server.calls("save_space_tabs").count, SpaceTabEdits.attempts)
    }

    func testAMoveAddsToTheTargetBeforeItRemovesFromTheSourceAndKeepsPinTab() async throws {
        let server = MockCodegServer()
        server.on("append_space_tabs") { _ in .body(#"{"version": 4, "tabs": \#(Self.tabsJSON([self.tab(7, position: 0)]))}"#) }
        server.on("save_space_tabs") { _ in .body(#"{"accepted": true, "version": 9, "tabs": []}"#) }
        let known = SpaceTabsSnapshot(version: 8, tabs: [tab(7, position: 0, anchored: true)])
        let result = try await SpaceTabEdits.move(summary(7), from: 5, to: 6, known: known, client: server.client)

        XCTAssertEqual(server.paths.filter { $0.hasSuffix("space_tabs") }, ["append_space_tabs", "save_space_tabs"])
        let append = try XCTUnwrap(server.calls("append_space_tabs").first)
        XCTAssertEqual(append.body["spaceId"] as? Int, 6)
        let added = try XCTUnwrap((append.body["tabs"] as? [[String: Any]])?.first)
        XCTAssertEqual(added["conversation_id"] as? Int, 7)
        XCTAssertEqual(added["agent_type"] as? String, "pi")
        XCTAssertEqual(added["is_anchored"] as? Bool, true)
        XCTAssertEqual(server.calls("save_space_tabs").first?.body["spaceId"] as? Int, 5)
        XCTAssertEqual(result.source.version, 9)
        XCTAssertEqual(result.target.version, 4)
    }

    func testAFailedAddLeavesTheSourceAlone() async {
        let server = MockCodegServer()
        server.on("append_space_tabs") { _ in .status(404, #"{"code": "not_found", "message": "Space not found"}"#) }
        do {
            _ = try await SpaceTabEdits.move(summary(7), from: 5, to: 6, known: nil, client: server.client)
            XCTFail("expected the append to fail")
        } catch {}
        XCTAssertTrue(server.calls("save_space_tabs").isEmpty, "never in neither space")
    }
}
