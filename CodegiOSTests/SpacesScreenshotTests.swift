import SwiftUI
import UIKit
import XCTest
@testable import Codeg

/// Renders the Sessions pager with stand-in data (two servers, several
/// colored spaces) to PNG in light and dark: a space page, a swipe half way
/// between two spaces, the Default page with the sessions in no space, the
/// space list, the space editor and Move to Space. Written beside the list
/// screenshots (`$LIST_SHOTS_DIR`, or `build/list-shots/`), `spaces-*.png`.
@MainActor
final class SpacesScreenshotTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite = ""
    private var app: AppModel!
    private var box: MockCodegServer!
    private var mac: MockCodegServer!
    private let boxID = UUID()
    private let macID = UUID()
    private let now = Date()

    // MARK: - Stand-in servers

    private struct Session {
        var id: Int
        var folder: Int
        var title: String
        var agent = "claude_code"
        var status = "completed"
        var minutesAgo: Double
        var turnState: String?
        var pinned = false
    }

    private func json(_ s: Session) -> String {
        var object: [String: Any] = [
            "id": s.id, "folder_id": s.folder, "title": s.title, "agent_type": s.agent, "status": s.status,
            "message_count": 12, "created_at": iso(now.addingTimeInterval(-s.minutesAgo * 60 - 3600)),
            "updated_at": iso(now.addingTimeInterval(-s.minutesAgo * 60)), "critical": false, "critical_stall": true,
        ]
        object["turn_state"] = s.turnState ?? NSNull()
        if s.pinned { object["pinned_at"] = iso(now.addingTimeInterval(-s.minutesAgo * 60)) }
        return String(data: try! JSONSerialization.data(withJSONObject: object), encoding: .utf8)!
    }

    private func iso(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: date)
    }

    private func folderJSON(_ id: Int, _ name: String, _ color: String) -> String {
        """
        {"id": \(id), "name": "\(name)", "path": "/Users/me/\(name)", "git_branch": "main",
         "default_agent_type": null, "last_opened_at": "2026-12-01T08:00:00Z", "sort_order": \(id),
         "color": "\(color)", "parent_id": null, "kind": "regular", "group_id": null, "archived": false}
        """
    }

    private func tabsJSON(_ ids: [Int], anchored: Set<Int> = [], folders: [Int: Int]) -> String {
        "[" + ids.enumerated().map { index, id in
            """
            {"id": \(9000 + id), "folder_id": \(folders[id] ?? 1), "conversation_id": \(id), "agent_type": "claude_code",
             "position": \(index), "is_active": \(index == 0), "is_pinned": true, "is_anchored": \(anchored.contains(id))}
            """
        }.joined(separator: ",") + "]"
    }

    private func serve(_ server: MockCodegServer, folders: [String], sessions: [Session], attention: String,
                       spaces: String, tabs: [Int: (ids: [Int], anchored: Set<Int>)]) {
        let folderList = "[" + folders.joined(separator: ",") + "]"
        server.on("list_all_folder_details") { _ in .body(folderList) }
        server.on("list_open_folder_details") { _ in .body(folderList) }
        server.on("list_folder_groups") { _ in .body("[]") }
        server.on("list_conversation_attention") { _ in .body(attention) }
        let list = "[" + sessions.map(json).joined(separator: ",") + "]"
        server.on("list_all_conversations") { _ in .body(list) }
        server.on("list_spaces") { _ in .body(spaces) }
        let folderOf = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0.folder) })
        let sets = tabs.mapValues { #"{"version": 7, "tabs": \#(self.tabsJSON($0.ids, anchored: $0.anchored, folders: folderOf))}"# }
        server.on("list_space_tabs") { call in .body(sets[call.body["spaceId"] as? Int ?? -1] ?? #"{"version": 7, "tabs": []}"#) }
        server.on("list_pending_items") { _ in .body(#"{"items": [], "count": 0}"#) }
    }

    override func setUp() async throws {
        suite = "spaces-shots-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        box = MockCodegServer()
        mac = MockCodegServer()
        let boxSessions = [
            Session(id: 101, folder: 2, title: "Redesign the session list rows so each one reads as its own card",
                    status: "in_progress", minutesAgo: 1, turnState: "running"),
            Session(id: 102, folder: 3, title: "Draft the reply to the tax assessment", agent: "codex",
                    status: "in_progress", minutesAgo: 4, turnState: "running"),
            Session(id: 103, folder: 3, title: "Contract review: clause 7 indemnity", minutesAgo: 9),
            Session(id: 104, folder: 4, title: "Shopify: import the winter catalogue", agent: "gemini",
                    status: "in_progress", minutesAgo: 22, turnState: "running"),
            Session(id: 105, folder: 1, title: "Upgrade SeaORM and fix the migration test", agent: "codex",
                    minutesAgo: 48),
            Session(id: 106, folder: 1, title: "Billing page for the SaaS starter", agent: "pi", minutesAgo: 75),
            Session(id: 107, folder: 3, title: "Summarise the hearing transcript and list the open questions",
                    agent: "open_code", minutesAgo: 140),
            Session(id: 108, folder: 2, title: "Merge upstream 0.52 into the fork", minutesAgo: 260),
            Session(id: 109, folder: 4, title: "Bobbiz launch checklist", minutesAgo: 410),
            Session(id: 110, folder: 4, title: "Refund flow for marketplace orders", minutesAgo: 620),
            Session(id: 111, folder: 2, title: "Voice typing: trim silence before decode", minutesAgo: 900),
            Session(id: 112, folder: 3, title: "Engagement letter for the new client", minutesAgo: 1_300),
            Session(id: 113, folder: 1, title: "Explain the event bridge", minutesAgo: 1_500, pinned: true),
            Session(id: 114, folder: 2, title: "Old crash in the terminal tab", minutesAgo: 3_000),
            Session(id: 115, folder: 1, title: "Benchmark the history indexer", agent: "codex", minutesAgo: 3_400),
            Session(id: 116, folder: 4, title: "Weekly status digest", agent: "gemini", minutesAgo: 4_000),
        ]
        let boxFolders = [folderJSON(1, "codeg", "#6E8BFF"), folderJSON(2, "codeg-ios", "#3CC7A0"),
                          folderJSON(3, "legalix", "#E59A55"), folderJSON(4, "ecom", "#C27BF0")]
        let boxSpaces = #"""
        [{"id": 5, "name": "Legalix", "color": "blue", "icon": null, "sortOrder": 0, "isDefault": false, "tabsVersion": 7},
         {"id": 3, "name": "Ecom", "color": "red", "icon": null, "sortOrder": 1, "isDefault": false, "tabsVersion": 7},
         {"id": 2, "name": "Forks", "color": "green", "icon": null, "sortOrder": 2, "isDefault": false, "tabsVersion": 7},
         {"id": 6, "name": "SaaS", "color": "oklch(0.58 0.21 296)", "icon": null, "sortOrder": 3, "isDefault": false, "tabsVersion": 7},
         {"id": 7, "name": "Bobbiz", "color": "oklch(0.69 0.18 355);vivid", "icon": "🚀", "sortOrder": 4, "isDefault": false, "tabsVersion": 7},
         {"id": 1, "name": "Default", "color": null, "icon": null, "sortOrder": 5, "isDefault": true, "tabsVersion": 7}]
        """#
        serve(box, folders: boxFolders, sessions: boxSessions,
              attention: #"[{"conversation_id": 102, "kind": "permission"}]"#, spaces: boxSpaces,
              tabs: [5: ([103, 102, 107, 112], [103]), 3: ([104, 110], []), 2: ([101, 108, 111], [101]),
                     6: ([106], []), 7: ([109], []), 1: ([105], [])])

        let macSessions = [
            Session(id: 201, folder: 1, title: "Scrape the competitor price list", minutesAgo: 30),
            Session(id: 202, folder: 1, title: "Browser agent: book the venue", agent: "codex",
                    status: "in_progress", minutesAgo: 2, turnState: "running"),
            Session(id: 203, folder: 1, title: "Fill the grant application form", minutesAgo: 15),
        ]
        let macSpaces = #"""
        [{"id": 1, "name": "Default", "color": null, "icon": null, "sortOrder": 0, "isDefault": true, "tabsVersion": 7},
         {"id": 2, "name": "Web agents", "color": "teal", "icon": "🌐", "sortOrder": 1, "isDefault": false, "tabsVersion": 7}]
        """#
        serve(mac, folders: [folderJSON(1, "web-agents", "#3CC7A0")], sessions: macSessions,
              attention: #"[{"conversation_id": 203, "kind": "question"}]"#, spaces: macSpaces,
              tabs: [1: ([201], []), 2: ([202, 203], [])])

        let servers = [ServerProfile(id: boxID, name: "Box", urlString: "http://\(box.host)"),
                       ServerProfile(id: macID, name: "Mac", urlString: "http://\(mac.host)")]
        defaults.set(try JSONEncoder().encode(servers), forKey: ServerStore.storageKey)
        defaults.set(boxID.uuidString, forKey: "codeg.lastSelectedServerID")
        let store = ServerStore(defaults: defaults)
        let boxServer = box!, macServer = mac!
        let boxIdentity = boxID
        store.clientFactory = { $0.id == boxIdentity ? boxServer.client : macServer.client }
        app = AppModel(serverStore: store, defaults: defaults, transcriptCache: nil)
        app.setLayout(compact: true, initial: true)
        await app.spaces.refreshAll()
        for server in store.servers {
            let client = try XCTUnwrap(store.client(for: server))
            await app.spaces.listModel(for: server, client: client).reload(client: client)
        }
        AttentionStore.shared.update([102: "permission"])
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        AttentionStore.shared.clear()
        app = nil
    }

    private func home() -> some View {
        SpacesShotHost(app: app)
    }

    // MARK: - Shots

    func testRenderSpacePage() throws {
        app.spaces.settle(on: SpacePageKey(server: boxID, space: 5))
        for style in Shot.styles {
            try Shot.capture("spaces-page", style, settle: 1.6) { home() }
        }
    }

    func testRenderMacSpace() throws {
        app.spaces.settle(on: SpacePageKey(server: macID, space: 2))
        for style in Shot.styles {
            try Shot.capture("spaces-other-server", style, settle: 1.6) { home() }
        }
    }

    func testRenderSwipeHalfWay() throws {
        app.spaces.settle(on: SpacePageKey(server: boxID, space: 5))
        for style in Shot.styles {
            try Shot.capture("spaces-swipe", style, settle: 1.6, prepare: { window in
                guard let pager = Self.pagerScrollView(in: window) else { return XCTFail("no pager") }
                pager.setContentOffset(CGPoint(x: pager.contentOffset.x + pager.bounds.width * 0.45, y: 0),
                                       animated: false)
            }) { home() }
        }
    }

    func testRenderDefaultPage() throws {
        app.spaces.settle(on: SpacePageKey(server: boxID, space: 1))
        for style in Shot.styles {
            try Shot.capture("spaces-default", style, settle: 1.6) { home() }
        }
    }

    func testRenderSpaceList() throws {
        app.spaces.settle(on: SpacePageKey(server: boxID, space: 5))
        app.spaces.listPresented = true
        for style in Shot.styles {
            try Shot.capture("spaces-list", style, settle: 2.0) { home() }
        }
    }

    func testRenderEditor() throws {
        app.spaces.settle(on: SpacePageKey(server: boxID, space: 7))
        let space = try XCTUnwrap(app.spaces.state(boxID).spaces.first { $0.id == 7 })
        app.spaces.editor = SpaceEditorRequest(server: boxID, space: space)
        for style in Shot.styles {
            try Shot.capture("spaces-editor", style, settle: 2.0) { home() }
        }
        app.spaces.editor = SpaceEditorRequest(server: boxID, space: nil)
        try Shot.capture("spaces-new", .light, settle: 2.0) { home() }
    }

    func testRenderMoveToSpace() throws {
        app.spaces.settle(on: SpacePageKey(server: boxID, space: 5))
        let list = try XCTUnwrap(app.spaces.existingListModel(boxID))
        let session = try XCTUnwrap(list.conversations.first { $0.id == 107 })
        app.spaces.picker = SpacePickerRequest(server: boxID, conversation: session, mode: .move(from: 5))
        for style in Shot.styles {
            try Shot.capture("spaces-move", style, settle: 2.0) { home() }
        }
    }

    /// The pager: the horizontal scroll view wider than the screen.
    static func pagerScrollView(in view: UIView) -> UIScrollView? {
        if let scroll = view as? UIScrollView, scroll.contentSize.width > scroll.bounds.width * 2,
           scroll.bounds.width > 300 {
            return scroll
        }
        for subview in view.subviews {
            if let found = pagerScrollView(in: subview) { return found }
        }
        return nil
    }
}

/// The Chats tab around the pager, as the app shows it.
private struct SpacesShotHost: View {
    let app: AppModel
    @Namespace private var namespace

    var body: some View {
        Shot.tabs(selected: 0) {
            SpacesHomeView(app: app, cardNamespace: namespace)
        }
        .environment(app.actions)
    }
}
