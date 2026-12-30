import Foundation

// MARK: - WebSocket attach-protocol messages

/// Client→server attach-protocol message (Rust `ClientMsg`, tagged `action`).
/// Encode-only; snake_case wire keys are spelled explicitly (request encoder
/// does not convert keys).
enum WSClientMessage: Encodable, Sendable {
    /// `sinceSeq`: the last event taken in. The server then sends what came
    /// after it (`catch_up`: also when that is nothing, or a lot) rather than
    /// a whole snapshot, if it still has those events. nil asks for the
    /// snapshot, its head first (`head_first`). A server that knows neither
    /// field ignores them.
    case attach(subscriptionId: String, connectionId: String, sinceSeq: UInt64?)
    case detach(subscriptionId: String)
    case ping
    /// Who is looking (codeg fork `crate::presence`): this client is visible,
    /// focused, how long since the user touched it, and which sessions it shows.
    /// `talking`: the person is in a Talk conversation with the sessions in
    /// `conversationIds`, which the server keeps quiet about even with the
    /// screen locked (`docs/talk-mode.md` §6); nil leaves the key out (a
    /// server without Talk).
    case presence(visible: Bool, focused: Bool, idleSecs: UInt64, conversationIds: [Int], talking: Bool? = nil)

    private enum CodingKeys: String, CodingKey {
        case action
        case subscriptionId = "subscription_id"
        case connectionId = "connection_id"
        case sinceSeq = "since_seq"
        case catchUp = "catch_up"
        case headFirst = "head_first"
        case visible, focused
        case idleSecs = "idle_secs"
        case conversationIds = "conversation_ids"
        case talking
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .attach(let sub, let conn, let since):
            try c.encode("attach", forKey: .action)
            try c.encode(sub, forKey: .subscriptionId)
            try c.encode(conn, forKey: .connectionId)
            if let since {
                try c.encode(since, forKey: .sinceSeq)
                try c.encode(true, forKey: .catchUp)
            }
            // Also when catching up: the server may have to fall back on a snapshot.
            try c.encode(true, forKey: .headFirst)
        case .detach(let sub):
            try c.encode("detach", forKey: .action)
            try c.encode(sub, forKey: .subscriptionId)
        case .ping:
            try c.encode("ping", forKey: .action)
        case .presence(let visible, let focused, let idleSecs, let conversationIds, let talking):
            try c.encode("presence", forKey: .action)
            try c.encode(visible, forKey: .visible)
            try c.encode(focused, forKey: .focused)
            try c.encode(idleSecs, forKey: .idleSecs)
            try c.encode(conversationIds, forKey: .conversationIds)
            try c.encodeIfPresent(talking, forKey: .talking)
        }
    }
}

/// Server→client attach-protocol message (Rust `ServerMsg`, tagged `type`).
/// Decoded with the shared `.convertFromSnakeCase` decoder, so keys are
/// camelCase here.
enum WSServerMessage: Decodable, Sendable {
    case snapshot(LiveSessionSnapshot)
    /// A large snapshot's short parts, ahead of it: what waits for the user.
    case snapshotHead(LiveSessionSnapshot)
    /// What came after the attach's `since_seq`, up to `high_water_seq`.
    /// Empty when nothing did.
    case replay([EventEnvelope], upTo: UInt64?)
    case event(EventEnvelope)
    case detached(reason: String)
    case pong
    case unknown

    private enum CodingKeys: String, CodingKey {
        case type, snapshot, events, envelope, reason, highWaterSeq
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .type) {
        case "snapshot":
            self = .snapshot(try c.decode(LiveSessionSnapshot.self, forKey: .snapshot))
        case "snapshot_head":
            self = .snapshotHead(try c.decode(LiveSessionSnapshot.self, forKey: .snapshot))
        case "replay":
            // One event this build can't read is skipped, as a live one is:
            // it must not cost the others, or the attach its answer.
            let events = try c.decodeIfPresent([LenientEnvelope].self, forKey: .events) ?? []
            self = .replay(events.compactMap(\.envelope),
                           upTo: (try? c.decodeIfPresent(UInt64.self, forKey: .highWaterSeq)) ?? nil)
        case "event":
            self = .event(try c.decode(EventEnvelope.self, forKey: .envelope))
        case "detached":
            self = .detached(reason: try c.decodeIfPresent(String.self, forKey: .reason) ?? "")
        case "pong":
            self = .pong
        default:
            self = .unknown
        }
    }
}

