import Foundation
import Observation

/// The Search tab's words, scope and results, and the searches behind them.
///
/// Kept above the screen (``AppModel/search``) so the results outlive it: a
/// result on another server selects that server, which starts every stack
/// over and builds the screen again, and Back must find the same results.
///
/// A search goes to every target at once (``search(_:targets:)``). Each
/// server searches its titles and its messages on its own, under its own
/// deadline (``SearchTiming``), and what it finds shows as soon as it comes:
/// a slow or asleep server never holds the others back, and one that doesn't
/// answer in time gets a note with Try Again.
@MainActor
@Observable
final class SearchModel {
    /// The words in the search field.
    var query = ""
    /// Every title match shown, not only the first few.
    var showAllSessions = false
    /// Sessions whose other message hits are unfolded.
    var expandedGroups: Set<ServerSessionKey> = []

    /// The search running or done: one part per server, in the saved
    /// servers' order.
    private(set) var parts: [ServerSearchPart] = []
    /// The words `parts` are for.
    private(set) var term = ""
    /// The previous search of the same servers, shown until the new one
    /// hears from one of them, so the list doesn't blank between searches
    /// while typing.
    private(set) var heldParts: [ServerSearchPart]?
    private var heldTerm = ""

    /// The remembered scope (``SearchScope``), nil until one is chosen.
    private(set) var scopeChoice: String?

    @ObservationIgnored var timing: SearchTiming
    @ObservationIgnored private let defaults: UserDefaults
    /// The debounce and the search behind it.
    @ObservationIgnored private var task: Task<Void, Never>?
    /// One server searched again (Try Again on its note).
    @ObservationIgnored private var retries: [UUID: Task<Void, Never>] = [:]
    /// The words and servers of the search running or done.
    @ObservationIgnored private var currentKey: String?
    /// Bumped by every new search: a server's answer to an older one is
    /// dropped.
    @ObservationIgnored private var generation = 0
    /// Servers without message search (an older codeg), by
    /// ``SearchTarget/key``: titles only, not asked again.
    @ObservationIgnored private var withoutMessageSearch: Set<String> = []

    init(defaults: UserDefaults = .standard, timing: SearchTiming = .standard) {
        self.defaults = defaults
        self.timing = timing
        scopeChoice = defaults.string(forKey: SearchScope.defaultsKey)
    }

    // MARK: - Scope

    func scope(serverCount: Int) -> SearchScope {
        SearchScope.resolve(saved: scopeChoice, serverCount: serverCount)
    }

    func choose(_ scope: SearchScope) {
        scopeChoice = scope.rawValue
        defaults.set(scope.rawValue, forKey: SearchScope.defaultsKey)
    }

    // MARK: - What the screen shows

    var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The previous results stay up: the new search hasn't heard from any
    /// server yet.
    private var showsHeld: Bool {
        heldParts != nil && !parts.contains(where: \.hasAnswered) && parts.contains(where: \.isSearchingTitles)
    }

    /// The parts on screen: the new search's once a server answered it (or
    /// none still searches), else the held ones.
    var shownParts: [ServerSearchPart] {
        showsHeld ? heldParts ?? parts : parts
    }

    /// The words of the results on screen.
    var shownTerm: String {
        showsHeld ? heldTerm : term
    }

    /// Every server's part of the search on screen, merged.
    func results(selectedServerID: UUID?) -> SearchResults {
        let parts = shownParts
        return SearchResults.merge(parts, selectedServerID: selectedServerID, labelled: parts.count > 1)
    }

    /// A session on `server` was renamed: the results on screen show its new
    /// name (they aren't asked for again until the words change).
    func setTitleLocally(_ conversationID: Int, _ title: String?, server: UUID) {
        func renamed(_ parts: [ServerSearchPart]) -> [ServerSearchPart] {
            parts.map { part in
                guard part.server == server, case .found(var found) = part.titles,
                      let index = found.firstIndex(where: { $0.id == conversationID }) else { return part }
                found[index].title = title
                var part = part
                part.titles = .found(found)
                return part
            }
        }
        parts = renamed(parts)
        heldParts = heldParts.map(renamed)
    }

    // MARK: - Searching

    /// The words or the servers changed, or the screen came up: search
    /// after the debounce, unless this very search is running or done (the
    /// screen built again keeps its results).
    func update(targets: [SearchTarget]) {
        let term = trimmedQuery
        guard !term.isEmpty, !targets.isEmpty else {
            cancel()
            parts = []
            heldParts = nil
            self.term = ""
            currentKey = nil
            return
        }
        let key = Self.key(term, targets)
        guard key != currentKey else { return }
        cancel()
        currentKey = key
        let debounce = timing.debounce
        task = Task { [weak self] in
            do { try await Task.sleep(for: debounce) } catch { return }
            await self?.search(term, targets: targets)
        }
    }

