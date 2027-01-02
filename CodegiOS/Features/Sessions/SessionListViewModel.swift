import Foundation
import Observation

/// Drives ``SessionListView``: loads folders + conversations for one server and
/// derives the *grouped* display — a "Pinned" group plus one collapsible group
/// per folder. Pinned conversations appear ONLY in the Pinned group (ordered by
/// `pinnedAt`); each folder group lists its non-pinned conversations newest-first.
///
/// The full conversation list is kept in memory and grouped/filtered locally, so
/// search typing and pin toggles stay instant without re-hitting the network.
@MainActor
@Observable
final class SessionListViewModel {
    /// HTTP client for the current server. Swappable: if the selected server is
    /// edited in place (same identity, new URL/token), the view feeds in a fresh
    /// client via `reload(client:)` so subsequent fetches hit the new endpoint.
    private var client: CodegClient

    /// The full folder set (`list_all_folder_details`); used only for the by-id
    /// `folderNames` label lookup (so a worktree/chat folder id still resolves).
    private(set) var folders: [FolderDetail] = []
    /// The workspace-visible set (`list_open_folder_details`); the source for the
    /// displayed folder groups after ``FolderVisibility`` hides worktree children.
    private(set) var openFolders: [FolderDetail] = []
    /// Whether `openFolders` has loaded at least once (see `displaySource`): until
    /// then the groups fall back to the full set; after, an empty result is honored.
    private var openFoldersLoaded = false
    /// The desktop folder groups, read only for their archive flags. Kept
    /// across a failed fetch.
    private(set) var groups: [FolderGroupDetail] = []
    /// Full, unfiltered conversation list as returned by the server. Grouping /
    /// search ordering is applied at the derived-data accessors below.
    private(set) var conversations: [ConversationSummary] = []
    /// What each session waits on (`list_conversation_attention`), as the
    /// last load brought it. The selected server's also goes to
    /// ``AttentionStore`` (`publishesAttention`); another server's rows read
    /// it from here.
    private(set) var attention: [Int: String] = [:]
    /// Whether the loads hand their attention to ``AttentionStore`` (and
    /// their outcome to the app's link state): the selected server's list.
    @ObservationIgnored private(set) var publishesAttention = true

    /// `true` while the initial full-screen load is in flight (drives the
    /// loader vs. list decision). Refreshes do NOT set this — they keep the
    /// existing list on screen and report progress via `isRefreshing`.
    private(set) var isLoading = false
    /// `true` while a pull-to-refresh / toolbar refresh is in flight.
    private(set) var isRefreshing = false
    /// User-facing error message for the most recent load/refresh/pin, if it failed.
    private(set) var error: String?

    /// Monotonic token so a slow fetch can't clobber a newer one's results.
    private var fetchGeneration = 0

    /// Consecutive fetches where *both* endpoints failed (after retries). Debounces
    /// the error banner: while rows are already on screen, a lone failed refresh is
    /// swallowed (stale rows stay) and the banner appears only once the outage
    /// persists — see `failuresBeforeAlerting`.
    private var consecutiveFailures = 0
    /// How many back-to-back full failures before the banner shows over existing
    /// rows. The first miss is hidden; the second surfaces it.
    private static let failuresBeforeAlerting = 2

    /// The server didn't answer: a load heard nothing and a probe got no
    /// answer (``ServerSnapshotLoader``). Cleared by the next load that
    /// brings the lists.
    private(set) var serverUnreachable = false

    /// Loads the lists, shared with the Activity pulse: a load either of
    /// them started is joined, and one the pulse made is shown here too, so
    /// the list doesn't read them again itself.
    @ObservationIgnored var loader: ServerSnapshotLoader = .shared
    @ObservationIgnored private var loaderObservation: SnapshotObservation?
    @ObservationIgnored private var observedEndpoint: String?
    /// A list shown again (back from a session, a tab switch) takes a load
    /// that finished this recently instead of reading anew.
    nonisolated static let reuseWindow: TimeInterval = 10

    init(client: CodegClient) {
        self.client = client
    }

    // MARK: - Offline

    /// The saved lists (``ServerSnapshotCache``): shown at once when nothing
    /// has loaded yet, and written after every load. Nil: nothing is saved.
    @ObservationIgnored private(set) var snapshotCache: ServerSnapshotCache?
    /// Whether the phone has a network. Nil counts as always online.
    @ObservationIgnored private(set) var connectivity: ConnectivityMonitor?
    /// The app's link state. Nil: failures show as the error banner, as before.
    @ObservationIgnored private(set) var linkStatus: LinkStatus?
    @ObservationIgnored private var connectivityObservation: ConnectivityObservation?

