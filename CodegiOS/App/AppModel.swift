import SwiftUI
import Observation

/// Top-level navigation + selection state shared by both shells. Owns the
/// server store, the compact shell's per-tab navigation paths, the regular
/// shell's sidebar/content/detail selection, and the app-wide activity poller
/// that feeds the Activity tab and its badge.
@MainActor
@Observable
final class AppModel {
    let serverStore: ServerStore

    /// App-wide pulse of the selected server (running sessions, recents,
    /// folders) — the poll-based stand-in for the future persistent event hub.
    let activity = ActivityModel()
    /// The other saved servers' pulses, for Activity's All Servers feed.
    let allServers = AllServersActivity()
    /// What waits on the user on the selected server ("Waiting for you").
    let pending = PendingItemsStore()
    /// The Search tab's words and results, kept above the screen: a result
    /// on another server selects that server, which starts the stacks over,
    /// and Back returns to the same results.
    let search: SearchModel

    /// The session screens' models, kept above the navigation containers so
    /// a rebuilt screen gets the same one (see `SessionModelStore`).
    let sessions: SessionModelStore

    /// Brings Activity's finished sessions into the transcript cache.
    let prefetcher: TranscriptPrefetcher

    /// Forking and the session rows' long-press actions, shared through the
    /// environment.
    let actions: SessionActions

    /// The Sessions tab's spaces, every server's, and one session list per
    /// server (shared by the pages and the group lists pushed from them).
    let spaces: SpacesModel

    /// Who each saved server said it is (`/api/health`), for the `server=`
    /// of `codeg://` session links.
    @ObservationIgnored let serverIdentities: ServerIdentityStore

    /// Where the reader was in each session (pruned with the transcript cache).
    @ObservationIgnored private let readingPositions: ReadingPositionStore?

    /// The session lists saved for a start without a network (beside the
    /// transcripts; none without a transcript cache).
    @ObservationIgnored private let snapshotCache: ServerSnapshotCache?

    // MARK: - Server selection

    private static let lastServerKey = "codeg.lastSelectedServerID"

    var selectedServerID: ServerProfile.ID? {
        didSet {
            guard oldValue != selectedServerID else { return }
            resetServerScopedState()
            defaults.set(selectedServerID?.uuidString, forKey: Self.lastServerKey)
            spaces.selectedServerChanged(to: selectedServerID)
            shareServersWithWidget()
        }
    }

    // MARK: - Activity's servers

    /// Activity's remembered choice (``ActivityScope``), nil until one is
    /// made.
    private(set) var activityScopeChoice: String?

    /// What Activity shows: every server in one feed, or the selected one.
    var activityScope: ActivityScope {
        ActivityScope.resolve(saved: activityScopeChoice, serverCount: serverStore.servers.count)
    }

    var activityShowsAllServers: Bool { activityScope == .allServers }

    /// Bumped by every change to the saved servers or their tokens, so the
    /// All Servers pulses start over with fresh clients (a token edited in
    /// place changes no server's URL).
    private(set) var serversRevision = 0

    /// The checked item of Activity's title menu. Setting it chooses All
    /// Servers, or selects a server for the whole app, as the Chats title
    /// does.
    var activityChoice: ActivityChoice? {
        get { ActivityChoice.current(scope: activityScope, selectedServerID: selectedServerID) }
        set { if let newValue { chooseActivity(newValue) } }
    }

    func chooseActivity(_ choice: ActivityChoice) {
        switch choice {
        case .allServers:
            rememberActivityScope(.allServers)
        case .server(let id):
            guard serverStore.servers.contains(where: { $0.id == id }) else { return }
            rememberActivityScope(.selectedServer)
            if selectedServerID != id { selectedServerID = id }
        }
    }

    private func rememberActivityScope(_ scope: ActivityScope) {
        activityScopeChoice = scope.rawValue
        defaults.set(scope.rawValue, forKey: ActivityScope.defaultsKey)
    }

    /// The Activity tab's badge: the selected server's running sessions, or
    /// every server's while All Servers is chosen.
    var activityBadgeCount: Int {
        guard activityShowsAllServers else { return activity.running.count }
        return allServers.runningCount(servers: serverStore.servers, selectedID: selectedServerID,
                                       selected: activity)
    }

