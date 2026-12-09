import SwiftUI

/// App shell (`ShellLayout`):
/// - **Tabs** (iPhone in every orientation, a narrow iPad window): an iOS 26
///   Liquid Glass `TabView` — Chats · Folders · Activity · Search · Settings,
///   all in one glass capsule (Search is a plain tab, not a detached search
///   pill). Running tasks surface as a badge on the Activity tab. The current
///   server is switched from the Chats title menu, and from Activity's, which
///   also offers All Servers; opening a session pushes the detail (hiding the
///   tab bar).
/// - **Split** (a regular-width iPad): a three-column `NavigationSplitView`
///   whose sidebar is the source list (Chats / Folders / Activity), with the
///   same server title menu and a gear that presents Settings as a sheet.
///
/// First launch with no saved servers shows the onboarding screen instead.
struct RootView: View {
    @State private var model: AppModel
    @State private var appearance = AppearanceStore()
    @State private var language = LanguageStore()
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    /// Pairs a Chats card with the group list it opens (zoom transition).
    @Namespace private var chatsCardNamespace
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.scenePhase) private var scenePhase
    /// A session screen is shown, as the pending list's socket goes by. Not
    /// changed while the app is inactive (Control Center, the notification
    /// shade over it), when the screen says it isn't looked at for a moment:
    /// that flip restarted the pending list's load and socket twice.
    @State private var sessionOnScreen = false
    /// The app went to the background since it was last active.
    @State private var wasInBackground = false

    /// `model` is injected by tests; the app makes its own.
    init(model: AppModel? = nil) {
        _model = State(initialValue: model ?? AppModel())
    }

    /// The tab shell or the split view; on iPhone always the tabs.
    private var usesTabs: Bool {
        ShellLayout.usesTabs(idiom: UIDevice.current.userInterfaceIdiom, horizontalSizeClass: horizontalSizeClass)
    }

    var body: some View {
        Group {
            if model.serverStore.servers.isEmpty {
                OnboardingView(store: model.serverStore) { profile in
                    model.selectedServerID = profile.id
                }
            } else if usesTabs {
                compactShell
                    // An iPhone in landscape reports a regular width; the tab
                    // shell's screens keep their compact layout there, so
                    // nothing inside it is rebuilt by a rotation.
                    .environment(\.horizontalSizeClass, .compact)
            } else {
                splitShell
            }
        }
        // "Move to Project…" from a session row or a session's ⋯ menu, and
        // the banner after a move (inside the tint and environment below,
        // which the sheet takes).
        .modifier(SessionMoveSheetHost(actions: model.actions, activity: model.activity))
        .tint(Theme.accent)
        // "Notification Sound…" from a session row, a folder row or a
        // session's ⋯ menu (inside the environment below, which the sheet
        // takes).
        .modifier(NotificationSoundSheetHost(actions: model.actions))
        // Theme: the accent palette flows through a bridged UIKit trait so every
        // `Theme.accent` recolors live; mode drives light/dark/system. The store
        // is also placed in the environment so the Settings screen can edit it.
        // Applied on the outermost Group so sheets and the activity `.task`
        // inherit it. No `.id(...)` — accent/mode changes must not tear down
        // live SessionDetail streams.
        .environment(\.codegAccent, appearance.accent)
        .environment(appearance)
        // Forking and the session rows' long-press actions.
        .environment(model.actions)
        // The Chats filter's "Search messages for …".
        .environment(\.openMessageSearch, OpenMessageSearchAction { model.openSearch(query: $0) })
        // App display language: overriding `\.locale` re-resolves every
        // `LocalizedStringKey` live (no `.id(...)` teardown, so live streams
        // survive). `.system` hands back the device locale (a no-op override).
        .environment(language)
        .environment(\.locale, language.locale)
        .preferredColorScheme(appearance.mode.colorScheme)
        .onOpenURL { model.handle(url: $0) }
        .onChange(of: usesTabs, initial: true) { old, tabs in
            model.setLayout(compact: tabs, initial: old == tabs)
        }
        // If the selected server is edited in place (same UUID, new endpoint),
        // its conversation/folder IDs may no longer be valid — drop them.
        // (Switching servers is handled by AppModel.selectedServerID.didSet.)
        .onChange(of: model.selectedServer?.urlString) { _, _ in
            model.selectedServerEndpointChanged()
        }
        // App-wide activity pulse: feeds the Activity tab, its sidebar badge,
        // and the bottom running bar. Restarts when the scene activates or the
        // server identity/endpoint changes; pauses in the background.
        .task(id: activityPulseID) {
            guard isInFront else { return }
            await model.activity.autoRefresh(client: model.selectedClient())
        }
        // Activity's All Servers: a pulse for each other server, at the same
        // cadence, only while it is chosen and the app is in front. The
        // selected server's stays the one above.
        .task(id: allServersPulseID) {
            guard isInFront, model.activityShowsAllServers else { return }
            await model.allServers.run(others: model.otherServerClients())
        }
        // What waits on the user ("Waiting for you" and the icon badge):
        // loaded and followed while the app is in front. A session on screen
        // keeps event sockets of its own, which hand the events over;
        // otherwise the store keeps one.
        .task(id: pendingTaskID) {
            guard isInFront else { return }
            await model.pending.run(client: model.selectedClient(), serverProfileID: model.selectedServerID,
                                    ownSocket: !sessionOnScreen)
        }
        .onChange(of: PresenceTracker.shared.visible == nil, initial: true) { _, none in
            if scenePhase != .inactive { sessionOnScreen = !none }
        }
        // Which fork endpoints the server has, and whether it moves sessions,
        // checked once per server, so a fork the server can't take is greyed
        // out, and Move to Project… hidden, before either is tapped.
        // Also who the server is (for `codeg://` links naming it) and whether
        // it sends history pictures as previews.
        .task(id: "\(activityPulseID)|fork") {
            guard isInFront, let client = model.selectedClient() else { return }
            await model.actions.probeServerCapabilities(client: client)
            await model.learnSelectedServerIdentity()
        }
        .sheet(isPresented: $model.serversSheetPresented) {
            ManageServersSheet(store: model.serverStore, selectedServerID: $model.selectedServerID)
        }
        // A fork, from a list row, the session's ⋯ menu or a reply, while it
        // runs (resuming the session can take a few seconds), until the fork
        // opens …
        .overlay(alignment: .top) {
            if let fork = model.actions.inFlight {
                ForkProgressBanner(text: fork.progressText)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.25), value: model.actions.inFlight == nil)
        // … and why one didn't happen (or a row's Pin or Archive).
        .alert(model.actions.alert?.title ?? "", isPresented: Binding(
            get: { model.actions.alert != nil },
            set: { if !$0 { model.actions.alert = nil } }
        ), presenting: model.actions.alert) { _ in
            Button("OK", role: .cancel) { }
        } message: { alert in
            Text(verbatim: alert.message)
        }
        // A notification was tapped (also on a cold launch from it).
        .onAppear { openPendingPush() }
        .onChange(of: PushRouter.shared.pending) { _, _ in openPendingPush() }
        // Notice a permission change made in iOS Settings while away.
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { wasInBackground = true }
            // Back from the background, not from Control Center or the
            // notification shade (which only make the app inactive).
            if phase == .active, wasInBackground {
                wasInBackground = false
                PushRegistration.shared.refreshOnForeground()
                // Put the badge right: a push may have left another count.
                let selected = model.selectedServerID
                Task { await AppBadge.shared.refresh(skipping: selected) }
            }
        }
        // Down time only counts toward "Offline" while the app is in front.
        // Coming to the front (launch too) sends the Talk reports a Talk's end
        // kept: it ended offline, or iOS suspended the app before they went.
        .onChange(of: scenePhase, initial: true) { old, phase in
            LinkStatus.shared.setVisible(phase == .active)
            if phase == .active {
                sessionOnScreen = PresenceTracker.shared.visible != nil
                TalkReportStore.sendAllKeptSoon()
            }
            // Back from the background (launch too): a server that didn't
            // answer before is asked again now. Not after Control Center or
            // the notification shade, which only make the app inactive.
            if phase != .background, old == .background || old == phase {
                ServerReachability.appBecameActive()
            }
        }
    }

    private func openPendingPush() {
        guard PushRouter.shared.pending != nil, !model.serverStore.servers.isEmpty,
              let request = PushRouter.shared.take() else { return }
        model.setLayout(compact: usesTabs, initial: true)
        model.openFromPush(serverID: request.serverProfileID, conversationID: request.conversationID)
    }

    /// Identity for the pending list's `.task`: the activity pulse's, and
    /// whether a session is on screen (whose sockets then carry the events).
    private var pendingTaskID: String {
        "\(activityPulseID)|pending|\(!sessionOnScreen)"
    }

    /// The other servers to offer when the selected one doesn't answer.
    private var serverFallback: ServerFallback? {
        guard let server = model.selectedServer else { return nil }
        return ServerFallback(serverName: server.name, alternatives: model.reachableAlternatives,
                              switchTo: { model.selectedServerID = $0 })
    }

    /// The app is in front: active, or only inactive for a moment (Control
    /// Center, the notification shade, a system alert). The pulses keep
    /// going through such a moment and start over only when the app comes
    /// back from the background, where they stop.
    private var isInFront: Bool { scenePhase != .background }

    /// What the pulses' `.task` identities take from the scene: in front or
    /// in the background, never the inactive moments in between.
    private var frontPhase: String { isInFront ? "front" : "background" }

    /// Identity for the All Servers pulses' `.task`: the scene, the choice,
    /// every other server's identity and endpoint, and any edit to the saved
    /// servers or their tokens.
    private var allServersPulseID: String {
        let phase = frontPhase
        guard model.activityShowsAllServers else { return "\(phase)|one" }
        let others = model.serverStore.servers.filter { $0.id != model.selectedServerID }
            .map { "\($0.id.uuidString)@\($0.urlString)" }
        return "\(phase)|all|\(model.serversRevision)|\(others.joined(separator: ","))"
    }

    /// Identity for the activity poller's `.task` — composes everything that
    /// should restart the loop.
    private var activityPulseID: String {
        let server = model.selectedServerID?.uuidString ?? "none"
        let endpoint = model.selectedServer?.urlString ?? ""
        return "\(frontPhase)|\(server)|\(endpoint)"
    }

    // MARK: - Compact width: bottom tab shell

    private var compactShell: some View {
        // A plain, always-solid tab bar: no scroll-driven minimize and no bottom
        // accessory, so nothing ever reserves an empty platter above the tabs.
        // Running tasks surface as the Activity tab's badge instead.
        //
        // Search is a *plain* tab (no `role: .search`) so it lives inside the same
        // glass capsule as the others rather than detaching into its own floating
        // pill — five evenly-spaced tabs make the capsule span close to the
        // conversation-list width. Settings stays last (conventional).
        TabView(selection: tabSelection) {
            // Linear (outline) glyphs throughout — see `linearTabLabel`. iOS 26's
            // tab bar auto-fills any symbol with a `.fill` variant, which made
            // `message`/`folder`/`gearshape` read as solid color blocks; the
            // helper forces every icon to stay a stroke-only outline.
            Tab(value: AppTab.chats) {
                chatsTab
            } label: {
                linearTabLabel("Chats", "message")
            }
            Tab(value: AppTab.projects) {
                projectsTab
            } label: {
                linearTabLabel("Folders", "folder")
            }
            Tab(value: AppTab.activity) {
                activityTab
            } label: {
                linearTabLabel("Activity", "waveform")
            }
            // Running-task count rides the Activity tab as a badge (0 auto-hides),
            // every server's while All Servers is chosen.
            .badge(model.activityBadgeCount)
            Tab(value: AppTab.search) {
                searchTab
            } label: {
                linearTabLabel("Search", "magnifyingglass")
            }
            Tab(value: AppTab.settings) {
                settingsTab
            } label: {
                linearTabLabel("Settings", "gearshape")
            }
        }
    }

    /// The tab bar's selection. Every tap comes through here, also one on the
    /// tab that shows, which brings Activity to its newest end.
    private var tabSelection: Binding<AppTab> {
        Binding(get: { model.selectedTab }, set: { model.tapTab($0) })
    }

    /// A tab label that keeps its SF Symbol in the **outline** variant. iOS 26's
    /// tab bar otherwise auto-fills any symbol that has a `.fill` form — which
    /// made `message`/`folder`/`gearshape` render as solid color blocks (the
    /// stroke-only `waveform`/`magnifyingglass` were already linear). Overriding
    /// `symbolVariants` to `.none` *on the icon itself* keeps the set linear in
    /// every state; the same override on the enclosing `TabView` is ignored.
    private func linearTabLabel(_ title: LocalizedStringKey, _ systemImage: String) -> some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: systemImage)
                .environment(\.symbolVariants, .none)
        }
    }

    /// Binding into the per-tab typed route stack.
    private func navPath(_ tab: AppTab) -> Binding<[Route]> {
        Binding(
            get: { model.paths[tab, default: []] },
            set: { model.paths[tab] = $0 }
        )
    }

    private var chatsTab: some View {
        NavigationStack(path: navPath(.chats)) {
            chatsRoot
                .navigationDestination(for: Route.self) { route in
                    routeDestination(route)
                }
        }
    }

    @ViewBuilder
    private var chatsRoot: some View {
        Group {
            if let server = model.selectedServer, let client = model.serverStore.client(for: server) {
                SessionListView(
                    server: server,
                    client: client,
                    viewModel: model.sessionListModel(server: server, client: client),
                    selectedConversationID: $model.selectedConversationID,
                    onOpen: { model.open(.conversation($0)) },
                    onOpenGroup: { model.open(.sessionGroup($0)) },
                    cardNamespace: chatsCardNamespace,
                    onNewSession: { model.open(.newSession(NewSessionRequest())) },
                    // The big left title IS the switcher (tappable in place), so
                    // SessionListView owns the title menu here; no inlineLarge +
                    // toolbarTitleMenu on this Group anymore.
                    serverSwitcher: .init(
                        servers: model.serverStore.servers,
                        selection: $model.selectedServerID,
                        onManage: { model.serversSheetPresented = true }
                    ),
                    markedConversationID: model.markedConversationID,
                    pending: model.pending,
                    onOpenPending: { model.openPending($0) },
                    fallback: serverFallback
                )
                .id(server.id)
            } else if model.selectedServer != nil {
                ColumnPlaceholder(
                    icon: "key.slash",
                    title: "Server Unavailable",
                    message: "This server's token is missing. Edit the server to re-enter it.",
                    actionTitle: "Manage Servers",
                    action: { model.serversSheetPresented = true }
                )
                .navigationTitle(model.selectedServer?.name ?? "Codeg")
                .toolbarTitleDisplayMode(.inlineLarge)
                .toolbarTitleMenu { serverSwitcherMenu }
            } else {
                // No server selected (e.g. the active server was just deleted).
                // Server management now lives only in the title menu / this sheet
                // — Settings no longer lists servers — so offer it right here.
                ColumnPlaceholder(
                    icon: "bubble.left.and.bubble.right",
                    title: "No Server Selected",
                    message: "Choose a server, or add a new one.",
                    actionTitle: "Manage Servers",
                    action: { model.serversSheetPresented = true }
                )
                .navigationTitle("Codeg")
            }
        }
    }

    private var projectsTab: some View {
        NavigationStack(path: navPath(.projects)) {
            ProjectListView(
                activity: model.activity,
                client: model.selectedClient(),
                onOpenProject: { model.open(.project($0)) }
            )
            .id(model.selectedServerID)
            .navigationDestination(for: Route.self) { route in
                routeDestination(route)
            }
        }
    }

    private var activityTab: some View {
        let client = model.selectedClient()
        return NavigationStack(path: navPath(.activity)) {
            ActivityView(
                activity: model.activity,
                client: client,
                markedConversationID: model.markedConversationID,
                newestRequest: model.activityNewestRequest,
                onAwayFromNewest: { model.activityFeedAwayFromNewest = $0 },
                switcher: activitySwitcher(client: client),
                allServers: allServersSource,
                fallback: serverFallback,
                onOpen: { model.open(.conversation($0)) }
            )
            .navigationDestination(for: Route.self) { route in
                routeDestination(route)
            }
        }
    }

    private var settingsTab: some View {
        // Settings navigates over its own `SettingsLeaf` path (not the `Route`
        // stacks): `SettingsView` registers the `.navigationDestination(for:)`,
        // so value-based rows and `codeg://settings/<slug>` both push here.
        NavigationStack(path: $model.settingsPath) {
            SettingsView(store: model.serverStore, selectedServerID: $model.selectedServerID)
        }
    }

    private var searchTab: some View {
        NavigationStack(path: navPath(.search)) {
            // Not rebuilt per server: the results live in `model.search`, and
            // a result on another server selects it and opens on top of them.
            searchScreen(request: model.searchRequest, onRequestHandled: { model.searchRequestHandled($0) })
                .navigationDestination(for: Route.self) { route in
                    routeDestination(route)
                }
        }
    }

    /// The search (the Search tab, or pushed in the iPad's content column):
    /// every saved server or the selected one, each result opening on its
    /// own server.
    private func searchScreen(request: SearchRequest?,
                              onRequestHandled: ((SearchRequest) -> Void)?) -> some View {
        SearchView(
            model: model.search,
            targets: model.searchTargets(),
            scopeSwitch: searchScopeSwitch,
            selectedServerID: model.selectedServerID,
            markedConversationID: model.markedConversationID,
            request: request,
            onRequestHandled: onRequestHandled,
            onOpen: { model.openSearchResult($0, jump: $1) }
        )
    }

    /// "All Servers | <server>" over the search, with two or more servers.
    private var searchScopeSwitch: SearchScopeSwitch? {
        guard model.serverStore.servers.count > 1, let server = model.selectedServer else { return nil }
        return SearchScopeSwitch(selectedServerName: server.name, scope: $model.searchScope)
    }

    // MARK: - Regular width: three-column split

    private var splitShell: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SplitSidebar(model: model)
        } content: {
            NavigationStack(path: $model.contentPath) {
                contentRoot
                    .navigationDestination(for: Route.self) { route in
                        routeDestination(route)
                    }
            }
            .navigationSplitViewColumnWidth(min: 340, ideal: 400, max: 520)
        } detail: {
            detailColumn
        }
        .navigationSplitViewStyle(.balanced)
        .sheet(isPresented: $model.settingsSheetPresented) {
            SettingsSheet(
                store: model.serverStore,
                selectedServerID: $model.selectedServerID,
                path: $model.settingsPath
            )
        }
    }

    @ViewBuilder
    private var contentRoot: some View {
        switch model.sidebarSection {
        case .chats:
            if let server = model.selectedServer, let client = model.serverStore.client(for: server) {
                SessionListView(
                    server: server,
                    client: client,
                    viewModel: model.sessionListModel(server: server, client: client),
                    selectedConversationID: $model.selectedConversationID,
                    onOpenGroup: { model.open(.sessionGroup($0)) },
                    cardNamespace: chatsCardNamespace,
                    onNewSession: { model.open(.newSession(NewSessionRequest())) },
                    pending: model.pending,
                    onOpenPending: { model.openPending($0) },
                    fallback: serverFallback
                )
                .id(server.id)
            } else {
                ColumnPlaceholder(
                    icon: "bubble.left.and.bubble.right",
                    title: "No Server Selected",
                    message: "Choose a server from the sidebar's title menu."
                )
            }
        case .projects:
            ProjectListView(
                activity: model.activity,
                client: model.selectedClient(),
                onOpenProject: { model.open(.project($0)) }
            )
            .id(model.selectedServerID)
        case .activity:
            let client = model.selectedClient()
            ActivityView(
                activity: model.activity,
                client: client,
                markedConversationID: model.markedConversationID,
                switcher: activitySwitcher(client: client),
                allServers: allServersSource,
                fallback: serverFallback,
                onOpen: { model.open(.conversation($0)) }
            )
        case nil:
            ColumnPlaceholder(
                icon: "sidebar.left",
                title: "Nothing Selected",
                message: "Choose a section in the sidebar."
            )
        }
    }

    @ViewBuilder
    private var detailColumn: some View {
        if let server = model.selectedServer,
           let client = model.serverStore.client(for: server),
           let pending = model.pendingNewSession {
            draftScreen(server: server, client: client, request: pending)
        } else if let server = model.selectedServer,
                  let client = model.serverStore.client(for: server),
                  let conversationID = model.selectedConversationID {
            sessionScreen(server: server, client: client, conversationID: conversationID)
        } else {
            ColumnPlaceholder(
                icon: "sparkles",
                title: "Select a Session",
                message: "Pick a session to view its messages and reply to the agent."
            )
        }
    }

    // MARK: - Shared destinations

    /// The single registry mapping `Route`s to screens — every stack (each
    /// compact tab, the iPad content column) registers this, so deep links and
    /// cross-tab opens behave identically everywhere. The tab-bar hide is a
    /// harmless no-op outside a `TabView`.
    @ViewBuilder
    private func routeDestination(_ route: Route) -> some View {
        if let server = model.selectedServer, let client = model.serverStore.client(for: server) {
            switch route {
            case .conversation(let id):
                sessionScreen(server: server, client: client, conversationID: id)
                    .toolbar(.hidden, for: .tabBar)
            case .newSession(let request):
                draftScreen(server: server, client: client, request: request)
                    .toolbar(.hidden, for: .tabBar)
            case .sessionGroup(let group):
                SessionGroupView(
                    group: group,
                    viewModel: model.sessionListModel(server: server, client: client),
                    markedID: model.markedConversationID,
                    onOpen: { model.open(.conversation($0)) }
                )
                .navigationTransition(.zoom(sourceID: group.transitionID, in: chatsCardNamespace))
            case .search(let query):
                searchScreen(request: SearchRequest(id: 0, query: query), onRequestHandled: nil)
            case .project(let id):
                ProjectDetailView(
                    client: client,
                    folderID: id,
                    activity: model.activity,
                    onNewSession: { model.open(.newSession(NewSessionRequest(preselectedFolderID: $0.id))) }
                )
                .id("\(server.id)|folder-\(id)")
            }
        } else {
            ColumnPlaceholder(
                icon: "key.slash",
                title: "Server Unavailable",
                message: "This server's token is missing. Edit the server to re-enter it."
            )
        }
    }

    /// A conversation's screen, with its model from the store: the same model
    /// whichever stack or column shows it, so a rebuilt screen (an iPad
    /// layout change) keeps its transcript, draft, live turn and socket.
    private func sessionScreen(server: ServerProfile, client: CodegClient, conversationID: Int) -> some View {
        let target = SessionModelStore.Target.conversation(conversationID)
        return SessionDetailView(
            server: server, client: client,
            model: model.sessions.model(server: server, client: client, conversationID: conversationID),
            lease: model.sessions.lease(server: server, client: client, target: target),
            onOpenSession: { model.open(.newSession($0)) }
        )
        // A new screen (and model) for another conversation, server, or token,
        // so it never streams against a stale CodegClient after an in-place
        // server edit / token rotation.
        .id("\(server.id)|\(conversationID)|\(client.token.hashValue)")
    }

    private func draftScreen(server: ServerProfile, client: CodegClient, request: NewSessionRequest) -> some View {
        SessionDetailView(
            server: server, client: client,
            model: model.sessions.model(server: server, client: client, draft: request),
            lease: model.sessions.lease(server: server, client: client, target: .draft(request.id)),
            onOpenSession: { model.open(.newSession($0)) }
        )
        .id(request.id)
    }

    // MARK: - Activity's servers

    /// Activity's title menu (both shells): with two or more servers, or
    /// when no server can be shown (to pick one, or manage them). One
    /// working server keeps the plain title.
    private func activitySwitcher(client: CodegClient?) -> ActivitySwitcher? {
        let servers = model.serverStore.servers
        guard servers.count > 1 || client == nil else { return nil }
        return ActivitySwitcher(
            servers: servers,
            choice: $model.activityChoice,
            onManage: { model.serversSheetPresented = true }
        )
    }

    /// The All Servers feed's data and actions, while it is chosen.
    private var allServersSource: AllServersSource? {
        guard model.activityShowsAllServers else { return nil }
        return AllServersSource(
            model: model.allServers,
            servers: model.serverStore.servers,
            selectedServerID: model.selectedServerID,
            onOpen: { model.openActivityRow($0) },
            onRefresh: { await model.refreshAllServersActivity() }
        )
    }

    // MARK: - Server switcher

    /// Title menu shared by the compact Chats root and the iPad sidebar: pick
    /// among saved servers (checkmark via Picker) or open management.
    @ViewBuilder
    private var serverSwitcherMenu: some View {
        Picker("Server", selection: $model.selectedServerID) {
            ForEach(model.serverStore.servers) { server in
                Text(server.name).tag(Optional(server.id))
            }
        }
        Divider()
        // Plain text (no icon): menu button icons render on the trailing edge,
        // which would sit opposite the picker's leading checkmarks.
        Button("Manage Servers…") {
            model.serversSheetPresented = true
        }
    }
}