    /// The lists shown are the saved copy from this date: nothing has come
    /// from the server since the app opened.
    private(set) var savedCopyDate: Date?
    /// When the lists shown came from the server (the saved copy's date
    /// until a load succeeds).
    private(set) var lastLoadedAt: Date?

    /// Use the app's saved lists, network monitor and link state. A list that
    /// shows its saved copy (or nothing) loads when the network comes back.
    func useServices(snapshotCache: ServerSnapshotCache?, connectivity: ConnectivityMonitor?,
                     linkStatus: LinkStatus?) {
        self.snapshotCache = snapshotCache
        self.connectivity = connectivity
        self.linkStatus = linkStatus
        connectivityObservation = connectivity?.observe { [weak self] event in
            guard event == .cameOnline, let self, self.savedCopyDate != nil || !self.hasLoaded else { return }
            Task {
                if self.hasLoaded { await self.refresh() } else { await self.load() }
            }
        }
    }

    /// `true` once a successful load has populated `conversations`/`folders`.
    /// Used to decide between the full-screen loader and inline refresh spinner.
    private(set) var hasLoaded = false

    /// Whether the toolbar refresh affordance should be disabled — true while
    /// any fetch (initial or refresh) is in flight.
    var isBusy: Bool { isLoading || isRefreshing }

    /// Clears a surfaced error banner (e.g. a failed refresh over a list that
    /// still has rows). The next fetch also clears it.
    func dismissError() { error = nil }

    /// Whether this is the selected server's list: its attention goes to
    /// ``AttentionStore`` and its loads to the app's link state. Another
    /// server's list (the Sessions pager keeps one per server) keeps both to
    /// itself.
    func setPublishesAttention(_ publishes: Bool) {
        publishesAttention = publishes
        linkStatus = publishes ? .shared : nil
        if publishes { AttentionStore.shared.update(attention) }
    }

    // MARK: - Derived data

    /// One folder and the (non-pinned) conversations shown under its group.
    struct FolderGroup: Identifiable {
        let folder: FolderDetail
        let conversations: [ConversationSummary]
        var id: Int { folder.id }
    }

    /// The folder set the groups derive from: the open set normally, the FULL set
    /// as a fallback when only the open-folders endpoint failed — so groups degrade
    /// to showing everything rather than dumping every chat into "Other".
    private var displaySource: [FolderDetail] { openFoldersLoaded ? openFolders : folders }

    /// Worktree-child folder id → root id over `displaySource`. Computed so it
    /// always tracks the rendered set (never stale vs `conversations`).
    var childToParent: [Int: Int] { FolderVisibility.childToParent(displaySource) }

