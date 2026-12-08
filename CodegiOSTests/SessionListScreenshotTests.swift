import SwiftUI
import UIKit
import XCTest
@testable import Codeg

/// Renders the session lists (the row styles, the Chats folder cards, a
/// folder's full list and the Activity tab) with ``SampleSessions`` to PNG, in
/// light and dark, at the simulator's screen size. CI runs the tests on an
/// iPhone 17 Pro Max simulator and uploads the files as an artifact.
///
/// `ImageRenderer` can't draw `List`, `ScrollView`, navigation bars or tab bars
/// (they are UIKit-backed), so each screen is hosted in its own window and
/// captured with `drawHierarchy`, which draws what the screen shows.
///
/// The files go to `$LIST_SHOTS_DIR` (CI sets `TEST_RUNNER_LIST_SHOTS_DIR`),
/// or to `build/list-shots/` in the checkout.
@MainActor
final class SessionListScreenshotTests: XCTestCase {
    private let now = Date()
    /// The session marked as the one you came from.
    private static let marked = 105
    private var sessions: [ConversationSummary] { SampleSessions.all(now: now) }

    override func setUp() async throws {
        AttentionStore.shared.update(SampleSessions.needsYou)
    }

    override func tearDown() async throws {
        AttentionStore.shared.clear()
    }

