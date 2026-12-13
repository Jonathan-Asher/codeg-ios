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
        var archived = false
    }

    private func json(_ s: Session) -> String {
        var object: [String: Any] = [
            "id": s.id, "folder_id": s.folder, "title": s.title, "agent_type": s.agent, "status": s.status,
            "message_count": 12, "created_at": iso(now.addingTimeInterval(-s.minutesAgo * 60 - 3600)),
            "updated_at": iso(now.addingTimeInterval(-s.minutesAgo * 60)), "critical": false, "critical_stall": true,
        ]
        object["turn_state"] = s.turnState ?? NSNull()
        if s.pinned { object["pinned_at"] = iso(now.addingTimeInterval(-s.minutesAgo * 60)) }
        // A server that archives single sessions sends the key on every row.
        object["archived_at"] = s.archived ? iso(now.addingTimeInterval(-s.minutesAgo * 60 + 600)) : NSNull()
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
            Session(id: 117, folder: 1, title: "Try WAL mode for the history index", minutesAgo: 5_200,
                    archived: true),
            Session(id: 118, folder: 3, title: "Old intake form questions", agent: "codex", minutesAgo: 7_000,
                    archived: true),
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

    func testRenderDefaultPageArchivedRow() throws {
        app.spaces.settle(on: SpacePageKey(server: boxID, space: 1))
        for style in Shot.styles {
            try Shot.capture("spaces-default-archived", style, settle: 1.6, prepare: { window in
                guard let page = Self.visiblePageScrollView(in: window) else { return XCTFail("no page") }
                let bottom = page.contentSize.height - page.bounds.height + page.adjustedContentInset.bottom
                page.setContentOffset(CGPoint(x: 0, y: max(0, bottom)), animated: false)
            }) { home() }
        }
    }

    /// A swipe from Legalix (blue) to Ecom (red) in steps, for the swipe
    /// strip: the page follows the finger and the tint blends between them.
    func testRenderSwipeSteps() throws {
        app.spaces.settle(on: SpacePageKey(server: boxID, space: 5))
        for (index, fraction) in [0.0, 0.15, 0.3, 0.45, 0.6, 0.75, 0.9, 1.0].enumerated() {
            try Shot.capture("spaces-swipe-step\(index)", .light, settle: index == 0 ? 1.6 : 1.0, prepare: { window in
                guard let pager = Self.pagerScrollView(in: window) else { return XCTFail("no pager") }
                pager.setContentOffset(CGPoint(x: pager.bounds.width * fraction, y: 0), animated: false)
            }) { home() }
        }
    }

    /// The long-press menu of a session on a space page: Move to Space…,
    /// Remove from the space, Archive Session above the folder's Archive.
    func testRenderLongPressMenu() async throws {
        await app.activity.refresh(client: box.client)
        app.spaces.settle(on: SpacePageKey(server: boxID, space: 5))
        let list = try XCTUnwrap(app.spaces.existingListModel(boxID))
        let rows = [103, 107, 112].compactMap { id in list.conversations.first { $0.id == id } }
        let page = try XCTUnwrap(app.spaces.page(SpacePageKey(server: boxID, space: 5)))
        let target = rows[1]
        for style in Shot.styles {
            MenuShot.rowFrame = .zero
            try MenuShot.capture("spaces-long-press", style) {
                LongPressHost(app: app, rows: rows, target: target.id,
                              menu: { self.app.spaces.rowMenu(for: $0, on: page, inTabs: true) })
            }
        }
    }

    /// The page remembered on this device is the one the pager opens on
    /// (not the first page on its way there), and a dot (or the space list)
    /// scrolls to a page far away, on another server, and selects it.
    func testThePagerOpensOnTheRememberedPageAndJumpsToAFarOne() throws {
        let defaultKey = SpacePageKey(server: boxID, space: 1)
        let webAgents = SpacePageKey(server: macID, space: 2)
        XCTAssertEqual(app.spaces.pages.firstIndex { $0.key == defaultKey }, 5)
        XCTAssertEqual(app.spaces.pages.firstIndex { $0.key == webAgents }, 7)
        app.spaces.settle(on: defaultKey)
        try Self.hosted({ home() }) { window in
            let pager = try XCTUnwrap(Self.pagerScrollView(in: window), "no pager")
            XCTAssertEqual(pager.contentOffset.x / pager.bounds.width, 5, accuracy: 0.02, "opens on Default")
            XCTAssertEqual(self.app.spaces.currentKey, defaultKey, "and stays remembered")

            self.app.spaces.show(webAgents)
            Self.settle(1.4)
            XCTAssertEqual(pager.contentOffset.x / pager.bounds.width, 7, accuracy: 0.02, "the dot's page")
            XCTAssertEqual(self.app.selectedServerID, self.macID, "its server is selected")
            XCTAssertEqual(self.app.spaces.currentKey, webAgents)
        }
    }

    /// Host `content` in a window as the screenshots do, let it settle, run
    /// `body`, then take the window down.
    static func hosted<Content: View>(_ content: () -> Content, _ body: (UIWindow) throws -> Void) throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = scene.screen.bounds
        window.windowLevel = .alert + 1
        window.rootViewController = UIHostingController(rootView: content())
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        settle(1.6)
        try body(window)
    }

    static func settle(_ seconds: TimeInterval) {
        let until = Date().addingTimeInterval(seconds)
        while Date() < until {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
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

    /// The shown page's own (vertical) scroll view.
    static func visiblePageScrollView(in window: UIWindow) -> UIScrollView? {
        var found: UIScrollView?
        func walk(_ view: UIView) {
            if found != nil { return }
            if let scroll = view as? UIScrollView, scroll.contentSize.width <= scroll.bounds.width + 1,
               scroll.bounds.height > window.bounds.height * 0.5 {
                let frame = scroll.convert(scroll.bounds, to: window)
                if abs(frame.minX) < 2, frame.width > window.bounds.width * 0.9 {
                    found = scroll
                    return
                }
            }
            view.subviews.forEach(walk)
        }
        walk(window)
        return found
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


/// A space page's rows as the long-press shot shows them: the page's
/// backdrop and a card of real session rows (their real menu), the target
/// row reporting where it is so the test can press it.
private struct LongPressHost: View {
    let app: AppModel
    let rows: [ConversationSummary]
    let target: Int
    let menu: (ConversationSummary) -> SpaceRowMenu?

    var body: some View {
        ZStack {
            CodegBackground().ignoresSafeArea()
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(rows) { conv in
                        SessionRow(conversation: conv, isSelected: false, folderName: "legalix",
                                   onTap: {}, style: .inset, spaceMenu: menu(conv))
                            .padding(.horizontal, 6)
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                                if conv.id == target { MenuShot.rowFrame = frame }
                            }
                    }
                }
                .padding(.vertical, 8)
                .background(Theme.bgElevated, in: RoundedRectangle(cornerRadius: Theme.Radius.lg))
                .padding(.horizontal, Theme.Layout.screenHMargin)
                .padding(.top, 140)
            }
        }
        .environment(app.actions)
    }
}