/// An event of a replay, or nil when it can't be read.
private struct LenientEnvelope: Decodable {
    let envelope: EventEnvelope?
    init(from decoder: Decoder) { envelope = try? EventEnvelope(from: decoder) }
}

// MARK: - The socket under an EventStream

/// The WebSocket an ``EventStream`` runs over: `URLSessionWebSocketTask` in the
/// app, a scripted one in the unit tests.
protocol EventSocket: AnyObject {
    func resume()
    func send(text: String)
    func receive(_ completion: @escaping @Sendable (Result<URLSessionWebSocketTask.Message, Error>) -> Void)
    func sendPing(_ pongReceived: @escaping @Sendable (Error?) -> Void)
    func cancel()
}

/// The app's socket.
final class URLSessionEventSocket: EventSocket {
    let task: URLSessionWebSocketTask

    init(task: URLSessionWebSocketTask) {
        self.task = task
    }

    func resume() { task.resume() }

    func send(text: String) {
        task.send(.string(text)) { _ in }
    }

    func receive(_ completion: @escaping @Sendable (Result<URLSessionWebSocketTask.Message, Error>) -> Void) {
        task.receive { result in completion(result) }
    }

    func sendPing(_ pongReceived: @escaping @Sendable (Error?) -> Void) {
        task.sendPing { error in pongReceived(error) }
    }

    func cancel() {
        task.cancel(with: .goingAway, reason: nil)
    }
}

// MARK: - Time for the liveness checks

/// A timer from a ``LivenessClock``.
protocol LivenessTimer: AnyObject {
    func cancel()
}

/// Time and timers for the event socket's liveness checks; the unit tests
/// drive a manual one.
protocol LivenessClock: AnyObject {
    /// Seconds on a monotonic clock.
    var now: TimeInterval { get }
    /// Run `work` once after `delay` seconds, unless cancelled first.
    func schedule(after delay: TimeInterval, _ work: @escaping @Sendable () -> Void) -> any LivenessTimer
}

/// The app's clock: uptime, and timers on a utility queue.
final class SystemLivenessClock: LivenessClock, @unchecked Sendable {
    static let shared = SystemLivenessClock()

    var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    func schedule(after delay: TimeInterval, _ work: @escaping @Sendable () -> Void) -> any LivenessTimer {
        let item = DispatchWorkItem(block: work)
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + max(0, delay), execute: item)
        return DispatchLivenessTimer(item: item)
    }
}

private final class DispatchLivenessTimer: LivenessTimer, @unchecked Sendable {
    let item: DispatchWorkItem
    init(item: DispatchWorkItem) { self.item = item }
    func cancel() { item.cancel() }
}

// MARK: - EventStream

/// A live connection to `/ws/events`. Emits decoded frames on `frames`.
/// Lifecycle: `start()` → await `.ready` → `attach(...)` → consume `.event`
/// frames → `close()`.
///
/// Underneath there is one socket, or for moments a few (``SocketRace``):
///
/// - **Opening.** Attempts overlap, about 1.5 s apart, and the first socket to
///   be ready is the stream's. `start()` gives up after 10 s, or when every
///   attempt failed; `start(retrying:)` goes on until something answers.
/// - **A socket that owes an answer** (``StreamLiveness``) isn't closed: a
///   second one is opened next to it, attached from the last event handed on,
///   and whichever delivers first stays. When it is the new one, `frames`
///   carries on with a `.replay` of what was missed (or a `.snapshot`, from a
///   server that can't), and whoever reads it needs to know nothing of the
///   change. A stream that isn't attached gets a second `.ready` instead.
/// - **The end.** A socket error, or nothing answering, ends the stream with a
///   `.closed` frame; opening another stream is then the caller's business.
///
/// An event is handed on once, whichever socket brought it. Every frame and
/// pong also tells the server's ``ServerReachability`` that it answers.
final class EventStream: @unchecked Sendable {
    enum Frame: Sendable {
        case ready
        /// What waits for the user, ahead of a large snapshot: that snapshot
        /// with its long parts empty. It confirms no attach.
        case snapshotHead(LiveSessionSnapshot)
        case snapshot(LiveSessionSnapshot)
        /// The events after the attach's `sinceSeq`, in order, none when
        /// nothing was missed; with them the stream is at `upTo`. Confirms the
        /// attach as a snapshot does.
        case replay([EventEnvelope], upTo: UInt64? = nil)
        case event(EventEnvelope)
        case detached(reason: String)
        case pong
        case closed(reason: String?)
        /// The frame just delivered was shrunk by the server to fit this socket
        /// (`frame_cut`): it is an incomplete copy, and the transcript over HTTP
        /// holds the whole thing. Follows that frame.
        case frameCut
    }

