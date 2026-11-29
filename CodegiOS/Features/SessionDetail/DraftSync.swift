import Foundation

/// Draft sync: what is typed in a session's message bar follows the user
/// between the clients of one codeg server, the iPhone, the desk's windows
/// and a browser (codeg fork `docs/draft-sync.md`, the desktop's
/// `src/lib/draft-sync.ts`, which this mirrors).
///
/// The server keeps one draft per conversation with a revision that grows on
/// every save. A client saves against the revision it last saw; when another
/// device saved in between, the save is refused and the newer draft comes
/// back. Every stored save also goes out on `conversation-draft://changed`.
///
/// What arrives from another device goes into the message bar live while the
/// bar is empty or still holds exactly what was last in sync. If the user has
/// edits the server hasn't seen, nothing is overwritten: the bar asks, "Draft
/// changed on <device>", Use It / Keep Mine, and saves nothing meanwhile.
/// Sending (a queued message counts) clears the draft everywhere. Text only:
/// attachments stay on the iPhone, and so does a new session's draft.
@MainActor
final class DraftSyncController {
    struct Identity: Equatable, Sendable {
        /// This controller: tells its own saves from everyone else's when
        /// they come back as events.
        var clientID: String
        /// This app install.
        var deviceID: String
        /// What the other devices call this one.
        var deviceName: String?
        var deviceKind = "ios"
    }

    /// "Draft changed on <device>": another device's draft waits because the
    /// user has edits here the server hasn't seen.
    struct Notice: Equatable, Sendable {
        let deviceName: String?
        let deviceKind: String?
        /// The other device sent its message: taking it empties the bar.
        let cleared: Bool
        let rev: Int
    }

    let conversationID: Int
    let identity: Identity
    private let load: @MainActor (Int) async throws -> ConversationDraft?
    private let save: @MainActor (SetConversationDraftBody) async throws -> ConversationDraftSaveResult
    /// The bar's text now; nil while it can't be looked at.
    private let readLocal: @MainActor () -> String?
    /// Put another device's draft in the bar.
    private let applyRemote: @MainActor (ConversationDraft) -> Void
    var onNotice: (@MainActor (Notice?) -> Void)?
    /// How long typing must pause before the draft is saved.
    var debounce: Duration = .milliseconds(600)

    /// The server revision saves are made against.
    private var rev = 0
    /// The bar's text at the last revision it was in sync with; nil while it
    /// never was.
    private var syncedText: String?
    private(set) var isAttached = false
    private var attachSeq = 0
    /// Another device's draft the user is being asked about.
    private(set) var pending: ConversationDraft?
    /// A draft that came while it couldn't be looked at: looked at once it can.
    private var deferred: ConversationDraft?
    private var timer: Task<Void, Never>?
    private(set) var isSaving = false
    private var again = false
    private var clearAfterFlight = false
    private var isPaused = false
    private var isDisposed = false

    init(conversationID: Int, identity: Identity,
         load: @escaping @MainActor (Int) async throws -> ConversationDraft?,
         save: @escaping @MainActor (SetConversationDraftBody) async throws -> ConversationDraftSaveResult,
         readLocal: @escaping @MainActor () -> String?,
         applyRemote: @escaping @MainActor (ConversationDraft) -> Void) {
        self.conversationID = conversationID
        self.identity = identity
        self.load = load
        self.save = save
        self.readLocal = readLocal
        self.applyRemote = applyRemote
    }

    /// The notice to show now.
    var notice: Notice? { pending.map(Self.notice(for:)) }

    /// Read the server's draft and settle the bar with it: when the session
    /// opens, and again after the app comes back or its socket reconnects.
    func attach() async {
        attachSeq &+= 1
        let seq = attachSeq
        let server: ConversationDraft?
        do {
            server = try await load(conversationID)
        } catch {
            return
        }
        guard !isDisposed, seq == attachSeq else { return }
        let firstTime = !isAttached
        isAttached = true
        let candidate = Self.newer(server, deferred)
        deferred = nil
        settle(candidate, firstTime: firstTime)
    }

