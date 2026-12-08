import Foundation

// MARK: - The choice

/// Which servers the Search tab searches: every saved server at once, or the
/// selected one.
enum SearchScope: String, Sendable {
    case allServers = "all"
    case selectedServer = "server"

    /// Where the choice is remembered.
    static let defaultsKey = "codeg.search.scope"

    /// The scope for a saved choice. With one server there is nothing to
    /// combine. With two or more and nothing chosen yet, All Servers.
    static func resolve(saved: String?, serverCount: Int) -> SearchScope {
        guard serverCount > 1 else { return .selectedServer }
        return saved.flatMap(SearchScope.init(rawValue:)) ?? .allServers
    }
}

// MARK: - What a search goes to

/// One server a search is sent to, with its client.
struct SearchTarget: Sendable {
    let server: ServerProfile
    let client: CodegClient

    /// The server as searched: its address and token. A server edited in
    /// place (another address, a new token) is searched again.
    var key: String {
        "\(server.id.uuidString)@\(client.baseURL.absoluteString)#\(client.token.hashValue)"
    }
}

/// A session on one server. Conversation ids are only unique on one server
/// (two servers can both have a conversation 302), so results, the marked
/// row and the unfolded hit cards are keyed by both.
struct ServerSessionKey: Hashable, Sendable {
    let server: UUID
    let conversationID: Int
}

// MARK: - Timing

/// How long a search waits, per server.
struct SearchTiming: Sendable {
    /// Typing pauses this long before a search goes out.
    var debounce: Duration
    /// A server whose title search hasn't answered by then is not reachable
    /// (a laptop asleep, a link gone one-way): its note shows and the other
    /// servers' results stand alone.
    var titles: Duration
    /// The message search of a server whose titles came (a full-text search
    /// on a big index can take a little longer).
    var messages: Duration

    static let standard = SearchTiming(debounce: .milliseconds(300), titles: .seconds(6), messages: .seconds(10))
}

/// A server didn't answer in time.
struct SearchTimedOut: LocalizedError, Equatable {
    var errorDescription: String? { "The server didn't answer in time." }
}

enum SearchDeadline {
    /// `operation`, unless `limit` passes first: then it is cancelled and
    /// ``SearchTimedOut`` thrown. A slow server never holds a search longer
    /// than its limit.
    static func run<T: Sendable>(within limit: Duration,
                                 _ operation: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await operation() }
            group.addTask {
                try await Task.sleep(for: limit)
                throw SearchTimedOut()
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw CancellationError() }
            return first
        }
    }
}

// MARK: - One server's part

/// Why a server's search failed.
enum ServerSearchFailure: Equatable, Sendable {
    /// No answer: timed out, or no connection to it at all.
    case unreachable
    /// It answered with a refusal (a rejected token, a server error).
    case refused(String)