    /// Why a socket the server stopped answering was closed.
    static let noAnswerReason = "The server stopped answering."

    /// Why a socket that sent something unreadable was closed.
    static let unreadableReason = "The server sent a frame that could not be read."

    /// What the health request over HTTP found.
    enum ProbeOutcome: Equatable, Sendable {
        case alive
        case unauthorized
        /// No answer, or a status that isn't success.
        case unreachable
    }

    /// How the stream checks whether the server is there at all when no
    /// socket answers: a health request over HTTP.
    typealias Probe = @Sendable () async -> ProbeOutcome

    /// One socket, and what is known of it once it is the stream's.
    private final class Line {
        /// Unlike that of any other socket the stream has open.
        let id: Int
        let socket: any EventSocket
        // Guarded by the stream's lock.
        var liveness: StreamLiveness
        /// The server sends a large snapshot's head first, and compresses.
        var sendsHeads = false

        init(id: Int, socket: any EventSocket, liveness: StreamLiveness) {
            self.id = id
            self.socket = socket
            self.liveness = liveness
        }
    }

    /// What the stream is attached to, and how far it got: where a second
    /// socket picks up. A stream carries one subscription at a time.
    private struct Attachment {
        let subscriptionId: String
        let connectionId: String
        /// It asked for a whole snapshot, and none has come yet.
        var awaitsSnapshot: Bool
        /// The last event of the connection handed on; nil when not known.
        var seq: UInt64?
    }

    let frames: AsyncStream<Frame>
    private let continuation: AsyncStream<Frame>.Continuation
    private let url: URL
    /// The server's HTTP base URL (the forwarded events say which server).
    private let baseURL: URL
    private let token: String
    private let makeSocket: (URL, [String]) -> any EventSocket
    private let clock: any LivenessClock
    private let probe: Probe
    /// Told about every frame and pong: the server answers.
    private let reachability: ServerReachability?
    private let lock = NSLock()
    // Everything below is guarded by `lock`.
    private var isClosed = false
    /// The socket the stream runs over; nil while it opens.
    private var current: Line?
    /// The race under way (``SocketRace``), and the sockets it opened.
    private var race: SocketRace?
    private var contenders: [Line] = []
    private var attachment: Attachment?
    /// Why the last attempt failed.
    private var lastFailure: String?
    private var isStreaming = false
    private var isWatched = true
    private var checkTimer: (any LivenessTimer)?