/// Opens a row's context menu the way a long press does, and captures the
/// screen with the menu. The menu is opened through UIKit's private
/// `_presentMenuAtLocation:` (test code only); where an iOS version lacks
/// it, the shot is skipped rather than failed.
@MainActor
enum MenuShot {
    nonisolated(unsafe) static var rowFrame: CGRect = .zero

    static func capture<Content: View>(_ name: String, _ style: UIUserInterfaceStyle,
                                       @ViewBuilder _ content: () -> Content) throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = scene.screen.bounds
        window.overrideUserInterfaceStyle = style
        window.windowLevel = .alert + 1
        window.rootViewController = UIHostingController(rootView: content())
        window.isHidden = false
        window.makeKey()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        settle(1.6)
        guard rowFrame != .zero else { return XCTFail("the row never laid out") }
        let point = CGPoint(x: rowFrame.midX, y: rowFrame.midY)
        let interactions = contextMenuInteractions(in: window)
        let selector = NSSelectorFromString("_presentMenuAtLocation:")
        guard let interaction = interactions.first(where: { interaction in
            guard let view = interaction.view else { return false }
            return view.bounds.contains(view.convert(point, from: window))
        }), interaction.responds(to: selector), let view = interaction.view else {
            print("shot: \(name) skipped (no context menu interaction to press)")
            return
        }
        let before = Set(scene.windows.map(ObjectIdentifier.init))
        typealias Present = @convention(c) (AnyObject, Selector, CGPoint) -> Void
        let present = unsafeBitCast(interaction.method(for: selector), to: Present.self)
        present(interaction, selector, view.convert(point, from: window))
        settle(1.8)

        // Our window, then any window the menu brought.
        let added = scene.windows.filter { !before.contains(ObjectIdentifier($0)) && !$0.isHidden }
        let format = UIGraphicsImageRendererFormat(for: window.traitCollection)
        format.scale = scene.screen.scale
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            for extra in added { _ = extra.drawHierarchy(in: extra.frame, afterScreenUpdates: true) }
        }
        interaction.dismissMenu()
        settle(0.6)
        let data = try XCTUnwrap(image.pngData())
        let dir = Shot.directory
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("\(name)-\(style == .dark ? "dark" : "light").png")
        try data.write(to: url)
        print("shot: \(url.path)")
    }

    private static func contextMenuInteractions(in view: UIView) -> [UIContextMenuInteraction] {
        view.interactions.compactMap { $0 as? UIContextMenuInteraction }
            + view.subviews.flatMap { contextMenuInteractions(in: $0) }
    }

    private static func settle(_ seconds: TimeInterval) {
        let until = Date().addingTimeInterval(seconds)
        while Date() < until {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
    }
}
