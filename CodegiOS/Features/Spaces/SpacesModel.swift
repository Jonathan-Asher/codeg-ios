import Foundation
import Observation

// MARK: - Requests the pager's sheets show

/// Create a space on `server`, or edit `space`.
struct SpaceEditorRequest: Identifiable, Equatable {
    let id = UUID()
    let server: UUID
    /// Nil: a new space.
    let space: SpaceInfo?
}

/// "Move to Space…" (a session on a space page) or "Add to Space…" (one no
/// space holds): the spaces of the session's server to pick from.
struct SpacePickerRequest: Identifiable, Equatable {
    enum Mode: Equatable {
        /// Out of space `from` into the one picked.
        case move(from: Int)
        case add
    }

    let id = UUID()
    let server: UUID
    let conversation: ConversationSummary
    let mode: Mode
}

/// "Remove from Space", waiting for its confirmation.
struct SpaceRemovalRequest: Identifiable, Equatable {
    let id = UUID()
    let server: UUID
    let conversation: ConversationSummary
    let space: SpaceInfo
}

/// What a session row's long-press menu offers for spaces.
struct SpaceRowMenu {
    /// "Move to Space…": out of the page's space.
    var move: (() -> Void)?
    /// "Add to Space…": a session no space holds.
    var add: (() -> Void)?
    /// "Remove from <space>": closes its tab on the computer.
    var remove: (() -> Void)?
    var spaceName: String?
}

// MARK: - The model

/// The Sessions tab's spaces: every saved server's spaces and their tab
/// sets, the page shown, and the changes the phone makes to them.
///
/// Every page renders from memory: each server's spaces and tabs (saved on
/// disk too, ``SpacesCache``, so the first frame after a launch has every
/// page) and its session list (one ``SessionListViewModel`` per server, from
/// its saved copy at once). They're brought up to date in the background:
/// the server's change events (`spaces://changed`, `space-tabs://changed`,
/// `tabs://changed`) through any event socket the app has open to it, and a
/// refresh when the pager appears, comes to the front, every 30 s while it
/// shows, and on pull to refresh.
///
/// The page you settle on selects its server, as the old server title menu
/// did, so the rest of the app (Folders, a new task, the rows' actions,
/// "Waiting for you") follows what you look at. Opening a session never
/// changes the desktop's tabs.
@MainActor
@Observable
final class SpacesModel {
    struct ServerState: Equatable {
        /// True once listed, false for a server without spaces, nil unknown.
        var supported: Bool?
        /// In the server's order.
        var spaces: [SpaceInfo] = []
        /// By space id.
        var tabs: [Int: SpaceTabsSnapshot] = [:]
        /// When the spaces shown came from the server (or the saved copy's date).
        var loadedAt: Date?
        /// What's shown is the saved copy: nothing came from the server yet.
        var fromSavedCopy = false
        /// The last refresh got no answer.
        var unreachable = false

        var info: ServerSpacesInfo { ServerSpacesInfo(supported: supported, spaces: spaces) }
        var defaultSpace: SpaceInfo? { spaces.first(where: \.isDefault) }
    }

    private(set) var states: [UUID: ServerState] = [:]

    /// The page settled on, remembered on this device.
    private(set) var currentKey: SpacePageKey?
    /// A page to scroll to that the finger didn't choose (a dot, the space
    /// list, another server selected elsewhere), with a counter so the same
    /// page asked twice still scrolls.
    private(set) var jumpRequest: (key: SpacePageKey, serial: Int, animated: Bool)?

    // Sheets
    var listPresented = false
    var editor: SpaceEditorRequest?
    var picker: SpacePickerRequest?
    var removal: SpaceRemovalRequest?

    @ObservationIgnored weak var app: AppModel?
    @ObservationIgnored let serverStore: ServerStore
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let cache: SpacesCache?
    @ObservationIgnored var snapshotCache: ServerSnapshotCache?
    @ObservationIgnored var connectivity: ConnectivityMonitor?
    /// One session list per server, by server: endpoint and model.
    @ObservationIgnored private var lists: [UUID: (endpoint: String, model: SessionListViewModel)] = [:]
    /// The last page shown per server, for coming back to it.
    @ObservationIgnored private var lastKeyByServer: [UUID: SpacePageKey] = [:]
    @ObservationIgnored private var jumpSerial = 0
    /// Refreshes under way, by server.
    @ObservationIgnored private var refreshing: [UUID: Task<Void, Never>] = [:]
    /// New sessions started from a space page, until they exist: by draft
    /// id, the server and space to add them to.
    @ObservationIgnored private var pendingAppends: [UUID: (server: UUID, space: Int)] = [:]
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    /// Builds clients (tests inject the mock server's).
    @ObservationIgnored var makeClient: (@MainActor (ServerProfile) -> CodegClient?)?