// MARK: - iPad sidebar

/// The split view's source list: Chats / Projects / Activity, the server title
/// menu, and a gear presenting Settings as a sheet. (Settings was previously
/// unreachable on iPad.)
private struct SplitSidebar: View {
    @Bindable var model: AppModel

    var body: some View {
        List(selection: $model.sidebarSection) {
            Label("Chats", systemImage: "message")
                .tag(SidebarSection.chats)
            Label("Folders", systemImage: "folder")
                .tag(SidebarSection.projects)
            Label("Activity", systemImage: "waveform")
                .tag(SidebarSection.activity)
                .badge(model.activityBadgeCount)
        }
        .navigationTitle(model.selectedServer?.name ?? "Codeg")
        .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 320)
        .toolbarTitleMenu {
            Picker("Server", selection: $model.selectedServerID) {
                ForEach(model.serverStore.servers) { server in
                    Text(server.name).tag(Optional(server.id))
                }
            }
            Divider()
            Button("Manage Servers…") {
                model.serversSheetPresented = true
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    model.settingsPath = []
                    model.settingsSheetPresented = true
                } label: {
                    Image(systemName: "gearshape")
                }
                .tint(Theme.accent)
                .accessibilityLabel("Settings")
            }
        }
    }
}

// MARK: - Sheets

