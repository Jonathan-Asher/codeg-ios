import Foundation

// MARK: - One load of a server's lists, shared

/// The lists of a server (folders, sessions, groups, attention:
/// ``CodegClient/loadServerSnapshot()``), loaded once for everyone who asks
/// at the same time. The Activity pulse and the Chats list used to read the
/// same five lists each, so coming to the front sent about a dozen reads to
/// one server at once; now a load on its way is joined, never repeated.
///
/// Every finished load is handed to the observers of its server
/// (``observe(_:handler:)``), so a list that didn't ask still shows what the
/// other one loaded. A load that hears nothing for ``stallAfter`` has the
/// server asked whether it is there at all (a health probe, a few seconds at
/// most); when it doesn't answer, the observers are told at once
/// (``Event/unanswered``) instead of when the reads give up, which for a
/// server that is asleep took about 30 s.
@MainActor
final class ServerSnapshotLoader {
    static let shared = ServerSnapshotLoader()

    enum Event {
        /// A load finished (also one that failed: its `anySucceeded` says).
        case loaded(ServerSnapshotLoad)
        /// A load has heard nothing and the server didn't answer a probe:
        /// it is not reachable now. The load itself goes on.
        case unanswered
    }

    /// Loads the lists (`CodegClient.loadServerSnapshot()`, a fake in tests).
    typealias Fetch = @MainActor @Sendable (CodegClient) async -> ServerSnapshotLoad
    /// Whether the server answers a probe now (``ServerReachability``).
    typealias Probe = @MainActor @Sendable (CodegClient) async -> Bool

    private let fetch: Fetch
    private let probe: Probe
    /// A load that has heard nothing this long gets the server probed.
    let stallAfter: Duration

    private struct Entry {
        var task: Task<ServerSnapshotLoad, Error>?
        /// Asks the server whether it is there when the load hears nothing.
        var watch: Task<Void, Never>?
        var last: ServerSnapshotLoad?
        var lastAt: Date?
    }

    private var entries: [String: Entry] = [:]
    private var observers: [UUID: (key: String, handler: @MainActor (Event) -> Void)] = [:]
    /// Loads started, by server (tests).
    private(set) var started: [String: Int] = [:]

    init(fetch: @escaping Fetch = { await $0.loadServerSnapshot() },
         probe: @escaping Probe = ServerSnapshotLoader.reachabilityProbe,
         stallAfter: Duration = .seconds(3)) {
        self.fetch = fetch
        self.probe = probe
        self.stallAfter = stallAfter
    }

    /// The app's probe: the server's shared ``ServerReachability`` (one probe
    /// at a time per server). A client with its own session (the unit tests'
    /// mock server) always counts as answering.
    nonisolated static let reachabilityProbe: Probe = { client in
        guard let reachability = ServerReachability.shared(for: client) else { return true }
        return await reachability.probe() != nil
    }

    /// Which server a client reads: its address and token.
    nonisolated static func key(for client: CodegClient) -> String {
        client.baseURL.absoluteString + "\n" + client.token
    }

    /// The lists of `client`'s server. A load on its way is joined; with
    /// `maxAge`, a load that finished successfully that recently is handed
    /// out again instead of reading anew. A caller cancelled while it waits
    /// gets a cancelled load at once, and the shared load goes on for the
    /// others (and for the observers).
    func load(client: CodegClient, maxAge: TimeInterval = 0) async -> ServerSnapshotLoad {
        let key = Self.key(for: client)
        if maxAge > 0, let entry = entries[key], entry.task == nil, let last = entry.last, last.anySucceeded,
           let at = entry.lastAt, Date().timeIntervalSince(at) <= maxAge {
            return last
        }
        let task = entries[key]?.task ?? start(key: key, client: client)
        do {
            return try await task.valueUnlessCancelled()
        } catch {
            return Self.cancelledLoad
        }
    }

    /// A load of `key` is on its way.
    func isLoading(client: CodegClient) -> Bool {
        entries[Self.key(for: client)]?.task != nil
    }

    /// The last load of `client`'s server that brought something, and when.
    func lastLoad(client: CodegClient) -> (load: ServerSnapshotLoad, at: Date)? {
        guard let entry = entries[Self.key(for: client)], let last = entry.last, let at = entry.lastAt else {
            return nil
        }
        return (last, at)
    }

    /// Calls `handler` with every load of `client`'s server that finishes,
    /// and when one finds the server not answering, until the token is
    /// released.
    func observe(_ client: CodegClient, handler: @escaping @MainActor (Event) -> Void) -> SnapshotObservation {
        let id = UUID()
        observers[id] = (Self.key(for: client), handler)
        return SnapshotObservation { [weak self] in
            _ = self?.observers.removeValue(forKey: id)
        }
    }

    static let cancelledLoad = ServerSnapshotLoad(folders: nil, openFolders: nil, conversations: nil,
                                                  message: nil, cancelled: true)