    /// The saved servers besides the selected one, with their clients: what
    /// All Servers polls besides the app-wide pulse. A server without its
    /// token is left out.
    func otherServerClients() -> [(id: UUID, client: CodegClient)] {
        serverStore.servers.filter { $0.id != selectedServerID }.compactMap { server in
            serverStore.client(for: server).map { (id: server.id, client: $0) }
        }
    }

    /// How long All Servers' pull to refresh waits for the servers that
    /// aren't selected. Each one goes on after that and its rows change when
    /// it answers; a server that is asleep held the pull for about 30 s.
    @ObservationIgnored var otherServersRefreshCap: Duration = .seconds(4)

    /// All Servers' pull to refresh: every server at once. The pull waits
    /// for the selected server, and for the others only up to
    /// ``otherServersRefreshCap``.
    func refreshAllServersActivity() async {
        let client = selectedClient()
        let others = otherServerClients()
        let allServers = self.allServers
        let rest = Task { await allServers.refresh(others: others) }
        await activity.refresh(client: client)
        await Self.wait(for: rest, upTo: otherServersRefreshCap)
    }

    /// Returns once `task` ends or `limit` has passed, whichever is first;
    /// the task goes on either way. (Not a task group: a group waits for all
    /// of its children, and waiting for a task's value can't be cancelled.)
    static func wait(for task: Task<Void, Never>, upTo limit: Duration) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let once = ResumeOnce(continuation)
            Task { await task.value; once.resume() }
            Task { try? await Task.sleep(for: limit); once.resume() }
        }
    }

    // MARK: - When the selected server doesn't answer

    /// Saved servers besides the selected one that answered a health check
    /// after the selected one didn't, in saved order: what the "Can't reach"
    /// notice offers to switch to, one tap each. Nothing switches by itself.
    private(set) var reachableAlternatives: [ServerProfile] = []
    @ObservationIgnored private var alternativesTask: Task<Void, Never>?
    /// Whether a server answers a health check now (a fake in tests).
    @ObservationIgnored var serverAnswers: @Sendable (CodegClient) async -> Bool = AppModel.healthAnswers

    /// The app's check: a health probe on a fresh connection, a few seconds
    /// at most (``ServerReachability``). A client with its own session (the
    /// unit tests' mock server) counts as answering.
    nonisolated static let healthAnswers: @Sendable (CodegClient) async -> Bool = { client in
        guard let reachability = ServerReachability.shared(for: client) else { return true }
        guard let status = await reachability.probe() else { return false }
        return (200..<300).contains(status)
    }

    /// The selected server didn't answer: look for the saved servers that do.
    func findReachableAlternatives() {
        guard alternativesTask == nil else { return }
        let others = otherServerClients()
        let selected = selectedServerID
        guard !others.isEmpty else { return }
        let answers = serverAnswers
        alternativesTask = Task { [weak self] in
            await withTaskGroup(of: (UUID, Bool).self) { group in
                for other in others {
                    group.addTask { (other.id, await answers(other.client)) }
                }
                for await (id, answered) in group where answered {
                    guard let self, self.selectedServerID == selected else { continue }
                    let found = Set(self.reachableAlternatives.map(\.id)).union([id])
                    self.reachableAlternatives = self.serverStore.servers.filter { found.contains($0.id) }
                }
            }
            self?.alternativesTask = nil
        }
    }

    /// The selected server answers after all, or another one is selected.
    private func forgetAlternatives() {
        alternativesTask?.cancel()
        alternativesTask = nil
        if !reachableAlternatives.isEmpty { reachableAlternatives = [] }
    }

    /// A row of the All Servers feed. On a server that isn't selected, that
    /// server is selected first (the whole app follows, as from the Chats
    /// title, and the stacks start over); then the session opens like any
    /// Activity row, on top of the feed, so Back returns to it, still on All
    /// Servers.
    func openActivityRow(_ key: ActivityRowKey) {
        if let server = key.server, server != selectedServerID {
            guard serverStore.servers.contains(where: { $0.id == server }) else { return }
            selectedServerID = server
        }
        open(.conversation(key.conversationID))
    }

    // MARK: - Regular-width (iPad) selection

    /// Detail-column selection. Mutually exclusive with `pendingNewSession`.
    var selectedConversationID: Int?
    /// A "new task" occupying the detail column before its conversation exists.
    var pendingNewSession: NewSessionRequest?
    var sidebarSection: SidebarSection? = .chats
    /// Pushes within the content column (currently: project detail).
    var contentPath: [Route] = []

    // MARK: - Compact-width (iPhone) navigation

    // Typed route stacks (not opaque `NavigationPath`s) so navigation stays
    // inspectable — `open(_:)` can no-op when the destination is already on
    // top (e.g. tapping the running bar inside that very conversation).
    /// Remembered across launches, so the app (and a notification opened
    /// from the lock screen) comes back to the tab you were on.
    var selectedTab: AppTab = .chats {
        didSet {
            guard oldValue != selectedTab else { return }
            defaults.set(selectedTab.rawValue, forKey: Self.lastTabKey)
            Breadcrumbs.add("screen.tab", Breadcrumbs.caseName(selectedTab))
            let now = Date()
            if oldValue == .activity { activityReturn.left(awayFromNewest: activityFeedAwayFromNewest, at: now) }
            if selectedTab == .activity, activityReturn.landsOnNewest(at: now) { activityNewestRequest &+= 1 }
        }
    }

    /// Bumped to bring the Activity feed to its newest end: a tap on the
    /// Activity tab while it shows, and coming to the tab from another one
    /// (``ActivityTabReturn``).
    private(set) var activityNewestRequest = 0
    /// The Activity feed is scrolled away from its newest end, as it last
    /// said.
    @ObservationIgnored var activityFeedAwayFromNewest = false
    @ObservationIgnored private var activityReturn = ActivityTabReturn()

    /// A tap on a tab of the tab bar, also on the one that shows.
    func tapTab(_ tab: AppTab) {
        guard tab == selectedTab else {
            selectedTab = tab
            return
        }
        if tab == .activity, ActivityTabReturn.tapScrollsToNewest(stackDepth: paths[.activity]?.count ?? 0) {
            activityNewestRequest &+= 1
        }
    }
    var paths: [AppTab: [Route]] = [:] {
        didSet {
            // The screen on top of each stack, by kind only (no ids, no text).
            let top = paths[selectedTab]?.last.map { Breadcrumbs.caseName($0) } ?? "root"
            let before = oldValue[selectedTab]?.last.map { Breadcrumbs.caseName($0) } ?? "root"
            if top != before || paths[selectedTab]?.count != oldValue[selectedTab]?.count {
                Breadcrumbs.add("screen.open", "\(Breadcrumbs.caseName(selectedTab))/\(top)")
            }
        }
    }
    private static let lastTabKey = "codeg.lastSelectedTab"
    private let defaults: UserDefaults

    /// The Settings tab's stack is value-driven over `SettingsLeaf` (its own
    /// typed path, separate from the `Route` stacks above) so settings sub-screens
    /// stay out of the global deep-link routing while remaining programmatically
    /// pushable (e.g. `codeg://settings/<slug>`).
    var settingsPath: [SettingsLeaf] = []

    /// The conversation opened last, from any list or a notification. On
    /// iPhone nothing stays selected once you go back, so the lists mark this
    /// one as the session you came from.
    private(set) var lastOpenedConversationID: Int?

    /// The session the lists mark: the one open in the detail column (iPad),
    /// or the one opened last (iPhone).
    var markedConversationID: Int? {
        isCompact ? lastOpenedConversationID : selectedConversationID
    }

    /// Which shell is up, mirrored in by RootView so `open(_:)` can decide
    /// between a push (the tab shell) and a column selection (the split
    /// view). Always true on iPhone, in every orientation (`ShellLayout`).
    /// Changed through `setLayout(compact:)`, which carries the open screen
    /// across.
    private(set) var isCompact = false

    // MARK: - Presentation

    var serversSheetPresented = false
    var settingsSheetPresented = false

    init(serverStore: ServerStore? = nil, defaults: UserDefaults = .standard,
         sessions: SessionModelStore? = nil, transcriptCache: TranscriptCache? = .shared,
         readingPositions: ReadingPositionStore? = .shared, spacesCache: SpacesCache? = .shared) {
        let store = serverStore ?? ServerStore()
        self.serverStore = store
        self.defaults = defaults
        self.spaces = SpacesModel(serverStore: store, defaults: defaults,
                                  cache: transcriptCache == nil ? nil : spacesCache)
        self.readingPositions = readingPositions
        let sessionStore = sessions ?? SessionModelStore()
        sessionStore.transcriptCache = transcriptCache
        self.sessions = sessionStore
        self.prefetcher = TranscriptPrefetcher(cache: transcriptCache)
        self.actions = SessionActions()
        self.serverIdentities = ServerIdentityStore(defaults: defaults)
        self.search = SearchModel(defaults: defaults)
        self.snapshotCache = transcriptCache == nil ? nil : .shared
        // Restore the last-used server, falling back to the first. With servers
        // demoted out of the tab bar there is no "pick a server" landing screen
        // anymore — the app must come up already pointed at a server.
        let persisted = defaults.string(forKey: Self.lastServerKey).flatMap(UUID.init)
        self.selectedServerID = store.servers.first { $0.id == persisted }?.id ?? store.servers.first?.id
        if let raw = defaults.string(forKey: Self.lastTabKey), let tab = AppTab(rawValue: raw) {
            self.selectedTab = tab
        }
        self.activityScopeChoice = defaults.string(forKey: ActivityScope.defaultsKey)
        allServers.snapshotCache = snapshotCache
        allServers.connectivity = .shared
        actions.app = self
        spaces.app = self
        spaces.snapshotCache = snapshotCache
        spaces.connectivity = .shared
        // Talk asks what the session's sub-agents wait on from this list.
        TalkCenter.shared.pendingItems = pending
        let activity = self.activity
        activity.snapshotCache = snapshotCache
        activity.connectivity = .shared
        activity.linkStatus = .shared
        sessionStore.summaryLookup = { id in activity.conversations.first { $0.id == id } }
        activity.onRefreshed = { [weak self] in self?.activityRefreshed() }
        activity.onUnanswered = { [weak self] in self?.findReachableAlternatives() }
        // The pulse skips a reload an open event socket says would bring nothing.
        activity.changeFeed = transcriptCache == nil ? nil : .shared
        store.onChange = { [weak self] in
            self?.serversRevision &+= 1
            self?.spaces.pruneServers()
            self?.pruneTranscriptCache()
            if let self { self.serverIdentities.prune(keeping: Set(self.serverStore.servers.map(\.id))) }
            self?.shareServersWithWidget()
            // Also for a new token, which the shared list doesn't hold.
            AskWidgetRefresh.now()
        }
        pruneTranscriptCache()
        shareServersWithWidget()
    }

    /// Leave the saved servers and the selected one where the "Waiting for
    /// you" widget reads them, and have it show them. Only for the app's own
    /// settings: a unit test's model has nothing to share.
    private func shareServersWithWidget() {
        guard defaults === UserDefaults.standard else { return }
        AskServersStore.share(AskServers(servers: serverStore.servers, selectedID: selectedServerID))
    }

    var selectedServer: ServerProfile? {
        guard let id = selectedServerID else { return nil }
        return serverStore.servers.first { $0.id == id }
    }

    /// HTTP client for the selected server, if its token resolves.
    func selectedClient() -> CodegClient? {
        guard let server = selectedServer else { return nil }
        return serverStore.client(for: server)
    }

    // MARK: - Routing

    /// Open a destination from any entry point. Compact pushes onto the current
    /// tab's stack; regular routes to the appropriate column.
    func open(_ route: Route) {
        if case .conversation(let id) = route { lastOpenedConversationID = id }
        if isCompact {
            push(route, on: selectedTab)
            return
        }
        switch route {
        case .conversation(let id):
            pendingNewSession = nil
            selectedConversationID = id
        case .newSession(let request):
            selectedConversationID = nil
            pendingNewSession = request
        case .project:
            sidebarSection = .projects
            if contentPath.last != route { contentPath.append(route) }
        case .sessionGroup, .search:
            sidebarSection = .chats
            if contentPath.last != route { contentPath.append(route) }
        }
    }

    // MARK: - Search

    /// Words the Search tab searches for next (the Chats filter's "Search
    /// messages for …"), until it takes them.
    private(set) var searchRequest: SearchRequest?
    @ObservationIgnored private var searchRequestCount = 0

    /// Search the server for `query`: the Search tab with it (iPhone), or the
    /// search pushed in the content column (iPad, which has no Search tab).
    func openSearch(query: String) {
        guard isCompact else {
            open(.search(query))
            return
        }
        searchRequestCount += 1
        searchRequest = SearchRequest(id: searchRequestCount, query: query)
        // The search itself, not a session left open on the tab.
        paths[.search] = []
        selectedTab = .search
    }

    /// The Search tab took `request`.
    func searchRequestHandled(_ request: SearchRequest) {
        if searchRequest == request { searchRequest = nil }
    }

    /// Which servers Search searches: every saved server, or the selected
    /// one (``SearchScope``; All Servers by default with two or more).
    var searchScope: SearchScope {
        get { search.scope(serverCount: serverStore.servers.count) }
        set { search.choose(newValue) }
    }

    /// The servers a search goes to, with their clients: every saved server
    /// (All Servers) or the selected one. A server without its token is left
    /// out.
    func searchTargets() -> [SearchTarget] {
        let servers = searchScope == .allServers ? serverStore.servers : (selectedServer.map { [$0] } ?? [])
        return servers.compactMap { server in
            serverStore.client(for: server).map { SearchTarget(server: server, client: $0) }
        }
    }

    /// A search result: its session on the server it was found on, at its
    /// message for a message hit. On a server that isn't selected, that
    /// server is selected first (the whole app follows, as for a codeg
    /// link or a notification from another server, and the stacks start
    /// over); then the session opens on top of the search, so Back returns
    /// to the same results. On iPad the search stays in the content column
    /// and the session fills the detail column.
    func openSearchResult(_ key: ServerSessionKey, jump: TranscriptJumpRequest? = nil) {
        guard serverStore.servers.contains(where: { $0.id == key.server }) else { return }
        if key.server != selectedServerID {
            let searchShown = !isCompact && contentPath.contains { route in
                if case .search = route { return true }
                return false
            }
            selectedServerID = key.server
            if searchShown {
                sidebarSection = .chats
                contentPath = [.search(search.query)]
            }
        }
        if let jump {
            openMessage(conversationID: key.conversationID, jump: jump)
        } else {
            open(.conversation(key.conversationID))
        }
    }

    /// A message search hit: its session, opened at that message (the
    /// match lit for a moment), like any session from the list it is in.
    func openMessage(conversationID: Int, jump: TranscriptJumpRequest) {
        sessions.requestOpen(conversationID: conversationID, at: jump)
        open(.conversation(conversationID))
    }

    // MARK: - Layout

    /// The shell changed between the tabs (compact) and the split view
    /// (regular). Only an iPad does this (a window resized across the
    /// boundary); an iPhone keeps the tabs in landscape too. The screen that
    /// was open stays open: the split view's sidebar section, content pushes
    /// and detail become a tab with that stack, and back.
    func setLayout(compact: Bool, initial: Bool = false) {
        guard !initial else { isCompact = compact; return }
        guard compact != isCompact else { return }
        if compact {
            let tab = sidebarSection.map(AppTab.init(section:)) ?? selectedTab
            var stack = contentPath
            if let pending = pendingNewSession {
                stack.append(.newSession(pending))
            } else if let id = selectedConversationID {
                stack.append(.conversation(id))
            }
            selectedTab = tab
            paths[tab] = stack
        } else {
            let stack = paths[selectedTab] ?? []
            if let section = SidebarSection(tab: selectedTab) { sidebarSection = section }
            let sessionIndex = stack.firstIndex(where: \.isSession)
            contentPath = Array(stack[..<(sessionIndex ?? stack.endIndex)])
            selectedConversationID = nil
            pendingNewSession = nil
            if let sessionIndex {
                switch stack[sessionIndex] {
                case .conversation(let id): selectedConversationID = id
                case .newSession(let request): pendingNewSession = request
                case .project, .sessionGroup, .search: break
                }
            }
        }
        isCompact = compact
    }

    private func push(_ route: Route, on tab: AppTab) {
        var path = paths[tab, default: []]
        // Already there (e.g. the running bar tapped inside that conversation).
        guard path.last != route else { return }
        path.append(route)
        paths[tab] = path
    }

    /// Handle a deep link on the app's own scheme (`AppIdentity.urlScheme`,
    /// written `codeg://` below). `codeg://tab/<name>` switches tabs;
    /// `codeg://conversation/<id>` / `codeg://project/<id>` land on the owning
    /// tab with a fresh, predictable stack (so Back always returns to that
    /// tab's root, not to wherever the user happened to be).
    func handle(url: URL) {
        // A codeg session link (`codeg://session/<id>?server=…`), as the
        // desktop app and the agents write them: that session, on the
        // server it names.
        if url.scheme?.lowercased() == SessionLink.scheme, SessionLink.parse(url.absoluteString) != nil {
            Task { await openSessionLink(url) }
            return
        }
        guard AppIdentity.owns(url) else { return }
        // The "Waiting for you" widget: the session that asks, on its server.
        // Taken up like a notification's tap, also when it launched the app.
        if let asked = AskLink.parse(url) {
            PushRouter.shared.open(serverProfileID: asked.serverID, conversationID: asked.conversationID, folderID: nil)
            return
        }
        if url.host?.lowercased() == "tab",
           url.pathComponents.count > 1,
           let tab = AppTab(rawValue: url.pathComponents[1].lowercased()) {
            select(tab: tab)
            return
        }
        // `codeg://settings/<slug>` jumps straight to a Settings sub-screen (used
        // for screenshot verification, and harmless in production). The leaf is
        // honored on BOTH shells: compact pushes it onto the Settings tab; regular
        // presents the Settings sheet already pushed to it (the sheet binds the
        // same `settingsPath`).
        if url.host?.lowercased() == "settings",
           url.pathComponents.count > 1,
           let leaf = SettingsLeaf(slug: url.pathComponents[1]) {
            settingsPath = [leaf]
            if isCompact {
                selectedTab = .settings
            } else {
                settingsSheetPresented = true
            }
            return
        }
        guard let route = Route.from(url: url) else { return }
        if case .conversation(let id) = route {
            // Like a notification: on top of the screen you are on.
            openSessionFromOutside(conversationID: id)
            return
        }
        if isCompact {
            selectedTab = .projects
            paths[.projects] = [route]
        } else {
            contentPath = []
            open(route)
        }
    }

    private func select(tab: AppTab) {
        if isCompact {
            selectedTab = tab
            return
        }
        switch tab {
        case .chats, .search: sidebarSection = .chats
        case .projects: sidebarSection = .projects
        case .activity: sidebarSection = .activity
        // Open Settings at its root (not whatever leaf a prior deep link left).
        case .settings: settingsPath = []; settingsSheetPresented = true
        }
    }

    /// Open a session a notification pointed at: switch to its server if
    /// needed, then open it on top of the screen you were on, so Back returns
    /// there (see `openSessionFromOutside`).
    func openFromPush(serverID: ServerProfile.ID, conversationID: Int) {
        guard serverStore.servers.contains(where: { $0.id == serverID }) else { return }
        if selectedServerID != serverID { selectedServerID = serverID }
        serversSheetPresented = false
        settingsSheetPresented = false
        openSessionFromOutside(conversationID: conversationID)
    }

    /// A session opened from outside the lists (a notification, a link). On
    /// iPhone it goes on the tab you are on, in place of any session open
    /// there, so Back returns to the list, folder or search you were looking
    /// at: usually Activity. From Settings, which has no sessions, it opens
    /// on Activity. On iPad it fills the detail column next to the list you
    /// were on.
    func openSessionFromOutside(conversationID: Int) {
        let route = Route.conversation(conversationID)
        lastOpenedConversationID = conversationID
        // About something new: open at the latest message.
        sessions.requestOpenAtLatest(conversationID: conversationID)
        if isCompact {
            let tab: AppTab = selectedTab == .settings ? .activity : selectedTab
            var stack = paths[tab] ?? []
            if let first = stack.firstIndex(where: \.isSession) { stack.removeSubrange(first...) }
            stack.append(route)
            selectedTab = tab
            paths[tab] = stack
        } else {
            if sidebarSection == nil { sidebarSection = .activity }
            open(route)
        }
    }

    /// A waiting item from "Waiting for you": its session (a sub-agent's
    /// parent) at the latest message, where the waiting card sits above the
    /// message bar. Back returns to the list.
    func openPending(_ item: PendingItem) {
        sessions.requestOpenAtLatest(conversationID: item.rootConversationId)
        open(.conversation(item.rootConversationId))
    }

    /// Open a fork that just happened. From a list it opens on top of the
    /// list, so Back returns there. From the session it was taken from, the
    /// original goes under it (after an in-place fork that is the sibling row
    /// now holding the original history), so Back returns to the original.
    /// On iPad it fills the detail column.
    func openFork(_ outcome: ForkOutcome, from origin: ForkOrigin) {
        let fork = Route.conversation(outcome.forkConversationID)
        lastOpenedConversationID = outcome.forkConversationID
        guard isCompact else {
            pendingNewSession = nil
            selectedConversationID = outcome.forkConversationID
            return
        }
        var path = paths[selectedTab] ?? []
        if case .session(let sourceID) = origin, let index = path.lastIndex(of: .conversation(sourceID)) {
            path.removeSubrange(index...)
            path.append(.conversation(outcome.originalConversationID))
            path.append(fork)
        } else if path.last != fork {
            path.append(fork)
        }
        paths[selectedTab] = path
    }

    // MARK: - Chats list

    /// The session list of `server`, shared by its space pages and the
    /// group screens pushed from them (one per server, kept across server
    /// switches so a page never reloads to show).
    func sessionListModel(server: ServerProfile, client: CodegClient) -> SessionListViewModel {
        spaces.listModel(for: server, client: client)
    }

    /// Open a session from a space page: its server is selected first when
    /// it isn't (the page settles on it, as from the server menu).
    func openFromSpace(_ page: SpacePage, conversationID: Int) {
        if selectedServerID != page.server.id { spaces.settle(on: page.key) }
        open(.conversation(conversationID))
    }

    /// A waiting item from a space page's "Waiting for you".
    func openPendingFromSpace(_ page: SpacePage, item: PendingItem) {
        if selectedServerID != page.server.id { spaces.settle(on: page.key) }
        openPending(item)
    }

    /// A folder card's full list from a space page.
    func openGroupFromSpace(_ page: SpacePage, group: SessionGroup) {
        if selectedServerID != page.server.id { spaces.settle(on: page.key) }
        open(.sessionGroup(group))
    }

    // MARK: - Transcript cache

    /// Drop cached transcripts of servers that are gone or whose URL or token
    /// changed: each server's folder is named after its endpoint and token.
    func pruneTranscriptCache() {
        let clients = serverStore.servers.map { serverStore.client(for: $0) }
        // A token the Keychain can't give right now (a launch before the
        // first unlock) is not a changed token: keep everything until it can.
        guard !clients.contains(where: { $0 == nil }) else { return }
        let keep = Set(clients.compactMap { $0 }.map(TranscriptCache.serverKey(for:)))
        // Reading positions are keyed the same way.
        readingPositions?.removeServers(except: keep)
        guard let cache = sessions.transcriptCache else { return }
        Task { await cache.removeServers(except: keep) }
    }

    /// Activity refreshed: cache the sessions that just finished a turn.
    private func activityRefreshed() {
        forgetAlternatives()
        guard let client = selectedClient() else { return }
        prefetcher.activityRefreshed(client: client,
                                     shown: activity.running + activity.recent,
                                     excluding: sessions.heldConversationIDs)
    }

    // MARK: - Server-scoped resets

    /// Conversation, folder, and route identities are all endpoint-local.
    /// Dropped when the selected server changes…
    private func resetServerScopedState() {
        forgetAlternatives()
        selectedConversationID = nil
        lastOpenedConversationID = nil
        pendingNewSession = nil
        paths = [:]
        settingsPath = []
        contentPath = []
        activity.reset()
        sessions.removeAll()
        prefetcher.reset()
        AttentionStore.shared.clear()
        pending.reset()
    }

    /// …and when the selected server is edited in place (same UUID, new
    /// URL/token) — the old endpoint's IDs may not exist on the new one.
    func selectedServerEndpointChanged() {
        resetServerScopedState()
        pruneTranscriptCache()
    }
}

/// Resumes a continuation once, whichever of its callers comes first.
private final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Never>?

    init(_ continuation: CheckedContinuation<Void, Never>) {
        self.continuation = continuation
    }

    func resume() {
        let waiting = lock.withLock { () -> CheckedContinuation<Void, Never>? in
            defer { continuation = nil }
            return continuation
        }
        waiting?.resume()
    }
}