    /// Dedicated session for the long-lived event socket. `URLSession.shared`'s
    /// default `timeoutIntervalForRequest` (60s) is an *inactivity* timeout that,
    /// on a WebSocket, fires whenever the agent goes quiet — a long tool call, a
    /// pause for a permission prompt — and tears down a perfectly healthy stream,
    /// surfacing a spurious error even though the server is fine. A live agent
    /// owns the pacing, so the socket must be allowed to sit idle indefinitely;
    /// genuine death is instead detected by the liveness checks (pings with a
    /// pong deadline). (The browser WebSocket the web client uses has no such
    /// idle timeout — this brings parity.) WebSocket tasks don't count against
    /// the session's connections per host, so a stuck one holds none back.
    static let streamSession: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 604_800   // 7 days — effectively no idle timeout
        cfg.timeoutIntervalForResource = 604_800
        cfg.waitsForConnectivity = true
        return URLSession(configuration: cfg)
    }()

    /// The largest frame a socket accepts, in bytes. `URLSessionWebSocketTask`
    /// defaults to 1 MiB, and codeg sends bigger frames: a `background_activity`
    /// event re-sends a whole growing out-of-turn turn on every update (1.3 to
    /// 1.5 MB were seen), and an attach snapshot carries a long turn's entire
    /// live message. Past the limit the receive fails with EMSGSIZE ("Message
    /// too long") and the socket is torn down, so this is set well above
    /// anything the server sends.
    static let maximumMessageSize = 64 * 1024 * 1024

    /// Make a socket task with the limits every codeg socket needs.
    static func makeTask(session: URLSession, url: URL, protocols: [String]) -> URLSessionWebSocketTask {
        let task = session.webSocketTask(with: url, protocols: protocols)
        task.maximumMessageSize = maximumMessageSize
        return task
    }

    convenience init(baseURL: URL, token: String, session: URLSession = EventStream.streamSession) {
        let reachability = ServerReachability.shared(baseURL: baseURL, token: token)
        self.init(
            baseURL: baseURL, token: token,
            makeSocket: { url, protocols in
                URLSessionEventSocket(task: EventStream.makeTask(session: session, url: url, protocols: protocols))
            },
            clock: SystemLivenessClock.shared,
            probe: EventStream.healthProbe(through: reachability),
            reachability: reachability
        )
    }

    /// A stream over sockets from `makeSocket`, timed by `clock`, asking
    /// `probe` when a pong is late (the unit tests' scripted socket and clock),
    /// and telling `reachability` what answered.
    init(baseURL: URL, token: String,
         makeSocket: @escaping (URL, [String]) -> any EventSocket,
         clock: any LivenessClock, probe: @escaping Probe,
         reachability: ServerReachability? = nil) {
        self.token = token
        self.url = EventStream.websocketURL(from: baseURL)
        self.baseURL = baseURL
        self.makeSocket = makeSocket
        self.clock = clock
        self.probe = probe
        self.reachability = reachability
        var captured: AsyncStream<Frame>.Continuation!
        self.frames = AsyncStream(bufferingPolicy: .unbounded) { captured = $0 }
        self.continuation = captured
    }

    /// The server's health probe (``ServerReachability/probe()``): one at a
    /// time for every socket and request to the server, on a fresh connection
    /// and without waiting for a network, and what it finds counts for all.
    static func healthProbe(through reachability: ServerReachability) -> Probe {
        {
            guard let status = await reachability.probe() else { return .unreachable }
            if (200..<300).contains(status) { return .alive }
            return status == 401 ? .unauthorized : .unreachable
        }
    }

    /// Extra subprotocol that declares this socket an iOS client (codeg fork
    /// presence: a phone never counts as someone at the desk, but does count
    /// as looking at the session it shows). The server still selects only
    /// `codeg-events`, so servers without presence ignore it.
    static let iosClientProtocol = "codeg-client.ios"

    /// Extra subprotocol that tells the server how large a frame this socket
    /// takes. An iOS client that sends none is held to the 1 MiB default of
    /// `URLSessionWebSocketTask`, and the server shrinks bigger frames for it.
    static let maxFrameProtocol = "codeg-max-frame.\(maximumMessageSize)"

    /// Everything the event socket offers when it connects. The last says it
    /// takes large frames compressed (``CompressedFrame``).
    static func protocols(token: String) -> [String] {
        ["codeg-events", "codeg-token.\(base64URLNoPad(token))", iosClientProtocol, maxFrameProtocol,
         CompressedFrame.protocolName]
    }

    /// Open the stream. When no socket opens it ends with `.closed`.
    func start() { open(retrying: nil) }

    /// Open the stream however long that takes, at `pace`: it ends only once a
    /// socket that opened is lost.
    func start(retrying pace: StreamRetryPace) { open(retrying: pace) }

    private func open(retrying pace: StreamRetryPace?) {
        lock.lock()
        guard !isClosed, race == nil, current == nil else { lock.unlock(); return }
        race = SocketRace(.opening, now: clock.now, firstID: 0, retry: pace)
        lock.unlock()
        runCheck()
    }

    func attach(subscriptionId: String, connectionId: String, sinceSeq: UInt64? = nil) {
        lock.lock()
        // Attached again on a socket that works: events of the attach before may
        // still be on their way, and the answer may bring them once more.
        let handedOn = attachment?.connectionId == connectionId ? attachment?.seq : nil
        let asked = Attachment(subscriptionId: subscriptionId, connectionId: connectionId,
                               awaitsSnapshot: sinceSeq == nil, seq: sinceSeq ?? handedOn)
        attachment = asked
        // The socket that is late already has its answer awaited.
        if race == nil, let line = current {
            line.liveness.onAttach(now: clock.now, wholeSnapshot: sinceSeq == nil, sendsHeads: line.sendsHeads)
        }
        let ready = race?.attempts.filter { $0.heardAt != nil }.map(\.id) ?? []
        let targets = [current].compactMap { $0 } + contenders.filter { ready.contains($0.id) }
        lock.unlock()
        for line in targets { send(Self.request(asked), on: line) }
        scheduleCheck()
    }

    private static func request(_ attachment: Attachment) -> WSClientMessage {
        .attach(subscriptionId: attachment.subscriptionId, connectionId: attachment.connectionId,
                sinceSeq: attachment.awaitsSnapshot ? nil : attachment.seq)
    }

    func detach(subscriptionId: String) {
        lock.lock()
        if attachment?.subscriptionId == subscriptionId { attachment = nil }
        lock.unlock()
        send(.detach(subscriptionId: subscriptionId))
    }

    func ping() { send(.ping) }

    /// Report this client's presence (see ``WSClientMessage/presence``).
    func reportPresence(visible: Bool, focused: Bool, idleSecs: UInt64 = 0, conversationIds: [Int],
                        talking: Bool? = nil) {
        send(.presence(visible: visible, focused: focused, idleSecs: idleSecs, conversationIds: conversationIds,
                       talking: talking))
    }

    /// A turn streams on screen: ping after 3 s of quiet instead of 8 s.
    func setStreaming(_ streaming: Bool) {
        lock.lock()
        isStreaming = streaming
        current?.liveness.attention = attention
        lock.unlock()
        scheduleCheck()
    }

    /// Whether anyone sees (or in Talk hears) what this stream brings. Without
    /// anyone it sends no pings.
    func setWatched(_ watched: Bool) {
        lock.lock()
        isWatched = watched
        current?.liveness.attention = attention
        lock.unlock()
        scheduleCheck()
    }

    private var attention: StreamLiveness.Attention {
        guard isWatched else { return .background }
        return isStreaming ? .streaming : .onScreen
    }

    /// The phone's network changed (Wi-Fi to LTE) or came back, or the app came
    /// to the front. An open socket is asked at once whether it still works, and gets a second one next to it
    /// when it doesn't say so in time: a tunnelled connection often survives
    /// the switch. A stream still opening makes an attempt at once.
    func checkLink() {
        lock.lock()
        guard !isClosed else { lock.unlock(); return }
        let now = clock.now
        race?.retryNow(now: now)
        let line = current
        let mustPing = line?.liveness.onWake(now: now) == true
        lock.unlock()
        if mustPing, let line { sendPing(line) }
        runCheck()
    }

    /// The server was heard from elsewhere: make an attempt at once, unless a
    /// socket works or has just opened.
    func tryNow() {
        lock.lock()
        guard !isClosed, let race, !race.hasAnswered else { lock.unlock(); return }
        self.race?.retryNow(now: clock.now)
        lock.unlock()
        runCheck()
    }

    func close() { end(.closedByCaller) }

    // MARK: - Private

    private func send(_ message: WSClientMessage) {
        lock.lock(); let line = current; lock.unlock()
        if let line { send(message, on: line) }
    }

    private func send(_ message: WSClientMessage, on line: Line) {
        guard let data = try? CodegJSON.encoder.encode(message),
              let text = String(data: data, encoding: .utf8) else { return }
        line.socket.send(text: text)
    }

    private enum End {
        case closedByCaller
        /// The reader is told, with why.
        case lost(String)
    }

    /// End the stream: every socket goes.
    private func end(_ end: End) {
        lock.lock()
        guard !isClosed else { lock.unlock(); return }
        isClosed = true
        let lines = [current].compactMap { $0 } + contenders
        current = nil
        contenders = []
        race = nil
        checkTimer?.cancel()
        checkTimer = nil
        lock.unlock()
        ServerChangeFeed.shared.socketGone(ObjectIdentifier(self), baseURL: baseURL)
        if case .lost(let reason) = end { continuation.yield(.closed(reason: reason)) }
        continuation.finish()
        for line in lines { line.socket.cancel() }
    }

    // MARK: - What the sockets bring

    private func receive(on line: Line) {
        line.socket.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure(let error):
                self.lost(line, reason: error.localizedDescription)
            case .success(let message):
                if self.take(message, from: line) { self.receive(on: line) }
            }
        }
    }

    /// Take in one message. Returns whether its socket is still in use.
    private func take(_ message: URLSessionWebSocketTask.Message, from line: Line) -> Bool {
        guard let data = Self.text(of: message) else {
            lost(line, reason: Self.unreadableReason)
            return false
        }
        guard heard(from: line, isPong: false) else { return false }
        let routed = Self.route(data)
        if case .ready? = routed.frames.first, Self.isDetailedReady(data) {
            lock.lock()
            line.sendsHeads = true
            lock.unlock()
        }
        // A contender's app-wide events come on the current socket too, or
        // count as missed once it wins (see `hand`).
        if let global = routed.global, isCurrent(line) {
            // What the lists show may have changed (see ``ServerChangeFeed``).
            ServerChangeFeed.shared.received(channel: global.channel, from: baseURL)
            if let handler = Self.globalEventHandler(for: global.channel) {
                handler(baseURL, global.channel, global.payload)
            }
        }
        for frame in routed.frames {
            guard hand(frame, from: line) else { return false }
        }
        return true
    }

    private func isCurrent(_ line: Line) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return current === line
    }

    /// `line` said something. The current socket thereby settles what it owed,
    /// and a race next to it is over. Returns whether `line` is still in use.
    private func heard(from line: Line, isPong: Bool) -> Bool {
        lock.lock()
        guard !isClosed, current === line || contenders.contains(where: { $0 === line }) else {
            lock.unlock()
            return false
        }
        guard current === line else {
            lock.unlock()
            reachability?.noteAnswer()
            return true
        }
        line.liveness.onInbound(now: clock.now, isPong: isPong)
        let beaten = contenders
        let raceIsOver = race != nil
        contenders = []
        race = nil
        lock.unlock()
        for contender in beaten { contender.socket.cancel() }
        if raceIsOver { scheduleCheck() }
        reachability?.noteAnswer()
        return true
    }

    /// Hand `frame` on, if it comes from the current socket or makes its
    /// socket the current one. Returns whether `line` is still in use.
    private func hand(_ frame: Frame, from line: Line) -> Bool {
        lock.lock()
        let isContender = contenders.contains { $0 === line }
        guard !isClosed, current === line || isContender else { lock.unlock(); return false }
        if isContender {
            switch frame {
            case .ready:
                // Next to a socket that owes an answer, being open wins
                // nothing: it is asked the same, and the first answer does.
                if race?.occasion == .beside, let attachment {
                    race?.heard(line.id, now: clock.now, patience: line.sendsHeads
                        ? StreamLiveness.headPatience : StreamLiveness.olderServerPatience)
                    lock.unlock()
                    send(Self.request(attachment), on: line)
                    scheduleCheck()
                    return true
                }
            case .snapshotHead:
                race?.heard(line.id, now: clock.now, patience: StreamLiveness.snapshotPatience)
                lock.unlock()
                continuation.yield(frame)
                scheduleCheck()
                return true
            case .snapshot, .replay, .detached:
                break
            case .event, .pong, .frameCut, .closed:
                lock.unlock()
                return true
            }
        }
        let replaces = isContender && race?.occasion == .beside
        let beaten = isContender ? win(line) : []
        if case .snapshotHead = frame { line.liveness.onSnapshotHead(now: clock.now) }
        let handed = counted(frame)
        lock.unlock()
        for loser in beaten { loser.socket.cancel() }
        if isContender { scheduleCheck() }
        if replaces {
            // The lists may have changed while neither socket brought anything.
            ServerChangeFeed.shared.socketGone(ObjectIdentifier(self), baseURL: baseURL)
            ServerChangeFeed.shared.socketReady(ObjectIdentifier(self), baseURL: baseURL)
        }
        // From here the server's app-wide events reach this socket.
        if case .ready = frame { ServerChangeFeed.shared.socketReady(ObjectIdentifier(self), baseURL: baseURL) }
        if let handed { continuation.yield(handed) }
        return true
    }

    /// `line` is the stream's socket from here on. Returns the others, to be
    /// closed. Called with the lock held.
    private func win(_ line: Line) -> [Line] {
        let beaten = [current].compactMap { $0 } + contenders.filter { $0 !== line }
        line.liveness = StreamLiveness(now: clock.now, samples: current?.liveness.samples ?? [], attention: attention)
        current = line
        contenders = []
        race = nil
        lastFailure = nil
        return beaten
    }

    /// Keep count of the events handed on. Returns what to hand on of `frame`:
    /// an event already handed on is not handed on again. Called with the lock
    /// held.
    private func counted(_ frame: Frame) -> Frame? {
        guard var known = attachment else { return frame }
        defer { attachment = known }
        /// Whether to hand `event` on; it is then the last one that was.
        func isNew(_ event: EventEnvelope) -> Bool {
            guard event.seq > 0, event.connectionId == known.connectionId else { return true }
            if let seen = known.seq, event.seq <= seen { return false }
            known.seq = event.seq
            return true
        }
        switch frame {
        case .snapshot(let snapshot):
            known.awaitsSnapshot = false
            known.seq = snapshot.eventSeq
        case .replay(let events, let upTo):
            known.awaitsSnapshot = false
            let missed = events.filter(isNew)
            if let upTo, upTo > (known.seq ?? 0) { known.seq = upTo }
            return .replay(missed, upTo: upTo)
        case .event(let envelope):
            if !isNew(envelope) { return nil }
        default:
            break
        }
        return frame
    }

    /// `line` failed. The stream ends with its current socket, unless a new one
    /// is already on its way.
    private func lost(_ line: Line, reason: String) {
        lock.lock()
        guard !isClosed else { lock.unlock(); return }
        if current === line {
            guard !contenders.isEmpty else {
                lock.unlock()
                end(.lost(reason))
                return
            }
            current = nil
        } else if let index = contenders.firstIndex(where: { $0 === line }) {
            contenders.remove(at: index)
            race?.failed(line.id)
        } else {
            lock.unlock()
            return
        }
        lastFailure = reason
        lock.unlock()
        line.socket.cancel()
        runCheck()
    }

    // MARK: - Liveness

    /// Arm the check timer for when the rules next need a look. Frames
    /// arriving in between need no new timer: a check that comes too early
    /// only waits again.
    private func scheduleCheck() {
        lock.lock()
        defer { lock.unlock() }
        guard !isClosed else { return }
        checkTimer?.cancel()
        checkTimer = nil
        let at = race?.nextCheckAt() ?? current?.liveness.nextCheckAt() ?? .infinity
        guard at < .infinity else { return }
        checkTimer = clock.schedule(after: max(0, at - clock.now)) { [weak self] in self?.runCheck() }
    }

    /// Do what the rules say is due.
    private func runCheck() {
        while step() {}
        scheduleCheck()
    }

    /// One thing that is due. Returns false when nothing is.
    private func step() -> Bool {
        lock.lock()
        guard !isClosed else { lock.unlock(); return false }
        let now = clock.now
        guard race != nil else {
            guard let line = current else { lock.unlock(); return false }
            switch line.liveness.onCheck(now: now) {
            case .wait:
                lock.unlock()
                return false
            case .ping:
                lock.unlock()
                sendPing(line)
            case .late:
                race = SocketRace(.beside, now: now, firstID: line.id + 1)
                lock.unlock()
            }
            return true
        }
        switch race?.next(now: now) ?? .wait {
        case .wait:
            lock.unlock()
            return false
        case .open(let id, let dropping):
            let dropped = takeContenders(dropping)
            let line = Line(id: id, socket: makeSocket(url, Self.protocols(token: token)),
                            liveness: StreamLiveness(now: now))
            contenders.append(line)
            lock.unlock()
            for contender in dropped { contender.socket.cancel() }
            line.socket.resume()
            receive(on: line)
        case .drop(let ids):
            let dropped = takeContenders(ids)
            lock.unlock()
            for contender in dropped { contender.socket.cancel() }
        case .probe:
            lock.unlock()
            runProbe()
        case .giveUp:
            let reason = contenders.isEmpty && current == nil ? lastFailure : nil
            lock.unlock()
            end(.lost(reason ?? Self.noAnswerReason))
            return false
        }
        return true
    }

    /// Take the sockets with these ids out of the race. Called with the lock
    /// held.
    private func takeContenders(_ ids: [Int]) -> [Line] {
        let taken = contenders.filter { ids.contains($0.id) }
        contenders.removeAll { ids.contains($0.id) }
        return taken
    }

    /// Send a WebSocket ping. Its pong settles what the socket owed; an error
    /// means the socket is gone.
    private func sendPing(_ line: Line) {
        line.socket.sendPing { [weak self] error in
            guard let self else { return }
            if let error {
                self.lost(line, reason: error.localizedDescription)
            } else {
                _ = self.heard(from: line, isPong: true)
            }
        }
    }

    /// No socket answers: ask the server over HTTP whether it is there. What
    /// it finds counts for the whole app; here it only ends a wait for nothing.
    private func runProbe() {
        let probe = self.probe
        Task { [weak self] in
            let outcome = await probe()
            if outcome != .alive { self?.serverIsUnreachable() }
        }
    }

    private func serverIsUnreachable() {
        lock.lock()
        let isOver = race?.endsWhenUnreachable == true
        lock.unlock()
        if isOver { end(.lost(Self.noAnswerReason)) }
    }

    /// The JSON text of a message: as it came, or unpacked.
    private static func text(of message: URLSessionWebSocketTask.Message) -> Data? {
        switch message {
        case .string(let s): return Data(s.utf8)
        case .data(let d): return CompressedFrame.inflate(d, limit: maximumMessageSize)
        @unknown default: return nil
        }
    }

    // MARK: - App-wide events

    /// The legacy global events (`{channel, payload}`) handed to
    /// ``setGlobalEventHandler(_:channel:)`` from every socket; the rest of
    /// the firehose is dropped. `app://pending-items` keeps "Waiting for you"
    /// and the badge live; `conversation-draft://changed` brings the message
    /// bar what was typed on the server's other clients (``DraftSyncCenter``);
    /// `spaces://changed`, `space-tabs://changed` and `tabs://changed` keep
    /// the Sessions pager's spaces and their tabs as the desktop has them
    /// (``SpacesModel``).
    static let forwardedChannels: Set<String> = [
        pendingItemsChannel, draftChangedChannel,
        "spaces://changed", "space-tabs://changed", "tabs://changed",
    ]
    static let pendingItemsChannel = "app://pending-items"
    static let draftChangedChannel = "conversation-draft://changed"

    /// Receives the forwarded events of every socket: the socket's server,
    /// the channel and the payload's JSON.
    typealias GlobalEventHandler = @Sendable (URL, String, Data) -> Void

    private static let handlerLock = NSLock()
    nonisolated(unsafe) private static var storedHandlers: [String: GlobalEventHandler] = [:]

    /// The handler for one forwarded channel (`app://pending-items` unless
    /// said otherwise); nil removes it.
    static func setGlobalEventHandler(_ handler: GlobalEventHandler?,
                                      channel: String = EventStream.pendingItemsChannel) {
        handlerLock.lock()
        storedHandlers[channel] = handler
        handlerLock.unlock()
    }

    private static func globalEventHandler(for channel: String) -> GlobalEventHandler? {
        handlerLock.lock()
        defer { handlerLock.unlock() }
        return storedHandlers[channel]
    }

    /// Whether a ready frame says something of its server
    /// (`{"instance", "seq", "resumed"}`; null before): such a server sends a
    /// large snapshot's head first.
    static func isDetailedReady(_ data: Data) -> Bool {
        let frame = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        return frame?["payload"] is [String: Any]
    }

    /// The frames one text message carries: none (the legacy firehose, which
    /// is ignored but for its ready signal), one, or one followed by
    /// ``Frame/frameCut`` when the server shrank it.
    static func frames(from data: Data) -> [Frame] { route(data).frames }

    /// ``frames(from:)``, plus a forwarded global event's channel and payload.
    static func route(_ data: Data) -> (frames: [Frame], global: (channel: String, payload: Data)?) {
        // The socket multiplexes the legacy firehose ({channel, payload}) with
        // the attach protocol ({type, ...}). Route on which key is present.
        var cut = false
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let channel = obj["channel"] as? String {
                if channel == "__ready__" { return ([.ready], nil) }
                // Other legacy global events are ignored, but for the forwarded
                // ones, and those that change the lists, whose payload isn't needed.
                if !forwardedChannels.contains(channel), ServerChangeFeed.channels.contains(channel) {
                    return ([], (channel, Data()))
                }
                guard forwardedChannels.contains(channel), let payload = obj["payload"],
                      let json = try? JSONSerialization.data(withJSONObject: payload, options: [.fragmentsAllowed])
                else { return ([], nil) }
                return ([], (channel, json))
            }
            guard obj["type"] is String else { return ([], nil) }
            cut = (obj["frame_cut"] as? Bool) == true
        }
        guard let message = try? CodegJSON.decoder.decode(WSServerMessage.self, from: data) else { return ([], nil) }
        let frame: Frame
        switch message {
        case .snapshot(let snapshot): frame = .snapshot(snapshot)
        case .snapshotHead(let snapshot): frame = .snapshotHead(snapshot)
        case .replay(let events, let upTo): frame = .replay(events, upTo: upTo)
        case .event(let envelope): frame = .event(envelope)
        case .detached(let reason): frame = .detached(reason: reason)
        case .pong: frame = .pong
        case .unknown: return ([], nil)
        }
        return (cut ? [frame, .frameCut] : [frame], nil)
    }

    // MARK: - Helpers

    static func base64URLNoPad(_ string: String) -> String {
        Data(string.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func websocketURL(from baseURL: URL) -> URL {
        // Append the endpoint to the configured server URL so deployments under
        // a reverse-proxy path (e.g. https://host/codeg) keep their base path.
        let endpointURL = baseURL
            .appendingPathComponent("ws")
            .appendingPathComponent("events")
        var components = URLComponents(url: endpointURL, resolvingAgainstBaseURL: false)
        components?.scheme = (baseURL.scheme == "https") ? "wss" : "ws"
        components?.query = nil
        return components?.url ?? endpointURL
    }
}