    /// Search every target for `term` now. Returns once every server has
    /// answered, failed or timed out.
    func search(_ term: String, targets: [SearchTarget]) async {
        generation &+= 1
        let generation = self.generation
        cancelRetries()
        // Hold the previous results while the same servers are searched
        // again; another set of servers starts afresh.
        if Set(parts.map(\.server)) != Set(targets.map(\.server.id)) {
            heldParts = nil
        } else if parts.contains(where: \.hasAnswered) {
            heldParts = parts
            heldTerm = self.term
        }
        self.term = term
        currentKey = Self.key(term, targets)
        showAllSessions = false
        expandedGroups = []
        parts = targets.map { target in
            ServerSearchPart(server: target.server.id, serverName: target.server.name,
                             messages: initialMessages(term, target: target))
        }
        await withTaskGroup(of: Void.self) { group in
            for target in targets {
                group.addTask {
                    await self.searchServer(target, term: term, generation: generation, titles: true)
                }
            }
        }
        if generation == self.generation { heldParts = nil }
    }

    /// Try one server again (Try Again on its note): its message search
    /// alone when only that failed. Nil: every server.
    func retry(_ server: UUID?, targets: [SearchTarget]) {
        let term = self.term
        guard !term.isEmpty else { return }
        guard let server else {
            cancel()
            task = Task { [weak self] in await self?.search(term, targets: targets) }
            return
        }
        guard let target = targets.first(where: { $0.server.id == server }),
              let index = parts.firstIndex(where: { $0.server == server }) else { return }
        let messagesOnly = parts[index].titlesFound
        if !messagesOnly {
            parts[index].titles = .searching
            parts[index].folderNames = [:]
        }
        parts[index].messages = initialMessages(term, target: target)
        retries[server]?.cancel()
        let generation = self.generation
        retries[server] = Task { [weak self] in
            await self?.searchServer(target, term: term, generation: generation, titles: !messagesOnly)
        }
    }

    /// Shows `parts` as the search of `term` on `targets`, without asking
    /// the servers (screenshots and tests).
    func show(_ parts: [ServerSearchPart], term: String, targets: [SearchTarget]) {
        cancel()
        query = term
        self.term = term
        self.parts = parts
        heldParts = nil
        currentKey = Self.key(term, targets)
    }

    /// The pending searches stop; their answers are dropped.
    func cancel() {
        task?.cancel()
        task = nil
        cancelRetries()
        generation &+= 1
    }

    private func cancelRetries() {
        retries.values.forEach { $0.cancel() }
        retries = [:]
    }

    /// One server's search: its titles (with its folder names) and its
    /// messages side by side, each under its own deadline, each shown as it
    /// comes. A server that doesn't answer its titles in time is not
    /// reachable, and its message search is dropped with it.
    private func searchServer(_ target: SearchTarget, term: String, generation: Int, titles searchTitles: Bool) async {
        let client = target.client
        let timing = self.timing
        let searchesMessages = MessageSearch.canSearchMessages(term) && !withoutMessageSearch.contains(target.key)
        async let messages = Self.searchMessages(term, client: client, within: timing.messages,
                                                 enabled: searchesMessages)
        if searchTitles {
            let titles: ServerTitles
            var folderNames: [Int: String] = [:]
            do {
                let (found, folders) = try await SearchDeadline.run(within: timing.titles) {
                    async let matches = client.listConversations(search: term)
                    async let folders = Self.folderNames(client: client)
                    return (try await matches, await folders)
                }
                titles = .found(found)
                folderNames = folders
            } catch {
                titles = .failed(ServerSearchFailure.from(error))
            }
            guard generation == self.generation, !Task.isCancelled else { return }
            change(target.server.id) { part in
                part.titles = titles
                part.folderNames = folderNames
            }
            // No answer at all: leaving here cancels its message search.
            if case .failed(.unreachable) = titles { return }
        }
        guard let outcome = await messages else { return }
        guard generation == self.generation, !Task.isCancelled else { return }
        if outcome == .unsupported { withoutMessageSearch.insert(target.key) }
        change(target.server.id) { $0.messages = outcome }
    }

    private func change(_ server: UUID, _ apply: (inout ServerSearchPart) -> Void) {
        guard let index = parts.firstIndex(where: { $0.server == server }) else { return }
        apply(&parts[index])
    }

    /// What a server's messages say before it is asked: the query is too
    /// short, or the server has no message search; nil when it is asked.
    private func initialMessages(_ term: String, target: SearchTarget) -> MessageSearch.Outcome? {
        if !MessageSearch.canSearchMessages(term) { return .tooShort }
        if withoutMessageSearch.contains(target.key) { return .unsupported }
        return nil
    }

    /// The message search (``MessageSearch/run(_:search:)``) under its
    /// deadline; nil when it isn't asked.
    nonisolated private static func searchMessages(_ term: String, client: CodegClient, within limit: Duration,
                                                   enabled: Bool) async -> MessageSearch.Outcome? {
        guard enabled else { return nil }
        return await MessageSearch.run(term) { query in
            try await SearchDeadline.run(within: limit) { try await client.searchMessages(query) }
        }
    }

    /// The server's folder names; none when it can't give them (the results
    /// show without them).
    nonisolated private static func folderNames(client: CodegClient) async -> [Int: String] {
        guard let folders = try? await client.listFolders() else { return [:] }
        return Dictionary(folders.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
    }

    private static func key(_ term: String, _ targets: [SearchTarget]) -> String {
        term + "|" + targets.map(\.key).joined(separator: ",")
    }
}