    private func start(key: String, client: CodegClient) -> Task<ServerSnapshotLoad, Error> {
        started[key, default: 0] += 1
        let fetch = self.fetch
        // The observers hear of a load before those who asked for it get it.
        // Told afterwards, a list that had asked took its own load for someone
        // else's and applied it a second time, over whatever the user had done
        // since: a session pinned in that moment was unpinned again.
        let task = Task<ServerSnapshotLoad, Error> { @MainActor [weak self] in
            let result = await fetch(client)
            self?.finished(key: key, result: result)
            return result
        }
        entries[key, default: Entry()].task = task
        let probe = self.probe
        let stallAfter = self.stallAfter
        entries[key]?.watch = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: stallAfter) } catch { return }
            guard let self, self.entries[key]?.task == task else { return }
            let answered = await probe(client)
            guard !Task.isCancelled, !answered, self.entries[key]?.task == task else { return }
            self.notify(key: key, .unanswered)
        }
        return task
    }

    /// The load on its way for `key` ended. There is only ever one: the next
    /// starts when this one is no longer in ``entries``.
    private func finished(key: String, result: ServerSnapshotLoad) {
        entries[key]?.watch?.cancel()
        entries[key]?.watch = nil
        entries[key]?.task = nil
        if result.anySucceeded {
            entries[key]?.last = result
            entries[key]?.lastAt = Date()
        }
        notify(key: key, .loaded(result))
    }

    private func notify(key: String, _ event: Event) {
        let handlers = observers.values.filter { $0.key == key }.map { $0.handler }
        for handler in handlers { handler(event) }
    }
}

/// Keeps a ``ServerSnapshotLoader`` observer registered while it lives.
final class SnapshotObservation {
    private let cancel: @MainActor () -> Void

    init(cancel: @escaping @MainActor () -> Void) {
        self.cancel = cancel
    }

    deinit {
        let cancel = self.cancel
        if Thread.isMainThread {
            MainActor.assumeIsolated { cancel() }
        } else {
            DispatchQueue.main.async { MainActor.assumeIsolated { cancel() } }
        }
    }
}

// MARK: - What the event sockets say changed

/// Whether anything a server's lists show changed since a given moment, as
/// its event sockets tell. Every event socket gets the server's app-wide
/// events (`conversation://changed` for a session created, renamed, deleted
/// or changing state, `folder://changed`, `conversation://attention`, …), so
/// while one is open the 25 s list pulse can skip a reload that would bring
/// nothing new (see ``ActivityModel/autoRefresh(client:interval:)``).
///
/// It only vouches for a stretch in which a socket was open the whole time:
/// one that closed, or a `__resync__` (the socket fell behind), counts as a
/// change.
final class ServerChangeFeed: @unchecked Sendable {
    static let shared = ServerChangeFeed()

    /// The events that change what the lists show.
    static let channels: Set<String> = [
        "conversation://changed", "conversations://bulk-changed", "conversation://attention",
        "conversation://background", "folder://changed", "folder-group://changed", "__resync__",
    ]

    private struct Server {
        var sockets: Set<ObjectIdentifier> = []
        /// Since when a socket has been open without a break.
        var coveredSince: TimeInterval?
        /// When the last change arrived.
        var lastChangeAt: TimeInterval?
    }

    private let lock = NSLock()
    private var servers: [String: Server] = [:]
    private let clock: () -> TimeInterval

    init(clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.clock = clock
    }

    /// Now, on the feed's clock (what ``quiet(since:baseURL:)`` compares).
    var now: TimeInterval { clock() }

    private static func key(_ baseURL: URL) -> String { baseURL.absoluteString }

    /// A socket to `baseURL` is ready: the server's events reach it.
    func socketReady(_ socket: ObjectIdentifier, baseURL: URL) {
        let now = clock()
        lock.withLock { () -> Void in
            var server = servers[Self.key(baseURL)] ?? Server()
            if server.sockets.isEmpty { server.coveredSince = now }
            server.sockets.insert(socket)
            servers[Self.key(baseURL)] = server
        }
    }

    /// A socket to `baseURL` closed.
    func socketGone(_ socket: ObjectIdentifier, baseURL: URL) {
        lock.withLock { () -> Void in
            guard var server = servers[Self.key(baseURL)], server.sockets.remove(socket) != nil else { return }
            if server.sockets.isEmpty { server.coveredSince = nil }
            servers[Self.key(baseURL)] = server
        }
    }

    /// An app-wide event arrived from `baseURL`.
    func received(channel: String, from baseURL: URL) {
        guard Self.channels.contains(channel) else { return }
        let now = clock()
        lock.withLock { () -> Void in
            var server = servers[Self.key(baseURL)] ?? Server()
            server.lastChangeAt = now
            servers[Self.key(baseURL)] = server
        }
    }

    /// Whether a socket to `baseURL` has been open since `time` (on this
    /// feed's clock) without a break, and brought no change since.
    func quiet(since time: TimeInterval, baseURL: URL) -> Bool {
        lock.withLock { () -> Bool in
            guard let server = servers[Self.key(baseURL)], let covered = server.coveredSince,
                  covered <= time else { return false }
            if let changed = server.lastChangeAt, changed >= time { return false }
            return true
        }
    }
}