    private func settle(_ server: ConversationDraft?, firstTime: Bool) {
        guard !isPaused, let text = readLocal() else {
            deferred = Self.newer(deferred, server)
            return
        }
        if !firstTime, let synced = syncedText {
            // Back after a while away: only what changed meanwhile matters.
            if let server, server.rev > rev {
                receive(server)
            } else {
                if let server, server.rev < rev { rev = server.rev }
                if text != synced { schedulePush(after: .zero) }
            }
            return
        }
        guard let server else {
            rev = 0
            syncedText = ""
            if !text.isEmpty { schedulePush(after: .zero) }
            return
        }
        if text == server.text {
            adopt(server.rev, server.text)
        } else if Self.isBlank(text) {
            apply(server)
        } else if server.text.isEmpty || (server.deviceId != nil && server.deviceId == identity.deviceID) {
            // The bar has a draft of its own: it wins over nothing, and over
            // an older copy this iPhone saved.
            rev = server.rev
            syncedText = server.text
            schedulePush(after: .zero)
        } else {
            ask(server)
        }
    }

    /// Another device's draft: from the event, or a refused save's answer.
    func receive(_ draft: ConversationDraft) {
        guard !isDisposed, draft.conversationId == conversationID, draft.rev > rev else { return }
        if let pending, draft.rev <= pending.rev { return }
        guard isAttached, !isPaused else {
            deferred = Self.newer(deferred, draft)
            return
        }
        if draft.clientId == identity.clientID {
            // This controller's own save, seen before its answer.
            adopt(draft.rev, draft.text)
            if !isSaving, let text = readLocal(), text != draft.text { schedulePush(after: .zero) }
            return
        }
        guard let text = readLocal() else {
            deferred = Self.newer(deferred, draft)
            return
        }
        if text == draft.text {
            adopt(draft.rev, draft.text)
            setPending(nil)
        } else if Self.isBlank(text) || (syncedText != nil && text == syncedText) {
            apply(draft)
        } else {
            ask(draft)
        }
    }

    /// The user changed the bar's text.
    func localChanged() {
        guard !isDisposed, !isPaused, isAttached, pending == nil else { return }
        schedulePush(after: debounce)
    }

    /// The bar's text went (sent, queued, into the turn, a side question):
    /// clear the draft for every client.
    func sent() {
        guard !isDisposed, !isPaused else { return }
        cancelTimer()
        again = false
        syncedText = ""
        setPending(nil)
        if isSaving {
            clearAfterFlight = true
        } else {
            beginClear()
        }
    }

    /// Use It: take the other device's draft into the bar.
    func takeRemote() {
        guard !isDisposed, let pending else { return }
        apply(pending)
    }

    /// Keep Mine: keep the bar as it is and save it over the other draft.
    func keepLocal() {
        guard !isDisposed, let pending else { return }
        rev = pending.rev
        syncedText = pending.text
        setPending(nil)
        schedulePush(after: .zero)
    }

    /// Nothing is saved or applied while paused (the screen is going away);
    /// what came meanwhile is looked at after.
    func setPaused(_ paused: Bool) {
        guard !isDisposed, paused != isPaused else { return }
        isPaused = paused
        if paused {
            cancelTimer()
            if let pending {
                deferred = Self.newer(deferred, pending)
                setPending(nil)
            }
            return
        }
        let waiting = deferred
        deferred = nil
        if let waiting, isAttached { receive(waiting) }
    }

    func dispose() {
        isDisposed = true
        cancelTimer()
    }

    // MARK: - Internals