    func testRenderRows() throws {
        for style in Shot.styles {
            try Shot.capture("rows", style) {
                ZStack(alignment: .top) {
                    CodegBackground()
                    ScrollView {
                        VStack(spacing: 8) {
                            ForEach(sessions.prefix(8)) { conv in
                                SessionRow(
                                    conversation: conv,
                                    isSelected: conv.id == Self.marked,
                                    folderName: SampleSessions.folders[conv.folderId],
                                    onTap: {}
                                )
                            }
                        }
                        .padding(.horizontal, Theme.Layout.screenHMargin)
                        .padding(.vertical, 24)
                    }
                }
            }
        }
        // Dynamic Type at an accessibility size.
        try Shot.capture("rows-xxl", .light, dynamicType: .accessibility2) {
            ZStack(alignment: .top) {
                CodegBackground()
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(sessions.prefix(4)) { conv in
                            SessionRow(
                                conversation: conv,
                                isSelected: false,
                                folderName: SampleSessions.folders[conv.folderId],
                                onTap: {}
                            )
                        }
                    }
                    .padding(.horizontal, Theme.Layout.screenHMargin)
                    .padding(.vertical, 24)
                }
            }
        }
    }

    func testRenderChats() throws {
        let all = sessions
        let pinned = all.filter(\.isPinned).sorted { ($0.pinnedAt ?? .distantPast) > ($1.pinnedAt ?? .distantPast) }
        let groups = SampleSessions.folders.keys.sorted().map { fid in
            (fid, all.filter { $0.folderId == fid && !$0.isPinned }.sorted { $0.updatedAt > $1.updatedAt })
        }
        for style in Shot.styles {
            try Shot.capture("chats", style) {
                Shot.tabs(selected: 0) {
                    ZStack {
                        CodegBackground()
                        ScrollView {
                            LazyVStack(spacing: 12) {
                                SessionSectionCard(
                                    title: "Pinned", tint: Theme.accent, conversations: pinned,
                                    folderName: { SampleSessions.folders[$0.folderId] },
                                    markedID: Self.marked, onOpen: { _ in }, onTogglePin: { _ in },
                                    onExpand: {}
                                )
                                .padding(.horizontal, Theme.Layout.screenHMargin)
                                ForEach(groups, id: \.0) { fid, convs in
                                    SessionSectionCard(
                                        title: SampleSessions.folders[fid] ?? "",
                                        tint: Color(hexString: SampleSessions.folderColors[fid] ?? "") ?? Theme.accent,
                                        conversations: convs,
                                        markedID: Self.marked, onOpen: { _ in }, onTogglePin: { _ in },
                                        onExpand: {}
                                    )
                                    .padding(.horizontal, Theme.Layout.screenHMargin)
                                }
                            }
                            .padding(.top, Theme.Layout.screenTopInset)
                            .padding(.bottom, Theme.Layout.screenBottomInset)
                        }
                    }
                    .navigationTitle("")
                    .toolbarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            HStack(spacing: 5) {
                                Text(verbatim: "codeg box")
                                    .font(.headline.weight(.bold))
                                    .foregroundStyle(Theme.textPrimary)
                                Image(systemName: "chevron.down")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            .fixedSize()
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            Image(systemName: "square.and.pencil")
                        }
                    }
                }
            }
        }
    }

    func testRenderFolderList() throws {
        let convs = sessions.filter { $0.folderId == 1 || $0.folderId == 2 }
            .sorted { $0.updatedAt > $1.updatedAt }
        for style in Shot.styles {
            try Shot.capture("folder", style) {
                SessionSectionFullScreen(
                    title: "codeg-ios",
                    tint: Color(hexString: SampleSessions.folderColors[2] ?? "") ?? Theme.accent,
                    conversations: convs,
                    folderName: { SampleSessions.folders[$0.folderId] },
                    markedID: Self.marked,
                    onOpen: { _ in },
                    onTogglePin: { _ in },
                    onClose: {}
                )
            }
        }
    }

    func testRenderActivity() throws {
        let split = SampleSessions.activitySplit(sessions, now: now)
        for style in Shot.styles {
            // Newest at the bottom (the default): opens scrolled to the bottom.
            try Shot.capture("activity", style) {
                activityScreen(running: split.running, recent: split.recent, newestAtBottom: true)
            }
            try Shot.capture("activity-newest-first", style) {
                activityScreen(running: split.running, recent: split.recent, newestAtBottom: false)
            }
        }
        // A short list sits at the bottom, by the thumb.
        try Shot.capture("activity-short", .light) {
            activityScreen(running: Array(split.running.prefix(1)),
                           recent: Array(split.recent.prefix(2)), newestAtBottom: true)
        }
        // Older sessions: the "Earlier" card, then a page of them listed.
        let older = try olderSessions()
        for style in Shot.styles {
            try Shot.capture("activity-earlier-card", style) {
                activityScreen(running: Array(split.running.prefix(1)), recent: Array(split.recent.prefix(3)),
                               earlierTotal: older.count, newestAtBottom: true)
            }
            try Shot.capture("activity-earlier-open", style) {
                activityScreen(running: Array(split.running.prefix(1)), recent: Array(split.recent.prefix(2)),
                               earlier: Array(older.prefix(4)), earlierTotal: older.count, newestAtBottom: true)
            }
        }
        try Shot.capture("activity-earlier-newest-first", .light) {
            activityScreen(running: Array(split.running.prefix(1)), recent: Array(split.recent.prefix(3)),
                           earlierTotal: older.count, newestAtBottom: false)
        }
    }

    /// All Servers: two servers in one feed, each row captioned with its
    /// server (both have a session 101), and the laptop asleep: its last
    /// rows stay, with a note saying it couldn't be reached.
    func testRenderActivityAllServers() throws {
        let laptop = ServerProfile(name: "MacBook Pro", urlString: "http://laptop.test")
        let studio = ServerProfile(name: "Mac Studio", urlString: "http://studio.test")
        let split = SampleSessions.activitySplit(sessions, now: now)
        let studioSessions = [
            SampleSessions.Spec(id: 101, folder: 1, title: "Index the meeting transcripts for search",
                                status: "in_progress", minutesAgo: 3, turnState: "running"),
            SampleSessions.Spec(id: 302, folder: 2, title: "Run the end-to-end suite against fork.236",
                                agent: "codex", status: "in_progress", minutesAgo: 12, turnState: "running"),
            SampleSessions.Spec(id: 303, folder: 1, title: "Speaker labels for the Hebrew recordings",
                                status: "pending_review", minutesAgo: 35),
            SampleSessions.Spec(id: 304, folder: 2, title: "Flaky upload test on the simulator",
                                agent: "pi", minutesAgo: 95),
        ].map { SampleSessions.decode($0, now: now) }
        let studioSplit = SampleSessions.activitySplit(studioSessions, now: now)
        let feed = AllServersFeed.merge([
            ActivityServerPart(server: laptop, running: Array(split.running.prefix(2)),
                               recent: Array(split.recent.prefix(3)), folderNames: SampleSessions.folders,
                               attention: SampleSessions.needsYou, failingSince: now.addingTimeInterval(-60),
                               lastRefreshed: now.addingTimeInterval(-18 * 60)),
            ActivityServerPart(server: studio, isSelected: true, running: studioSplit.running,
                               recent: studioSplit.recent, folderNames: [1: "stalkrr", 2: "codeg-e2e"],
                               attention: [302: "question"], lastRefreshed: now.addingTimeInterval(-20)),
        ])
        let switcher = ActivitySwitcher(servers: [laptop, studio], choice: .constant(.allServers), onManage: {})
        func screen(newestAtBottom: Bool) -> some View {
            Shot.tabs(selected: 2) {
                ZStack {
                    CodegBackground()
                    ActivityFeed(
                        running: feed.running,
                        recent: feed.recent,
                        markedKey: ActivityRowKey(server: studio.id, conversationID: 303),
                        lastRefreshed: feed.lastRefreshed,
                        error: nil,
                        notices: feed.notices,
                        onOpenRow: { _ in },
                        onRefresh: {},
                        onDismissError: {},
                        newestAtBottom: newestAtBottom
                    )
                }
                .modifier(ActivityTitle(compact: true, switcher: switcher))
            }
        }
        for style in Shot.styles {
            try Shot.capture("activity-all-servers", style) { screen(newestAtBottom: true) }
        }
        try Shot.capture("activity-all-servers-newest-first", .light) { screen(newestAtBottom: false) }
    }

    /// Sessions last touched two days to a month ago.
    private func olderSessions() throws -> [ConversationSummary] {
        let titles = ["Release notes for 1.3.0", "Benchmark whisper tiny vs base", "Fix the folder sort order",
                      "Upgrade SwiftTerm", "Push payload routing", "Camera Control prototype", "Audit the Keychain fallback"]
        return try titles.enumerated().map { index, title in
            let updated = now.addingTimeInterval(-Double(2 + index * 4) * 86_400)
            let json = """
            {"id": \(300 + index), "folder_id": \(index % 2 + 1), "title": "\(title)", "agent_type": "claude_code",
             "status": "completed", "message_count": 12, "created_at": "\(TranscriptTime.string(date: updated.addingTimeInterval(-7_200)))",
             "updated_at": "\(TranscriptTime.string(date: updated))", "turn_state": null}
            """
            return try CodegJSON.decoder.decode(ConversationSummary.self, from: Data(json.utf8))
        }
    }

    func testRenderAppearanceSettings() throws {
        for style in Shot.styles {
            try Shot.capture("settings-appearance", style) {
                NavigationStack {
                    AppearanceSettingsView()
                }
                .environment(AppearanceStore(defaults: UserDefaults(suiteName: "codeg.tests.shots") ?? .standard))
            }
        }
    }

    private func activityScreen(running: [ConversationSummary], recent: [ConversationSummary],
                                earlier: [ConversationSummary] = [], earlierTotal: Int = 0,
                                newestAtBottom: Bool) -> some View {
        Shot.tabs(selected: 2) {
            ZStack {
                CodegBackground()
                ActivityFeed(
                    running: running,
                    recent: recent,
                    earlier: earlier,
                    earlierTotal: earlierTotal,
                    folderNames: SampleSessions.folders,
                    markedID: Self.marked,
                    lastRefreshed: now.addingTimeInterval(-20),
                    error: nil,
                    onOpen: { _ in },
                    onRefresh: {},
                    onDismissError: {},
                    newestAtBottom: newestAtBottom
                )
            }
            .screenTitle("Activity", compact: true)
        }
    }
}