    /// Folders that get a group header: open + regular with worktree children of
    /// an open root hidden, sorted by server `sortOrder` then name. A worktree's
    /// conversations fold into its root group (see `folderGroups`).
    var sortedFolders: [FolderDetail] {
        FolderVisibility.visibleFolders(displaySource).sorted {
            $0.sortOrder != $1.sortOrder
                ? $0.sortOrder < $1.sortOrder
                : $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    /// Archived folders among the displayed set (see ``FolderArchive``): their
    /// cards move to the "Archived" group at the bottom. Empty on a server that
    /// predates archiving.
    var archivedFolderIDs: Set<Int> {
        FolderArchive.archivedIDs(folders: displaySource, groups: groups, childToParent: childToParent)
    }

    /// `folderId -> name` lookup for the dim folder label shown on pinned rows
    /// (which span folders, so the row notes which folder it belongs to).
    var folderNames: [Int: String] {
        Dictionary(folders.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
    }

    /// Pinned conversations across all folders, most-recently-pinned first,
    /// after applying the search filter.
    func pinned(searchText: String) -> [ConversationSummary] {
        matching(listed.filter(\.isPinned), searchText)
            .sorted { ($0.pinnedAt ?? .distantPast) > ($1.pinnedAt ?? .distantPast) }
    }

    /// One group per folder (in `sortedFolders` order) holding that folder's
    /// non-pinned conversations, newest-first. With no search every folder is
    /// included — even empty ones, so their collapsible header still shows; when
    /// searching, folders with no matching conversation are dropped.
    ///
    /// `archived` picks the side: the main list (`false`, the default) or the
    /// "Archived" group at the bottom (`true`).
    func folderGroups(searchText: String, archived: Bool = false) -> [FolderGroup] {
        let searching = !trimmed(searchText).isEmpty
        // Group by the merge target so a worktree's conversations land under its
        // root folder's header (matching the web), not a hidden worktree row.
        let map = childToParent
        let archivedIDs = archivedFolderIDs
        let unpinnedByGroup = Dictionary(grouping: listed.filter { !$0.isPinned }) {
            FolderVisibility.mergedFolderId($0.folderId, childToParent: map)
        }
        return sortedFolders.compactMap { folder in
            guard archivedIDs.contains(folder.id) == archived else { return nil }
            let convs = matching(unpinnedByGroup[folder.id] ?? [], searchText)
                .sorted { $0.recency > $1.recency }
            if searching, convs.isEmpty { return nil }
            return FolderGroup(folder: folder, conversations: convs)
        }
    }

    /// Non-pinned conversations whose (merged) folder isn't a visible group —
    /// orphans / chat-folder sessions — shown in a trailing "Other" group.
    /// Newest-first, search-filtered. Normally empty: a safety net so a
    /// conversation never silently disappears.
    func ungrouped(searchText: String) -> [ConversationSummary] {
        let map = childToParent
        let known = Set(sortedFolders.map(\.id))
        return matching(listed.filter {
            !$0.isPinned && !known.contains(FolderVisibility.mergedFolderId($0.folderId, childToParent: map))
        }, searchText)
        .sorted { $0.recency > $1.recency }
    }

    /// The sessions the normal lists show: all but those archived on their
    /// own (``ConversationSummary/isArchived``), which go under the folded
    /// "Archived" row instead.
    private var listed: [ConversationSummary] { conversations.filter { !$0.isArchived } }

    /// The sessions archived on their own, most recent first, after the
    /// search filter: the folded "Archived" row's. Empty on a server that
    /// can't archive a single session.
    func archivedSessions(searchText: String) -> [ConversationSummary] {
        matching(conversations.filter(\.isArchived), searchText)
            .sorted { $0.recency > $1.recency }
    }

    /// Whether the server archives single sessions (it sent `archived_at`).
    var sessionArchiveSupported: Bool { conversations.contains(where: \.archiveReported) }

    private func trimmed(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Filter a slice of conversations by the search query (title / model).
    private func matching(_ convs: [ConversationSummary], _ searchText: String) -> [ConversationSummary] {
        let query = trimmed(searchText)
        guard !query.isEmpty else { return convs }
        return convs.filter { conv in
            if conv.displayTitle.localizedCaseInsensitiveContains(query) { return true }
            if let model = conv.model, model.localizedCaseInsensitiveContains(query) { return true }
            return false
        }
    }

    // MARK: - Pinning

    /// Optimistically pin/unpin a conversation, then persist to the server. On
    /// failure (e.g. an older server without the route) the local change reverts
    /// and `error` is surfaced. The optimistic `pinnedAt` is a local stand-in for
    /// ordering only; the next refresh replaces it with the server's value.
    func setPinned(_ conversation: ConversationSummary, pinned: Bool) async {
        guard let idx = conversations.firstIndex(where: { $0.id == conversation.id }) else { return }
        let previous = conversations[idx].pinnedAt
        let previousArchive = conversations[idx].archivedAt
        conversations[idx].pinnedAt = pinned ? Date() : nil
        // Pinning an archived session takes it out of the archive (the server
        // does the same).
        if pinned { conversations[idx].archivedAt = nil }
        do {
            try await client.setPinned(conversationId: conversation.id, pinned: pinned)
        } catch {
            if let i = conversations.firstIndex(where: { $0.id == conversation.id }) {
                conversations[i].pinnedAt = previous
                conversations[i].archivedAt = previousArchive
            }
            self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    // MARK: - Renaming

    /// Show a session's new name at once.
    func setTitleLocally(_ conversationID: Int, _ title: String?) {
        guard let idx = conversations.firstIndex(where: { $0.id == conversationID }) else { return }
        conversations[idx].title = title
    }

    // MARK: - Archiving one session

    /// Show a session archived (or not) at once. Archiving also clears its
    /// pin, as the server does. Returns what it was, for putting it back.
    @discardableResult
    func setArchivedLocally(_ conversationID: Int, archived: Bool)
        -> (archivedAt: Date?, pinnedAt: Date?)? {
        guard let idx = conversations.firstIndex(where: { $0.id == conversationID }) else { return nil }
        let before = (conversations[idx].archivedAt, conversations[idx].pinnedAt)
        if archived {
            conversations[idx].archivedAt = before.0 ?? Date()
            conversations[idx].pinnedAt = nil
        } else {
            conversations[idx].archivedAt = nil
        }
        return before
    }

    /// Put back what ``setArchivedLocally(_:archived:)`` changed.
    func restoreArchive(_ conversationID: Int, archivedAt: Date?, pinnedAt: Date?) {
        guard let idx = conversations.firstIndex(where: { $0.id == conversationID }) else { return }
        conversations[idx].archivedAt = archivedAt
        conversations[idx].pinnedAt = pinnedAt
    }

    // MARK: - Loading

    /// Initial load. Shows the full-screen loader and clears any prior error.
    /// No-op if a fetch is already running.
    func load() async {
        guard !isBusy else { return }
        await fetch(isInitial: true)
    }

    /// Identity of the endpoint the current data was loaded from, so a `.task`
    /// re-invocation with an unchanged endpoint doesn't needlessly wipe the list.
    private var loadedEndpoint: String?

    /// (Re)load against a possibly-new client. Called from `.task(id:)` keyed on
    /// the server + endpoint, so when the selected server is edited in place
    /// (same UUID, new URL/token) the list rebinds to the new client and
    /// refetches instead of silently serving the old endpoint's data.
    ///
    /// Only force-clears the visible list when the endpoint actually changed; a
    /// plain re-invocation for the same endpoint behaves like a quiet reload.
    func reload(client: CodegClient) async {
        let endpoint = "\(client.baseURL.absoluteString)|\(client.token)"
        let endpointChanged = endpoint != loadedEndpoint
        self.client = client
        loadedEndpoint = endpoint
        await fetch(isInitial: true, force: endpointChanged, reuse: !endpointChanged)
    }

    /// Pull-to-refresh / toolbar refresh. Keeps the current list on screen
    /// while refetching. No-op if a fetch is already running, so rapid taps
    /// or an overlapping pull can't race each other.
    func refresh() async {
        guard !isBusy else { return }
        await fetch(isInitial: false)
    }

    /// A background refresh of a list another pulse may have just loaded
    /// (the Sessions pager's, for the servers that aren't selected): a load
    /// that finished within ``pulseReuseWindow`` is taken as it is.
    func pulse() async {
        guard !isBusy else { return }
        if !hasLoaded {
            await fetch(isInitial: true)
        } else {
            await fetch(isInitial: false, reuse: true, maxAge: Self.pulseReuseWindow)
        }
    }

    static let pulseReuseWindow: TimeInterval = 20

    /// - Parameter force: when `true` (client/endpoint changed) the current
    ///   list/folders are cleared so the full-screen loader shows for the new
    ///   endpoint rather than briefly serving the previous server's rows.
    ///   `reuse`: a load of the lists that finished a moment ago
    ///   (``reuseWindow``) is taken as it is.
    private func fetch(isInitial: Bool, force: Bool = false, reuse: Bool = false,
                       maxAge: TimeInterval = SessionListViewModel.reuseWindow) async {
        fetchGeneration += 1
        let token = fetchGeneration
        if force {
            // New endpoint — drop the old data so the loader (not stale rows) shows.
            hasLoaded = false
            folders = []
            openFolders = []
            openFoldersLoaded = false
            groups = []
            conversations = []
            attention = [:]
            savedCopyDate = nil
            lastLoadedAt = nil
            serverUnreachable = false
        }
        observeLoads()
        if !hasLoaded {
            await showSavedLists(token: token)
            guard token == fetchGeneration else { return }
        }
        // Without a network a request would only wait for one; the list
        // loads when it is back (`useServices`).
        if let connectivity, !connectivity.isOnline {
            if !hasLoaded { error = ActivityModel.offlineMessage }
            return
        }
        if isInitial { isLoading = true } else { isRefreshing = true }
        error = nil
        defer {
            // Only the current (newest) fetch may clear the busy flags, so a
            // superseded fetch finishing late can't switch the spinner off while
            // its replacement is still running.
            if token == fetchGeneration {
                isLoading = false
                isRefreshing = false
            }
        }

        // Independent reads, each with its own retry; one failing no longer
        // fails the whole refresh. Shared with the Activity pulse.
        let result = await loader.load(client: client, maxAge: reuse ? maxAge : 0)

        // A newer fetch superseded this one, or the view went away — discard.
        guard token == fetchGeneration else { return }
        if result.cancelled { return }

        // Partial success degrades gracefully: apply whichever endpoint returned,
        // and keep the prior value for one that failed.
        adoptLists(result)

        if result.anySucceeded {
            markLoaded()
            linkStatus?.pulseSucceeded()
            if result.conversations != nil { saveLists(attention: result.attention) }
        } else {
            serverUnreachable = result.unreachable
            // Both endpoints failed after retries. Debounce the banner: keep the
            // stale rows visible on the first miss and surface it only once the
            // outage persists — unless nothing has loaded yet (initial load), where
            // the error must show so the user isn't left staring at a blank screen.
            // A server that can't be reached is the capsule's to say, over the rows.
            consecutiveFailures += 1
            linkStatus?.pulseFailed(unreachable: result.unreachable)
            let capsuleSaysIt = result.unreachable && linkStatus != nil
            if !hasLoaded || (consecutiveFailures >= Self.failuresBeforeAlerting && !capsuleSaysIt) {
                error = result.message
            }
        }
    }

    /// The lists a load brought; a list it couldn't read keeps what was shown.
    private func adoptLists(_ result: ServerSnapshotLoad) {
        if let loaded = result.folders { folders = loaded }
        if let loaded = result.openFolders { openFolders = loaded; openFoldersLoaded = true }
        if let loaded = result.conversations { conversations = loaded }
        if let loaded = result.groups { groups = loaded }
        if let loaded = result.attention, loaded != attention { attention = loaded }
        if publishesAttention { AttentionStore.shared.update(result.attention) }
    }

    /// A load brought the lists: whatever failed before is over.
    private func markLoaded() {
        hasLoaded = true
        consecutiveFailures = 0
        error = nil
        savedCopyDate = nil
        lastLoadedAt = Date()
        serverUnreachable = false
    }

    /// Follow the loads of this server's lists the list didn't start (the
    /// Activity pulse's), and the loader's word that the server isn't
    /// answering.
    private func observeLoads() {
        let endpoint = ServerSnapshotLoader.key(for: client)
        guard endpoint != observedEndpoint else { return }
        observedEndpoint = endpoint
        loaderObservation = loader.observe(client) { [weak self] event in
            self?.observed(event, endpoint: endpoint)
        }
    }

    private func observed(_ event: ServerSnapshotLoader.Event, endpoint: String) {
        guard endpoint == observedEndpoint else { return }
        switch event {
        case .loaded(let result):
            // A load of the list's own applies itself when it returns.
            guard !isBusy, result.anySucceeded, !result.cancelled else { return }
            adoptLists(result)
            markLoaded()
        case .unanswered:
            serverUnreachable = true
        }
    }

    /// Nothing loaded yet: show the saved lists at once, with their date,
    /// while the server is asked.
    private func showSavedLists(token: Int) async {
        guard let snapshotCache,
              let saved = await snapshotCache.load(serverKey: TranscriptCache.serverKey(for: client)),
              token == fetchGeneration, !hasLoaded
        else { return }
        folders = saved.folders
        if let open = saved.openFolders {
            openFolders = open
            openFoldersLoaded = true
        }
        conversations = saved.conversations
        groups = saved.groups
        if let saved = saved.attention { attention = saved }
        if publishesAttention { AttentionStore.shared.update(saved.attention) }
        hasLoaded = true
        error = nil
        savedCopyDate = saved.savedAt
        lastLoadedAt = saved.savedAt
        linkStatus?.showingSavedLists(savedAt: saved.savedAt)
    }

    /// Keep what the server just gave for the next start without a network.
    private func saveLists(attention: [Int: String]?) {
        guard let snapshotCache else { return }
        let snapshot = SavedServerSnapshot(
            folders: folders, openFolders: openFoldersLoaded ? openFolders : nil,
            conversations: conversations, groups: groups, attention: attention
        )
        let key = TranscriptCache.serverKey(for: client)
        Task { await snapshotCache.save(snapshot, serverKey: key) }
    }
}