    private static func isBlank(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func newer(_ a: ConversationDraft?, _ b: ConversationDraft?) -> ConversationDraft? {
        guard let a else { return b }
        guard let b else { return a }
        return b.rev > a.rev ? b : a
    }

    private static func notice(for draft: ConversationDraft) -> Notice {
        Notice(deviceName: draft.deviceName, deviceKind: draft.deviceKind, cleared: draft.text.isEmpty,
               rev: draft.rev)
    }

    private func adopt(_ rev: Int, _ text: String) {
        self.rev = rev
        syncedText = text
    }

    private func apply(_ draft: ConversationDraft) {
        cancelTimer()
        applyRemote(draft)
        adopt(draft.rev, readLocal() ?? draft.text)
        setPending(nil)
    }

    private func ask(_ draft: ConversationDraft) {
        cancelTimer()
        setPending(draft)
    }

    private func setPending(_ draft: ConversationDraft?) {
        let had = pending != nil
        pending = draft
        if let draft {
            onNotice?(Self.notice(for: draft))
        } else if had {
            onNotice?(nil)
        }
    }

    private func cancelTimer() {
        timer?.cancel()
        timer = nil
    }

    private func schedulePush(after delay: Duration) {
        cancelTimer()
        timer = Task { [weak self] in
            if delay > .zero {
                try? await Task.sleep(for: delay)
            } else {
                await Task.yield()
            }
            guard !Task.isCancelled, let self else { return }
            self.timer = nil
            await self.push()
        }
    }

    private func body(text: String, force: Bool) -> SetConversationDraftBody {
        SetConversationDraftBody(conversationId: conversationID, text: text, baseRev: rev, force: force,
                                 clientId: identity.clientID, deviceId: identity.deviceID,
                                 deviceName: identity.deviceName, deviceKind: identity.deviceKind)
    }

    private func push() async {
        guard !isDisposed, !isPaused, isAttached, pending == nil else { return }
        if isSaving {
            again = true
            return
        }
        guard let text = readLocal() else { return }
        if let syncedText, text == syncedText { return }
        isSaving = true
        let result: ConversationDraftSaveResult
        do {
            result = try await save(body(text: text, force: false))
        } catch {
            // Not saved (offline, or too long to share): it stays here, and
            // the next edit or the next look at the server tries again.
            isSaving = false
            afterFlight()
            return
        }
        isSaving = false
        guard !isDisposed else { return }
        if result.isConflict {
            receive(result.draft)
        } else if result.draft.rev >= rev {
            adopt(result.draft.rev, text)
        }
        afterFlight()
    }

    private func afterFlight() {
        guard !isDisposed else { return }
        if clearAfterFlight {
            clearAfterFlight = false
            beginClear()
        } else if again {
            again = false
            schedulePush(after: .zero)
        }
    }

    /// Taken at once, so no save starts before the clear does.
    private func beginClear() {
        isSaving = true
        Task { await self.clear() }
    }

    private func clear() async {
        let result = try? await save(body(text: "", force: true))
        isSaving = false
        guard !isDisposed else { return }
        if let result, result.draft.rev >= rev {
            rev = result.draft.rev
            syncedText = result.draft.text
        }
        afterFlight()
    }
}

/// Hands `conversation-draft://changed` from the app's event sockets to the
/// session models that follow that conversation on that server.
@MainActor
final class DraftSyncCenter {
    static let shared = DraftSyncCenter()
    static let channel = "conversation-draft://changed"

    private struct Key: Hashable {
        let server: String
        let conversationID: Int
    }

    private final class Weak {
        weak var controller: DraftSyncController?
        init(_ controller: DraftSyncController) { self.controller = controller }
    }

    private var controllers: [Key: [Weak]] = [:]
    /// The app's event sockets hand the event here (see `forwardEvents()`).
    var isForwarding = false

    init() {}

    /// The same server, whatever the trailing slash.
    static func serverKey(_ baseURL: URL) -> String {
        var text = baseURL.absoluteString.lowercased()
        while text.hasSuffix("/") { text.removeLast() }
        return text
    }

    func register(_ controller: DraftSyncController, baseURL: URL) {
        let key = Key(server: Self.serverKey(baseURL), conversationID: controller.conversationID)
        var list = (controllers[key] ?? []).filter { $0.controller != nil && $0.controller !== controller }
        list.append(Weak(controller))
        controllers[key] = list
    }

    func unregister(_ controller: DraftSyncController, baseURL: URL) {
        let key = Key(server: Self.serverKey(baseURL), conversationID: controller.conversationID)
        let list = (controllers[key] ?? []).filter { $0.controller != nil && $0.controller !== controller }
        controllers[key] = list.isEmpty ? nil : list
    }

    /// A forwarded event from a socket to `baseURL`.
    func receive(channel: String, payload: Data, from baseURL: URL) {
        guard channel == Self.channel,
              let draft = try? CodegJSON.decoder.decode(ConversationDraft.self, from: payload) else { return }
        let key = Key(server: Self.serverKey(baseURL), conversationID: draft.conversationId)
        for entry in controllers[key] ?? [] { entry.controller?.receive(draft) }
    }
}

/// This iPhone's part in draft sync: whether it takes part, and its device id.
enum DraftSyncPreferences {
    /// "Sync drafts across devices" (Settings › General). On unless turned off.
    static let enabledKey = "codeg.draftSync.enabled"
    static let deviceIDKey = "codeg.draftSync.deviceID"

    static func isEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: enabledKey) as? Bool ?? true
    }

    /// Stable for this install: a draft this iPhone saved earlier is an older
    /// copy of its own, not another device's.
    static func deviceID(_ defaults: UserDefaults = .standard) -> String {
        if let stored = defaults.string(forKey: deviceIDKey), !stored.isEmpty { return stored }
        let made = "ios-" + UUID().uuidString.lowercased()
        defaults.set(made, forKey: deviceIDKey)
        return made
    }
}
