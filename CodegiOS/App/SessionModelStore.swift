import UIKit

/// Owns the session screens' models, above the navigation containers, keyed
/// by server endpoint and conversation. A screen that is rebuilt (the iPad
/// switching between its split view and its tabs, a tab switched away and
/// back) is handed the same model, with its transcript, draft, live turn and
/// event socket, instead of starting a new one that loads and connects again.
///
/// Screens hold a model through a ``SessionLease`` between `onAppear` and
/// `onDisappear`. Once no screen holds it for `grace`, the model is
/// suspended (its sockets close, as leaving the screen always did) and kept,
/// so opening the session again is instant; only the `keepSuspended` most
/// recently used suspended models are kept.
@MainActor
final class SessionModelStore {
    enum Target: Hashable {
        case conversation(Int)
        case draft(UUID)
    }

    struct Key: Hashable {
        let server: UUID
        /// `TranscriptCache.serverKey`: a new URL or token is a new model.
        let endpoint: String
        let target: Target
    }

    private final class Entry {
        let model: SessionDetailViewModel
        var holders: Set<UUID> = []
        var suspendTask: Task<Void, Never>?
        var lastUsed = Date()

        init(model: SessionDetailViewModel) {
            self.model = model
        }
    }

    private var entries: [Key: Entry] = [:]
    /// Conversations a notification or a link opened before their model was
    /// made: the model opens at the latest message.
    private var openAtLatest: Set<Int> = []
    /// Conversations a message search hit opened before their model was
    /// made: the model opens at that message.
    private var openAtMessage: [Int: TranscriptJumpRequest] = [:]
    /// How long a model may go unheld before it is suspended: a screen rebuilt
    /// around it (old one gone, new one not yet on screen) holds it again
    /// well within this.
    var grace: Duration = .milliseconds(700)
    /// While a send is still being handed to the server, suspension waits.
    var busyRetry: Duration = .seconds(2)
    static let keepSuspended = 6

    /// Where models keep transcripts between openings.
    var transcriptCache: TranscriptCache? = .shared
    /// What the session lists know of a conversation, shown while it loads.
    var summaryLookup: (@MainActor (Int) -> ConversationSummary?)?
    /// Builds models (tests inject scripted event sockets here).
    var makeModel: (@MainActor (CodegClient, Int, TranscriptCache?) -> SessionDetailViewModel)?

    private var memoryWarning: NSObjectProtocol?