/// Server management presented from the title menu — `ServerListView` wrapped
/// in its own stack with a Done button.
private struct ManageServersSheet: View {
    let store: ServerStore
    @Binding var selectedServerID: ServerProfile.ID?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ServerListView(store: store, selectedServerID: $selectedServerID)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                            .fontWeight(.semibold)
                            .tint(Theme.accent)
                    }
                }
        }
    }
}

/// Settings presented as a sheet on iPad (compact has its own tab).
private struct SettingsSheet: View {
    let store: ServerStore
    @Binding var selectedServerID: ServerProfile.ID?
    /// Same `[SettingsLeaf]` path the compact tab uses, so a `codeg://settings/<slug>`
    /// deep link opens the sheet already pushed to that pane on iPad too.
    @Binding var path: [SettingsLeaf]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack(path: $path) {
            SettingsView(store: store, selectedServerID: $selectedServerID)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                            .fontWeight(.semibold)
                            .tint(Theme.accent)
                    }
                }
        }
    }
}

/// "Forking “Title”…" with a spinner at the top of the screen while a fork
/// runs, whichever screen it was taken from (``ForkInFlight/progressText``).
private struct ForkProgressBanner: View {
    let text: String

    var body: some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
            Text(verbatim: text)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: Capsule())
        .padding(.horizontal, 24)
        .padding(.top, 6)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }
}

/// Empty-column backdrop with a centered hint, used when nothing is selected.
struct ColumnPlaceholder: View {
    let icon: String
    let title: LocalizedStringKey
    let message: LocalizedStringKey
    /// Optional call-to-action (e.g. "Manage Servers" when no server is selected).
    var actionTitle: LocalizedStringKey? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        ZStack {
            CodegBackground()
            EmptyStateView(icon: icon, title: title, message: message, actionTitle: actionTitle, action: action)
        }
    }
}

#Preview {
    RootView().preferredColorScheme(.dark)
}