// MARK: - Capture

@MainActor
enum Shot {
    static let styles: [UIUserInterfaceStyle] = [.light, .dark]

    /// The app's compact tab shell (Chats · Folders · Activity · Search ·
    /// Settings) around one tab's navigation stack.
    @ViewBuilder
    static func tabs<Content: View>(selected: Int, @ViewBuilder content: () -> Content) -> some View {
        let screen = NavigationStack { content() }
        TabView(selection: .constant(selected)) {
            Tab(value: 0) { if selected == 0 { screen } } label: { tabLabel("Chats", "message") }
            Tab(value: 1) { Color.clear } label: { tabLabel("Folders", "folder") }
            Tab(value: 2) { if selected == 2 { screen } } label: { tabLabel("Activity", "waveform") }
            Tab(value: 3) { if selected == 3 { screen } } label: { tabLabel("Search", "magnifyingglass") }
            Tab(value: 4) { Color.clear } label: { tabLabel("Settings", "gearshape") }
        }
        .tint(Theme.accent)
    }

    /// Outline tab icons, as `RootView.linearTabLabel` draws them.
    private static func tabLabel(_ title: LocalizedStringKey, _ systemImage: String) -> some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: systemImage)
                .environment(\.symbolVariants, .none)
        }
    }

    static var directory: URL {
        if let dir = ProcessInfo.processInfo.environment["LIST_SHOTS_DIR"], !dir.isEmpty {
            return URL(fileURLWithPath: dir, isDirectory: true)
        }
        return URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("build/list-shots", isDirectory: true)
    }

    /// The compose-area renders: `$COMPOSE_SHOTS_DIR` (CI sets
    /// `TEST_RUNNER_COMPOSE_SHOTS_DIR`), or `build/compose-shots/`.
    static var composeDirectory: URL {
        if let dir = ProcessInfo.processInfo.environment["COMPOSE_SHOTS_DIR"], !dir.isEmpty {
            return URL(fileURLWithPath: dir, isDirectory: true)
        }
        return URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("build/compose-shots", isDirectory: true)
    }

    /// Hosts `content` full screen in its own window, lets layout, scroll
    /// anchors and images settle, then writes `<name>-<light|dark>.png`.
    /// `prepare` runs on the settled window before the capture (to select
    /// text, say).
    static func capture<Content: View>(
        _ name: String,
        _ style: UIUserInterfaceStyle,
        dynamicType: DynamicTypeSize = .large,
        in directory: URL? = nil,
        settle seconds: TimeInterval = 1.2,
        prepare: ((UIWindow) -> Void)? = nil,
        @ViewBuilder _ content: () -> Content
    ) throws {
        let scene = try XCTUnwrap(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first,
            "the test host has no window scene"
        )
        let window = UIWindow(windowScene: scene)
        window.frame = scene.screen.bounds
        window.overrideUserInterfaceStyle = style
        window.windowLevel = .alert + 1
        let host = UIHostingController(rootView: content().dynamicTypeSize(dynamicType))
        window.rootViewController = host
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        settle(seconds)
        if let prepare {
            prepare(window)
            settle(0.8)
        }

        let format = UIGraphicsImageRendererFormat(for: window.traitCollection)
        format.scale = scene.screen.scale
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let data = try XCTUnwrap(image.pngData())
        let dir = directory ?? Self.directory
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let suffix = style == .dark ? "dark" : "light"
        let url = dir.appendingPathComponent("\(name)-\(suffix).png")
        try data.write(to: url)
        let size = scene.screen.bounds.size
        print("shot: \(url.path) (\(Int(size.width))x\(Int(size.height)) pt @\(Int(scene.screen.scale))x)")
    }

    private static func settle(_ seconds: TimeInterval) {
        let until = Date().addingTimeInterval(seconds)
        while Date() < until {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
    }
}