    init() {
        KeptSessionStores.add(self)
        memoryWarning = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.dropSuspended(keeping: 0) }
        }
    }

    // MARK: - Models

    func key(server: ServerProfile, client: CodegClient, target: Target) -> Key {
        Key(server: server.id, endpoint: TranscriptCache.serverKey(for: client), target: target)
    }

    /// The model for an existing conversation, made on first use.
    func model(server: ServerProfile, client: CodegClient, conversationID: Int) -> SessionDetailViewModel {
        let key = key(server: server, client: client, target: .conversation(conversationID))
        if let entry = entries[key] { return entry.model }
        let model = makeModel?(client, conversationID, transcriptCache)
            ?? SessionDetailViewModel(client: client, conversationID: conversationID, transcriptCache: transcriptCache)
        model.prime(summary: summaryLookup?(conversationID))
        if openAtLatest.remove(conversationID) != nil { model.requestOpenAtLatest(onScreen: false) }
        if let request = openAtMessage.removeValue(forKey: conversationID) { model.requestJump(request) }
        entries[key] = Entry(model: model)
        return model
    }

    /// A notification or a link opens this conversation: at its latest
    /// message, not where the reader left it. A screen showing it jumps there.
    func requestOpenAtLatest(conversationID: Int) {
        openAtMessage.removeValue(forKey: conversationID)
        let kept = entries.filter { $0.key.target == .conversation(conversationID) }
        guard !kept.isEmpty else {
            openAtLatest.insert(conversationID)
            return
        }
        for entry in kept.values {
            entry.model.requestOpenAtLatest(onScreen: !entry.holders.isEmpty)
        }
    }

    /// A message search hit opens this conversation at that message. A kept
    /// model (on screen or not) goes there; otherwise the one made next does.
    func requestOpen(conversationID: Int, at request: TranscriptJumpRequest) {
        openAtLatest.remove(conversationID)
        let kept = entries.filter { $0.key.target == .conversation(conversationID) }
        guard !kept.isEmpty else {
            openAtMessage[conversationID] = request
            return
        }
        for entry in kept.values { entry.model.requestJump(request) }
    }

    /// The model for a new task's draft, made on first use.
    func model(server: ServerProfile, client: CodegClient, draft request: NewSessionRequest) -> SessionDetailViewModel {
        let key = key(server: server, client: client, target: .draft(request.id))
        if let entry = entries[key] { return entry.model }
        let model = SessionDetailViewModel(client: client, newSession: request, transcriptCache: transcriptCache)
        entries[key] = Entry(model: model)
        return model
    }

    /// The model kept for the draft of `requestID` (on any server), if any.
    func draftModel(requestID: UUID) -> SessionDetailViewModel? {
        entries.first { $0.key.target == .draft(requestID) }?.value.model
    }

    func lease(server: ServerProfile, client: CodegClient, target: Target) -> SessionLease {
        SessionLease(store: self, key: key(server: server, client: client, target: target))
    }

    /// The model kept for `conversationID` on any server (tests, prefetch).
    func existingModel(conversationID: Int) -> SessionDetailViewModel? {
        entries.first { $0.key.target == .conversation(conversationID) }?.value.model
    }

    /// The model kept for `conversationID` on the server `server` at
    /// `endpoint` (`TranscriptCache.serverKey`), on screen or not
    /// (``ReplyPrefetch``).
    func existingModel(server: UUID, endpoint: String, conversationID: Int) -> SessionDetailViewModel? {
        entries[Key(server: server, endpoint: endpoint, target: .conversation(conversationID))]?.model
    }

    /// The models a screen shows right now (``ReplyFinishingTime``).
    var heldModels: [SessionDetailViewModel] {
        entries.values.filter { !$0.holders.isEmpty }.map(\.model)
    }

    /// A fork moved `conversationID` to the forked session in place (its
    /// history now ends where the fork was taken): reload a kept model, so no
    /// screen shows the original's history under the fork's id, and forget a
    /// cached transcript of it.
    func reloadAfterInPlaceFork(server: ServerProfile, client: CodegClient, conversationID: Int,
                                connectionID: String?) async {
        let key = key(server: server, client: client, target: .conversation(conversationID))
        if let model = entries[key]?.model {
            await model.reloadAfterInPlaceFork(connectionID: connectionID)
        } else if let cache = transcriptCache {
            await cache.remove(serverKey: key.endpoint, conversationID: conversationID)
        }
    }

    /// A session was renamed from a list: a kept model of it shows the name.
    func applyTitle(serverID: UUID, client: CodegClient, conversationID: Int, title: String?) {
        existingModel(server: serverID, endpoint: TranscriptCache.serverKey(for: client),
                      conversationID: conversationID)?.adoptTitle(title)
    }

    /// A session moved to another project (Move to Project…): a kept model of
    /// it shows the project it is in now and connects where it runs now
    /// (``SessionDetailViewModel/adoptMove(_:folder:)``), on screen or not; a
    /// kept model of a sub-session that moved with it reads its row again
    /// before its next connect.
    func applyMove(serverID: UUID, client: CodegClient, result: SessionMoveResult, folder: FolderDetail?) {
        let endpoint = TranscriptCache.serverKey(for: client)
        func kept(_ conversationID: Int) -> SessionDetailViewModel? {
            entries[Key(server: serverID, endpoint: endpoint, target: .conversation(conversationID))]?.model
        }
        kept(result.conversation.id)?.adoptMove(result.conversation, folder: folder)
        for child in result.movedChildren {
            kept(child)?.adoptMove(nil, folder: folder)
        }
    }

    /// Conversations a screen shows right now.
    var heldConversationIDs: Set<Int> {
        Set(entries.compactMap { key, entry in
            guard !entry.holders.isEmpty, case .conversation(let id) = key.target else { return nil }
            return id
        })
    }

    // MARK: - Holding

    fileprivate func acquire(_ key: Key, holder: UUID) {
        guard let entry = entries[key] else { return }
        entry.holders.insert(holder)
        entry.lastUsed = Date()
        entry.suspendTask?.cancel()
        entry.suspendTask = nil
        if entry.model.isSuspended {
            let model = entry.model
            Task { await model.resume() }
        }
    }

    fileprivate func release(_ key: Key, holder: UUID) {
        guard let entry = entries[key] else { return }
        entry.holders.remove(holder)
        entry.lastUsed = Date()
        guard entry.holders.isEmpty else { return }
        scheduleSuspend(entry, key: key, after: grace)
    }

    private func scheduleSuspend(_ entry: Entry, key: Key, after delay: Duration) {
        entry.suspendTask?.cancel()
        entry.suspendTask = Task { [weak self, weak entry] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self, let entry, entry.holders.isEmpty else { return }
            // A send still being handed to the server finishes first; leaving
            // the screen right after Send must not lose the message.
            if entry.model.isHandingOffSend {
                self.scheduleSuspend(entry, key: key, after: self.busyRetry)
                return
            }
            entry.suspendTask = nil
            entry.model.suspend()
            self.dropSuspended(keeping: Self.keepSuspended)
        }
    }

    /// Forget suspended models beyond the `keeping` most recently used.
    private func dropSuspended(keeping: Int) {
        let suspended = entries.filter { $0.value.holders.isEmpty && $0.value.model.isSuspended }
            .sorted { $0.value.lastUsed > $1.value.lastUsed }
        for (key, _) in suspended.dropFirst(keeping) {
            entries.removeValue(forKey: key)
        }
    }

    /// Close and forget every model (the server changed).
    func removeAll() {
        for entry in entries.values {
            entry.suspendTask?.cancel()
            entry.model.suspend()
        }
        entries.removeAll()
        openAtLatest.removeAll()
        openAtMessage.removeAll()
    }
}

/// A screen's claim on a model in ``SessionModelStore``: acquired while the
/// screen is on screen, released when it goes away.
struct SessionLease {
    fileprivate weak var store: SessionModelStore?
    fileprivate let key: SessionModelStore.Key

    @MainActor func acquire(_ holder: UUID) { store?.acquire(key, holder: holder) }
    @MainActor func release(_ holder: UUID) { store?.release(key, holder: holder) }
}