    static let currentKeyDefaultsKey = "codeg.spaces.currentPage"
    static let lastKeysDefaultsKey = "codeg.spaces.lastPageByServer"
    /// The cadence of the background refresh while the pager shows.
    static let pulseInterval: Duration = .seconds(30)

    init(serverStore: ServerStore, defaults: UserDefaults = .standard, cache: SpacesCache? = .shared,
         listensToEvents: Bool = true) {
        self.serverStore = serverStore
        self.defaults = defaults
        self.cache = cache
        if let data = defaults.data(forKey: Self.currentKeyDefaultsKey) {
            currentKey = try? JSONDecoder().decode(SpacePageKey.self, from: data)
        }
        if let data = defaults.data(forKey: Self.lastKeysDefaultsKey),
           let saved = try? JSONDecoder().decode([String: SpacePageKey].self, from: data) {
            for (id, key) in saved { if let uuid = UUID(uuidString: id) { lastKeyByServer[uuid] = key } }
        }
        loadSaved()
        if listensToEvents { listen() }
        observers.append(NotificationCenter.default.addObserver(
            forName: .conversationsDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.conversationsChanged() }
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: .foldersDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshSelectedList() }
        })
    }

    // MARK: - Servers and clients

    func client(for server: ServerProfile) -> CodegClient? {
        if let makeClient { return makeClient(server) }
        return serverStore.client(for: server)
    }

    func server(_ id: UUID) -> ServerProfile? {
        serverStore.servers.first { $0.id == id }
    }

    func state(_ server: UUID) -> ServerState {
        states[server] ?? ServerState()
    }

    var selectedServerID: UUID? { app?.selectedServerID }

    // MARK: - Pages

    /// Every page, in order (``SpacePaging/pages(servers:info:)``).
    var pages: [SpacePage] {
        SpacePaging.pages(servers: serverStore.servers) { self.states[$0]?.info }
    }

    /// The page to show now: the remembered one, or where it went.
    var shownKey: SpacePageKey? {
        let pages = self.pages
        if let currentKey, let resolved = SpacePaging.resolve(currentKey, in: pages) { return resolved }
        if let selected = selectedServerID,
           let landing = SpacePaging.landing(server: selected, remembered: lastKeyByServer[selected], in: pages) {
            return landing
        }
        return pages.first?.key
    }

    func page(_ key: SpacePageKey) -> SpacePage? {
        pages.first { $0.key == key }
    }

    /// The finger settled on `key` (or a jump arrived there): remember it,
    /// and select its server.
    func settle(on key: SpacePageKey) {
        if currentKey != key {
            currentKey = key
            if let data = try? JSONEncoder().encode(key) { defaults.set(data, forKey: Self.currentKeyDefaultsKey) }
        }
        lastKeyByServer[key.server] = key
        let saved = Dictionary(uniqueKeysWithValues: lastKeyByServer.map { ($0.key.uuidString, $0.value) })
        if let data = try? JSONEncoder().encode(saved) { defaults.set(data, forKey: Self.lastKeysDefaultsKey) }
        if let app, app.selectedServerID != key.server, server(key.server) != nil {
            app.selectedServerID = key.server
        }
    }

    /// Show `key` (a dot, the space list): scrolls there, then settles.
    func show(_ key: SpacePageKey, animated: Bool = true) {
        jumpSerial += 1
        jumpRequest = (key, jumpSerial, animated)
        settle(on: key)
    }

    /// The app's selected server changed. When the pager didn't do it (a
    /// notification, a link, the iPad's server menu), it goes to that
    /// server's page.
    func selectedServerChanged(to server: UUID?) {
        for (id, entry) in lists { entry.model.setPublishesAttention(id == server) }
        if let server, let model = lists[server]?.model { AttentionStore.shared.update(model.attention) }
        guard let server, shownKey?.server != server else { return }
        if let landing = SpacePaging.landing(server: server, remembered: lastKeyByServer[server], in: pages) {
            show(landing, animated: false)
        }
    }

    // MARK: - Session lists

    /// The session list of `server`, made on first use, shared by its pages,
    /// the group lists pushed from them, and (for the selected server) the
    /// app-wide attention.
    func listModel(for server: ServerProfile) -> SessionListViewModel? {
        guard let client = client(for: server) else { return nil }
        return listModel(for: server, client: client)
    }

    func listModel(for server: ServerProfile, client: CodegClient) -> SessionListViewModel {
        let endpoint = ServerSnapshotLoader.key(for: client)
        if let entry = lists[server.id] {
            if entry.endpoint != endpoint {
                lists[server.id] = (endpoint, entry.model)
                Task { await entry.model.reload(client: client) }
            }
            return entry.model
        }
        let model = SessionListViewModel(client: client)
        let selected = server.id == selectedServerID
        model.useServices(snapshotCache: snapshotCache, connectivity: connectivity,
                          linkStatus: selected ? .shared : nil)
        model.setPublishesAttention(selected)
        lists[server.id] = (endpoint, model)
        return model
    }

    /// The list of `server` if one was made.
    func existingListModel(_ server: UUID) -> SessionListViewModel? { lists[server]?.model }

    /// Make every server's list and load it (its saved copy at once).
    func loadLists() {
        for server in serverStore.servers {
            guard let client = client(for: server) else { continue }
            let model = listModel(for: server, client: client)
            if !model.hasLoaded, !model.isBusy {
                Task { await model.reload(client: client) }
            }
        }
    }

    /// Forget lists and states of servers that are gone.
    func pruneServers() {
        let ids = Set(serverStore.servers.map(\.id))
        for id in lists.keys where !ids.contains(id) { lists[id] = nil }
        for id in states.keys where !ids.contains(id) { states[id] = nil }
    }

    private func conversationsChanged() {
        refreshSelectedList()
        appendNewSessions()
    }

    private func refreshSelectedList() {
        guard let id = selectedServerID, let model = lists[id]?.model else { return }
        Task { await model.refresh() }
    }

    // MARK: - Content

    /// The sessions a server's list has, by id.
    func conversations(_ server: UUID) -> [Int: ConversationSummary] {
        guard let model = lists[server]?.model else { return [:] }
        return Dictionary(model.conversations.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// What a space page lists.
    func content(of page: SpacePage) -> SpacePageContent {
        guard let space = page.space else { return SpacePageContent() }
        let tabs = state(page.server.id).tabs[space.id]?.tabs ?? []
        return SpacePageContent.make(tabs: tabs, conversations: conversations(page.server.id))
    }

    /// The sessions no space holds (the Default page's lower part).
    func sessionsInAnySpace(_ server: UUID) -> Set<Int> {
        SpaceMembership.sessionsInAnySpace(state(server).tabs)
    }

    /// What waits on the user for one session: the selected server's
    /// app-wide store, another server's own snapshot.
    func attention(_ server: UUID, _ conversationID: Int) -> String? {
        if server == selectedServerID { return AttentionStore.shared.kind(for: conversationID) }
        return lists[server]?.model.attention[conversationID]
    }

    /// A page's marks: its sessions working, and waiting for the user.
    func badges(of page: SpacePage) -> SpaceBadges {
        badges(for: [page])[page.key] ?? SpaceBadges()
    }

    /// Every page's marks, reading each server's list once.
    func badges(for pages: [SpacePage]) -> [SpacePageKey: SpaceBadges] {
        var result: [SpacePageKey: SpaceBadges] = [:]
        var lists: [UUID: [Int: ConversationSummary]] = [:]
        let roots = Set(app?.pending.visibleItems.map(\.rootConversationId) ?? [])
        for page in pages {
            let server = page.server.id
            let all = lists[server] ?? conversations(server)
            lists[server] = all
            let ids: Set<Int>
            if let space = page.space {
                ids = SpaceMembership.sessionIDs(page: space, tabs: state(server).tabs, allSessions: Array(all.keys))
            } else {
                ids = Set(all.keys)
            }
            let waiting = server == selectedServerID ? roots.intersection(ids) : []
            result[page.key] = SpaceBadges.of(ids.compactMap { all[$0] }, attention: { self.attention(server, $0) },
                                              waitingRoots: waiting)
        }
        return result
    }

    /// The waiting items a page of the selected server shows.
    func waitingItems(on page: SpacePage) -> [PendingItem] {
        guard page.server.id == selectedServerID, let pending = app?.pending else { return [] }
        guard let space = page.space else { return pending.visibleItems }
        let tabs = state(page.server.id).tabs
        return pending.visibleItems.filter { SpaceMembership.shows(item: $0.rootConversationId, on: space, tabs: tabs) }
    }

    /// The long-press space items for a session row on `page`.
    func rowMenu(for conversation: ConversationSummary, on page: SpacePage, inTabs: Bool) -> SpaceRowMenu? {
        guard let space = page.space else { return nil }
        let server = page.server.id
        let others = state(server).spaces.filter { $0.id != space.id }
        if inTabs {
            return SpaceRowMenu(
                move: others.isEmpty ? nil : { [weak self] in
                    self?.picker = SpacePickerRequest(server: server, conversation: conversation,
                                                      mode: .move(from: space.id))
                },
                add: nil,
                remove: { [weak self] in
                    self?.removal = SpaceRemovalRequest(server: server, conversation: conversation, space: space)
                },
                spaceName: space.name
            )
        }
        return SpaceRowMenu(
            move: nil,
            add: { [weak self] in
                self?.picker = SpacePickerRequest(server: server, conversation: conversation, mode: .add)
            },
            remove: nil,
            spaceName: nil
        )
    }

    // MARK: - Loading

    private func loadSaved() {
        guard let cache else { return }
        for server in serverStore.servers {
            guard let client = client(for: server),
                  let saved = cache.load(serverKey: TranscriptCache.serverKey(for: client)) else { continue }
            var state = ServerState()
            state.supported = saved.supported
            state.spaces = SpaceInfo.sorted(saved.spaces)
            state.tabs = saved.tabs
            state.loadedAt = saved.savedAt
            state.fromSavedCopy = true
            states[server.id] = state
        }
    }

    private func save(_ server: UUID) {
        guard let cache, let profile = self.server(server), let client = client(for: profile),
              let state = states[server], let supported = state.supported else { return }
        cache.save(SavedSpaces(supported: supported, spaces: state.spaces, tabs: state.tabs,
                               savedAt: state.loadedAt ?? Date()),
                   serverKey: TranscriptCache.serverKey(for: client))
    }

    /// Bring every server's spaces up to date at once.
    func refreshAll() async {
        await withTaskGroup(of: Void.self) { group in
            for server in serverStore.servers {
                group.addTask { await self.refresh(server.id) }
            }
        }
    }

    /// Bring one server's spaces up to date: the list, then the tab sets
    /// whose version moved (all of them the first time). A refresh under way
    /// is joined.
    func refresh(_ serverID: UUID) async {
        if let running = refreshing[serverID] {
            await running.value
            return
        }
        let task = Task { await self.performRefresh(serverID) }
        refreshing[serverID] = task
        await task.value
        refreshing[serverID] = nil
    }

    private func performRefresh(_ serverID: UUID) async {
        guard let profile = server(serverID), let client = client(for: profile) else { return }
        let spaces: [SpaceInfo]
        do {
            spaces = try await withNetworkRetry { try await client.listSpaces() }
        } catch let error as APIError where error.isEndpointMissing {
            var state = self.state(serverID)
            state.supported = false
            state.spaces = []
            state.tabs = [:]
            state.loadedAt = Date()
            state.fromSavedCopy = false
            state.unreachable = false
            states[serverID] = state
            save(serverID)
            return
        } catch {
            if case APIError.transport = error { states[serverID, default: ServerState()].unreachable = true }
            return
        }
        let known = state(serverID).tabs
        let stale = spaces.filter { known[$0.id]?.version != $0.tabsVersion }
        var fetched: [Int: SpaceTabsSnapshot] = [:]
        var failed = false
        await withTaskGroup(of: (Int, SpaceTabsSnapshot?).self) { group in
            for space in stale {
                group.addTask { (space.id, try? await client.listSpaceTabs(spaceId: space.id)) }
            }
            for await (id, snapshot) in group {
                if let snapshot { fetched[id] = snapshot } else { failed = true }
            }
        }
        var state = self.state(serverID)
        state.supported = true
        state.spaces = SpaceInfo.sorted(spaces)
        let ids = Set(spaces.map(\.id))
        state.tabs = state.tabs.filter { ids.contains($0.key) }
        for (id, snapshot) in fetched where (state.tabs[id]?.version ?? -1) <= snapshot.version {
            state.tabs[id] = snapshot
        }
        state.loadedAt = Date()
        state.fromSavedCopy = failed && state.fromSavedCopy
        state.unreachable = false
        states[serverID] = state
        save(serverID)
    }

    /// While the pager shows and the app is in front: every server's spaces,
    /// and the lists of the servers that aren't selected (the selected one's
    /// follow the Activity pulse), every ``pulseInterval``.
    func pulse() async {
        while !Task.isCancelled {
            do { try await Task.sleep(for: Self.pulseInterval) } catch { return }
            await refreshAll()
            for server in serverStore.servers where server.id != selectedServerID {
                await lists[server.id]?.model.pulse()
            }
        }
    }

    /// Pull to refresh on a page: its server's spaces and list (and what
    /// waits on the user, for the selected one).
    func pullToRefresh(_ serverID: UUID) async {
        let list = lists[serverID]?.model
        async let spaces: Void = refresh(serverID)
        if let list { await list.refresh() }
        await spaces
        if serverID == selectedServerID { await app?.pending.refresh() }
    }

    // MARK: - Change events

    static let spacesChannel = "spaces://changed"
    static let spaceTabsChannel = "space-tabs://changed"
    static let defaultTabsChannel = "tabs://changed"
    static let channels = [spacesChannel, spaceTabsChannel, defaultTabsChannel]

    private func listen() {
        for channel in Self.channels {
            EventStream.setGlobalEventHandler({ [weak self] baseURL, channel, payload in
                Task { @MainActor [weak self] in self?.receive(channel: channel, payload: payload, from: baseURL) }
            }, channel: channel)
        }
    }

    /// The server a socket to `baseURL` belongs to.
    private func serverID(for baseURL: URL) -> UUID? {
        let target = baseURL.absoluteString
        return serverStore.servers.first { profile in
            guard let client = client(for: profile) else { return false }
            return client.baseURL.absoluteString == target
        }?.id
    }

    /// A change event from a socket to `baseURL`.
    func receive(channel: String, payload: Data, from baseURL: URL) {
        guard let serverID = serverID(for: baseURL) else { return }
        switch channel {
        case Self.spacesChannel:
            guard let event = try? CodegJSON.decoder.decode(SpacesChangedEvent.self, from: payload) else { return }
            applySpaces(event.spaces, server: serverID)
        case Self.spaceTabsChannel, Self.defaultTabsChannel:
            guard let event = try? CodegJSON.decoder.decode(SpaceTabsChangedEvent.self, from: payload) else { return }
            let spaceID = channel == Self.defaultTabsChannel ? state(serverID).defaultSpace?.id : event.spaceId
            guard let spaceID else { return }
            applyTabs(SpaceTabsSnapshot(version: event.version, tabs: event.tabs), space: spaceID, server: serverID)
        default:
            break
        }
    }

    /// A list of spaces from the server: shown, and the tab sets it says
    /// moved are read.
    func applySpaces(_ spaces: [SpaceInfo], server: UUID) {
        var state = self.state(server)
        state.supported = true
        state.spaces = SpaceInfo.sorted(spaces)
        let ids = Set(spaces.map(\.id))
        state.tabs = state.tabs.filter { ids.contains($0.key) }
        states[server] = state
        save(server)
        let stale = spaces.filter { (state.tabs[$0.id]?.version ?? -1) < $0.tabsVersion }
        guard !stale.isEmpty, let profile = self.server(server), let client = client(for: profile) else { return }
        Task {
            for space in stale {
                if let snapshot = try? await client.listSpaceTabs(spaceId: space.id) {
                    applyTabs(snapshot, space: space.id, server: server)
                }
            }
        }
    }

    /// A space's tab set from the server, unless a later one is in.
    func applyTabs(_ snapshot: SpaceTabsSnapshot, space: Int, server: UUID) {
        var state = self.state(server)
        guard state.spaces.isEmpty || state.spaces.contains(where: { $0.id == space }) else { return }
        if let known = state.tabs[space], known.version > snapshot.version { return }
        state.tabs[space] = snapshot
        if let index = state.spaces.firstIndex(where: { $0.id == space }) {
            state.spaces[index].tabsVersion = snapshot.version
        }
        states[server] = state
        save(server)
    }

    // MARK: - Editing spaces

    private func fail(_ title: String, _ error: Error) {
        let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        app?.actions.alert = SessionActionAlert(title: title, message: message)
    }

    private func clientOrFail(_ server: UUID, title: String) -> CodegClient? {
        guard let profile = self.server(server), let client = client(for: profile) else {
            app?.actions.alert = SessionActionAlert(title: title,
                                                    message: String(localized: "This server's token is missing."))
            return nil
        }
        return client
    }

    /// Create a space at the end of the server's list and show it.
    @discardableResult
    func createSpace(server: UUID, name: String, color: String?, icon: String?) async -> SpaceInfo? {
        let title = String(localized: "Couldn’t Create the Space")
        guard let client = clientOrFail(server, title: title) else { return nil }
        do {
            let space = try await client.createSpace(name: name, color: color, icon: icon)
            var state = self.state(server)
            state.supported = true
            state.spaces = SpaceInfo.sorted(state.spaces.filter { $0.id != space.id } + [space])
            state.tabs[space.id] = state.tabs[space.id] ?? SpaceTabsSnapshot(version: space.tabsVersion, tabs: [])
            states[server] = state
            save(server)
            show(SpacePageKey(server: server, space: space.id))
            return space
        } catch {
            fail(title, error)
            return nil
        }
    }

    /// Rename, recolor or change the icon (nil leaves a field, `""` clears
    /// the color or icon). Shown at once, put back if the server refuses.
    @discardableResult
    func updateSpace(server: UUID, id: Int, name: String?, color: String?, icon: String?) async -> Bool {
        let title = String(localized: "Couldn’t Change the Space")
        guard let client = clientOrFail(server, title: title) else { return false }
        let before = state(server)
        if var space = before.spaces.first(where: { $0.id == id }) {
            if let name { space.name = name }
            if let color { space.color = color.isEmpty ? nil : color }
            if let icon { space.icon = icon.isEmpty ? nil : icon }
            var state = before
            state.spaces = state.spaces.map { $0.id == id ? space : $0 }
            states[server] = state
        }
        do {
            let updated = try await client.updateSpace(id: id, name: name, color: color, icon: icon)
            var state = self.state(server)
            state.spaces = SpaceInfo.sorted(state.spaces.map { $0.id == id ? updated : $0 })
            states[server] = state
            save(server)
            return true
        } catch {
            if let original = before.spaces.first(where: { $0.id == id }) {
                var state = self.state(server)
                state.spaces = state.spaces.map { $0.id == id ? original : $0 }
                states[server] = state
            }
            fail(title, error)
            return false
        }
    }

    /// Store a new order for a server's spaces. Shown at once.
    func reorderSpaces(server: UUID, orderedIDs: [Int]) async {
        let title = String(localized: "Couldn’t Reorder the Spaces")
        guard let client = clientOrFail(server, title: title) else { return }
        let before = state(server)
        let byID = Dictionary(uniqueKeysWithValues: before.spaces.map { ($0.id, $0) })
        let optimistic = orderedIDs.enumerated().compactMap { index, id -> SpaceInfo? in
            guard var space = byID[id] else { return nil }
            space.sortOrder = index
            return space
        }
        if optimistic.count == before.spaces.count {
            var state = before
            state.spaces = optimistic
            states[server] = state
        }
        do {
            let spaces = try await client.reorderSpaces(orderedIds: orderedIDs)
            applySpaces(spaces, server: server)
        } catch {
            var state = self.state(server)
            state.spaces = before.spaces
            states[server] = state
            fail(title, error)
        }
    }

    /// Delete a space; its tabs close on every client. The pager moves to
    /// the same server's Default space.
    @discardableResult
    func deleteSpace(server: UUID, id: Int) async -> Bool {
        let title = String(localized: "Couldn’t Delete the Space")
        guard let client = clientOrFail(server, title: title) else { return false }
        do {
            _ = try await client.deleteSpace(id: id)
            var state = self.state(server)
            state.spaces.removeAll { $0.id == id }
            state.tabs[id] = nil
            states[server] = state
            save(server)
            if currentKey == SpacePageKey(server: server, space: id), let fallback = SpacePaging.resolve(currentKey, in: pages) {
                show(fallback, animated: false)
            }
            return true
        } catch {
            fail(title, error)
            return false
        }
    }

    // MARK: - Moving sessions between spaces

    private func setTabsLocally(_ server: UUID, _ space: Int, _ transform: ([OpenedTab]) -> [OpenedTab]) {
        var state = self.state(server)
        let known = state.tabs[space] ?? SpaceTabsSnapshot(version: 0, tabs: [])
        state.tabs[space] = SpaceTabsSnapshot(version: known.version, tabs: transform(known.tabs))
        states[server] = state
    }

    private func appendLocally(_ tab: OpenedTab, server: UUID, space: Int) {
        setTabsLocally(server, space) { tabs in
            guard !tabs.contains(where: { $0.conversationId == tab.conversationId }) else { return tabs }
            var added = tab
            added.position = (tabs.map(\.position).max() ?? -1) + 1
            return tabs + [added]
        }
    }

    /// Move a session's tab out of space `from` into `to` (same server).
    func move(_ conversation: ConversationSummary, server: UUID, from: Int, to: Int) async {
        let title = String(localized: "Couldn’t Move the Session")
        guard from != to, let client = clientOrFail(server, title: title) else { return }
        let before = state(server).tabs
        let known = before[from]
        let anchored = known?.tabs.first { $0.conversationId == conversation.id }?.isAnchored ?? false
        appendLocally(SpaceTabEdits.tab(for: conversation, anchored: anchored), server: server, space: to)
        setTabsLocally(server, from) { SpaceTabEdits.removing(conversation.id, from: $0) ?? $0 }
        do {
            let result = try await SpaceTabEdits.move(conversation, from: from, to: to, known: known, client: client)
            applyTabs(result.target, space: to, server: server)
            applyTabs(result.source, space: from, server: server)
        } catch {
            restore(before, server: server)
            fail(title, error)
            await refresh(server)
        }
    }

    /// Add a session no space holds to space `to`.
    func add(_ conversation: ConversationSummary, server: UUID, to: Int) async {
        let title = String(localized: "Couldn’t Add the Session")
        guard let client = clientOrFail(server, title: title) else { return }
        let before = state(server).tabs
        appendLocally(SpaceTabEdits.tab(for: conversation), server: server, space: to)
        do {
            let result = try await SpaceTabEdits.add(conversation, to: to, client: client)
            applyTabs(result, space: to, server: server)
        } catch {
            restore(before, server: server)
            fail(title, error)
        }
    }

    /// Remove a session's tab from a space: it closes on the computer too.
    func remove(_ conversation: ConversationSummary, server: UUID, from space: Int) async {
        let title = String(localized: "Couldn’t Remove the Session")
        guard let client = clientOrFail(server, title: title) else { return }
        let before = state(server).tabs
        let known = before[space]
        setTabsLocally(server, space) { SpaceTabEdits.removing(conversation.id, from: $0) ?? $0 }
        do {
            let result = try await SpaceTabEdits.remove(conversation.id, from: space, known: known, client: client)
            applyTabs(result, space: space, server: server)
        } catch {
            restore(before, server: server)
            fail(title, error)
            await refresh(server)
        }
    }

    private func restore(_ tabs: [Int: SpaceTabsSnapshot], server: UUID) {
        restoreTabs(tabs, server: server)
    }

    /// Put back tab sets as they were (a change the server refused).
    func restoreTabs(_ tabs: [Int: SpaceTabsSnapshot], server: UUID) {
        guard !tabs.isEmpty else { return }
        var state = self.state(server)
        for (id, snapshot) in tabs where state.spaces.contains(where: { $0.id == id }) {
            state.tabs[id] = snapshot
        }
        states[server] = state
    }

    /// Take a session out of every space's tabs on the phone at once, as the
    /// server does when it's archived. Returns the sets it changed, as they
    /// were, for ``restoreTabs(_:server:)``.
    @discardableResult
    func closeTabsLocally(of conversationID: Int, server: UUID) -> [Int: SpaceTabsSnapshot] {
        var state = self.state(server)
        var before: [Int: SpaceTabsSnapshot] = [:]
        for (id, snapshot) in state.tabs {
            guard let kept = SpaceTabEdits.removing(conversationID, from: snapshot.tabs) else { continue }
            before[id] = snapshot
            state.tabs[id] = SpaceTabsSnapshot(version: snapshot.version, tabs: kept)
        }
        guard !before.isEmpty else { return [:] }
        states[server] = state
        return before
    }

    // MARK: - Forks

    /// A fork of `target` was made: the session it added joins the space that
    /// holds the forked one, at the end, as the desktop opens it in the same
    /// window. Between turns that is the row keeping the original (the forked
    /// row has its place already), else the fork. A session no space holds
    /// leaves its fork in none.
    func addFork(_ outcome: ForkOutcome, of target: ForkTarget, client: CodegClient) async {
        guard let server = serverID(for: client.baseURL) else { return }
        let shown = shownKey.flatMap { page($0) }
        let onScreen = shown?.server.id == server ? shown?.space?.id : nil
        // It may have moved on the computer since the phone last looked.
        await refresh(server)
        guard let space = self.space(holding: target.conversationID, server: server, preferring: onScreen) else { return }
        let added = outcome.addedConversationID
        let folder: Int
        switch outcome {
        case .newConversation(let result, _): folder = result.folderId
        case .inPlace: folder = target.folderID
        }
        let tab = SpaceTabEdits.tab(conversationID: added, folderID: folder, agent: target.agentType)
        appendLocally(tab, server: server, space: space)
        do {
            // Adding skips a session the space has, so a repeat adds no second tab.
            let snapshot = try await withNetworkRetry {
                try await client.appendSpaceTabs(spaceId: space, tabs: [tab])
            }
            applyTabs(snapshot, space: space, server: server)
        } catch {
            setTabsLocally(server, space) { SpaceTabEdits.removing(added, from: $0) ?? $0 }
            fail(String(localized: "Couldn’t Add the Session"), error)
        }
    }

    /// The space holding a session: `preferred` (the one on screen) when it
    /// does, else the first in the server's order.
    func space(holding conversationID: Int, server: UUID, preferring preferred: Int?) -> Int? {
        let state = self.state(server)
        let holding = state.spaces.map(\.id).filter { id in
            state.tabs[id]?.tabs.contains { $0.conversationId == conversationID } == true
        }
        if let preferred, holding.contains(preferred) { return preferred }
        return holding.first
    }

    // MARK: - New sessions

    /// A new task from `page`: opens the draft, and once its session exists
    /// it's added to the page's space, so it shows there.
    func startNewSession(from page: SpacePage) {
        guard let app else { return }
        if app.selectedServerID != page.server.id { settle(on: page.key) }
        let request = NewSessionRequest()
        if let space = page.space { pendingAppends[request.id] = (page.server.id, space.id) }
        app.open(.newSession(request))
    }

    /// The drafts started from a space page that became sessions: add them.
    private func appendNewSessions() {
        guard let app, !pendingAppends.isEmpty else { return }
        for (draftID, target) in pendingAppends {
            guard let model = app.sessions.draftModel(requestID: draftID),
                  let conversationID = model.conversationID else { continue }
            pendingAppends[draftID] = nil
            guard let folderID = model.summary?.folderId ?? model.folder?.id,
                  let agent = model.summary?.agentType ?? model.selectedAgent,
                  let profile = server(target.server), let client = client(for: profile) else { continue }
            let tab = SpaceTabEdits.tab(conversationID: conversationID, folderID: folderID, agent: agent)
            appendLocally(tab, server: target.server, space: target.space)
            Task {
                if let snapshot = try? await client.appendSpaceTabs(spaceId: target.space, tabs: [tab]) {
                    applyTabs(snapshot, space: target.space, server: target.server)
                }
            }
        }
    }
}