    /// The failure `error` stands for.
    static func from(_ error: Error) -> ServerSearchFailure {
        if error is SearchTimedOut { return .unreachable }
        if let error = error as? APIError, case .transport = error { return .unreachable }
        if error is URLError { return .unreachable }
        return .refused((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
    }
}

/// One server's title search.
enum ServerTitles: Equatable, Sendable {
    case searching
    case found([ConversationSummary])
    case failed(ServerSearchFailure)
}

/// What one server gave a search, as plain data.
struct ServerSearchPart: Equatable, Sendable {
    let server: UUID
    var serverName: String
    var titles: ServerTitles = .searching
    var folderNames: [Int: String] = [:]
    /// Nil while it is searched (or not yet, while the titles are).
    var messages: MessageSearch.Outcome?

    /// The titles came.
    var titlesFound: Bool {
        if case .found = titles { return true }
        return false
    }

    /// It has something to show: its titles, or message hits that came
    /// first (an empty message search alone is still a wait for the titles).
    var hasAnswered: Bool {
        if titlesFound { return true }
        if case .found(let groups)? = messages { return !groups.isEmpty }
        return false
    }

    var isSearchingTitles: Bool { titles == .searching }

    var failure: ServerSearchFailure? {
        if case .failed(let failure) = titles { return failure }
        return nil
    }

    /// Its message search hasn't finished, and will be shown when it does.
    var isSearchingMessages: Bool { messages == nil && failure == nil }
}

// MARK: - The merged results

/// A title match, with the server it is on.
struct SearchSessionResult: Identifiable, Equatable {
    let server: UUID
    /// Shown under the row when the search covers several servers.
    let serverName: String?
    let conversation: ConversationSummary
    let folderName: String?
    /// On the selected server: the row reads the app-wide attention and
    /// keeps its long-press actions (which act on the selected server).
    let isOnSelectedServer: Bool

    var id: ServerSessionKey { ServerSessionKey(server: server, conversationID: conversation.id) }
}

/// One session's message hits, with the server it is on.
struct SearchMessageResult: Identifiable, Equatable {
    let server: UUID
    let serverName: String?
    let group: MessageSearchGroup
    let folderName: String?

    var id: ServerSessionKey { ServerSessionKey(server: server, conversationID: group.conversationID) }
}

/// A server whose search failed: one quiet line with Try Again.
struct SearchServerNote: Identifiable, Equatable {
    let server: UUID
    let serverName: String
    let failure: ServerSearchFailure

    var id: UUID { server }
}

/// Every server's part of a search in one list.
struct SearchResults: Equatable {
    /// Title matches, most recent first whatever the server.
    var sessions: [SearchSessionResult] = []
    /// Sessions with message hits, best first across the servers.
    var messageGroups: [SearchMessageResult] = []
    /// Servers whose search failed.
    var notes: [SearchServerNote] = []
    /// Servers whose titles came but whose message search failed.
    var messageNotes: [SearchServerNote] = []
    /// Servers still searching their titles, by name.
    var pending: [String] = []
    /// Some server's message search is still on its way.
    var messagesPending = false
    /// The query has no word long enough for message search.
    var messagesTooShort = false
    /// The message search ran somewhere (the query is long enough and some
    /// server has it): the list shows a Messages section.
    var showsMessages = false
    /// Some server's titles (or message hits) came.
    var hasAnswered = false
    /// Every server failed.
    var allFailed = false
    /// The search covers several servers: each result says which it is on.
    var labelled = false

    /// Nothing found, nothing failed, nothing on its way.
    var isEmpty: Bool {
        hasAnswered && sessions.isEmpty && messageGroups.isEmpty && pending.isEmpty && !messagesPending
            && notes.isEmpty && messageNotes.isEmpty
    }

    /// Combines the servers' parts (in the saved servers' order).
    ///
    /// - Title matches sort most recent first (`recency`), as on one server;
    ///   ties go by the servers' order, then the newer id.
    /// - Message hits sort best first: each server sends its sessions best
    ///   first, and the lists are merged by each session's best hit (BM25,
    ///   lower is better), so a server's own order is always kept; ties go by
    ///   the servers' order.
    /// - `labelled`: each result carries its server's name (a search of
    ///   several servers).
    static func merge(_ parts: [ServerSearchPart], selectedServerID: UUID?, labelled: Bool) -> SearchResults {
        var results = SearchResults()
        results.labelled = labelled
        var order: [UUID: Int] = [:]
        for (index, part) in parts.enumerated() { order[part.server] = index }

        results.sessions = parts.flatMap { part -> [SearchSessionResult] in
            guard case .found(let conversations) = part.titles else { return [] }
            return conversations.map { conversation in
                SearchSessionResult(server: part.server, serverName: labelled ? part.serverName : nil,
                                    conversation: conversation,
                                    folderName: part.folderNames[conversation.folderId],
                                    isOnSelectedServer: part.server == selectedServerID)
            }
        }
        .sorted { lhs, rhs in
            if lhs.conversation.recency != rhs.conversation.recency {
                return lhs.conversation.recency > rhs.conversation.recency
            }
            let left = order[lhs.server] ?? 0
            let right = order[rhs.server] ?? 0
            if left != right { return left < right }
            return lhs.conversation.id > rhs.conversation.id
        }

        // Each server's sessions with hits, in its own order; merged by the
        // best hit's rank.
        var queues: [[SearchMessageResult]] = parts.map { part in
            guard part.failure == nil, case .found(let groups)? = part.messages else { return [] }
            return groups.map { group in
                SearchMessageResult(server: part.server, serverName: labelled ? part.serverName : nil,
                                    group: group, folderName: part.folderNames[group.folderID])
            }
        }
        while true {
            var pick: Int?
            for index in queues.indices {
                guard let head = queues[index].first else { continue }
                if let current = pick, let best = queues[current].first,
                   best.group.best.rank <= head.group.best.rank {
                    continue
                }
                pick = index
            }
            guard let pick else { break }
            results.messageGroups.append(queues[pick].removeFirst())
        }

        results.notes = parts.compactMap { part in
            part.failure.map { SearchServerNote(server: part.server, serverName: part.serverName, failure: $0) }
        }
        results.messageNotes = parts.compactMap { part in
            guard part.titlesFound, case .failed(let message)? = part.messages else { return nil }
            return SearchServerNote(server: part.server, serverName: part.serverName, failure: .refused(message))
        }
        results.pending = parts.filter(\.isSearchingTitles).map(\.serverName)
        results.messagesPending = parts.contains(where: \.isSearchingMessages)
        results.messagesTooShort = parts.contains { $0.messages == .tooShort }
        results.showsMessages = !results.messagesTooShort && parts.contains { part in
            guard part.failure == nil else { return false }
            switch part.messages {
            case .unsupported?, .tooShort?: return false
            case .found?, .failed?, nil: return true
            }
        }
        results.hasAnswered = parts.contains(where: \.hasAnswered)
        results.allFailed = !parts.isEmpty && parts.allSatisfy { $0.failure != nil }
        return results
    }
}
