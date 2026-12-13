import Foundation

// MARK: - WebSocket attach-protocol messages

/// Client→server attach-protocol message (Rust `ClientMsg`, tagged `action`).
/// Encode-only; snake_case wire keys are spelled explicitly (request encoder
/// does not convert keys).
enum WSClientMessage: Encodable, Sendable {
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
            try c.encodeIfPresent(since, forKey: .sinceSeq)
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
    case replay([EventEnvelope])
    case event(EventEnvelope)
    case detached(reason: String)
    case pong
    case unknown

    private enum CodingKeys: String, CodingKey {
        case type, snapshot, events, envelope, reason
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .type) {
        case "snapshot":
            self = .snapshot(try c.decode(LiveSessionSnapshot.self, forKey: .snapshot))
        case "replay":
            self = .replay(try c.decodeIfPresent([EventEnvelope].self, forKey: .events) ?? [])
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

/// A live WebSocket connection to `/ws/events`. Emits decoded frames on
/// `frames`. Lifecycle: `start()` → await `.ready` → `attach(...)` → consume
/// `.event` frames → `close()`. Reconnection is the caller's responsibility
/// (Phase 1 reconnects by creating a fresh stream).
///
/// The stream notices a dead socket by itself (see ``StreamLiveness``): no
/// ready frame within 10 s of opening, or no pong to a ping within the
/// deadline and no answer to a health request either, ends it with a
/// `.closed` frame, as a socket error does. Every frame and pong also tells
/// the server's ``ServerReachability`` that it answers.
final class EventStream: @unchecked Sendable {
    enum Frame: Sendable {
        case ready
        case snapshot(LiveSessionSnapshot)
        case replay([EventEnvelope])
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

    /// How the stream checks whether the server is there when a pong is late:
    /// a health request over HTTP.
    typealias Probe = @Sendable () async -> StreamLiveness.ProbeOutcome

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
    private var socket: (any EventSocket)?
    private var isClosed = false
    /// Guarded by `lock`.
    private var liveness: StreamLiveness
    private var checkTimer: (any LivenessTimer)?

    /// Dedicated session for the long-lived event socket. `URLSession.shared`'s
    /// default `timeoutIntervalForRequest` (60s) is an *inactivity* timeout that,
    /// on a WebSocket, fires whenever the agent goes quiet — a long tool call, a
    /// pause for a permission prompt — and tears down a perfectly healthy stream,
    /// surfacing a spurious error even though the server is fine. A live agent
    /// owns the pacing, so the socket must be allowed to sit idle indefinitely;
    /// genuine death is instead detected by the liveness checks (pings with a
    /// pong deadline). (The browser WebSocket the web client uses has no such
    /// idle timeout — this brings parity.)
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
        self.liveness = StreamLiveness(now: clock.now)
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

    /// Everything the event socket offers when it connects.
    static func protocols(token: String) -> [String] {
        ["codeg-events", "codeg-token.\(base64URLNoPad(token))", iosClientProtocol, maxFrameProtocol]
    }

    func start() {
        let newSocket = makeSocket(url, Self.protocols(token: token))
        lock.lock()
        socket = newSocket
        liveness.reset(now: clock.now)
        lock.unlock()
        newSocket.resume()
        receiveLoop()
        scheduleCheck()
    }

    func attach(subscriptionId: String, connectionId: String, sinceSeq: UInt64? = nil) {
        send(.attach(subscriptionId: subscriptionId, connectionId: connectionId, sinceSeq: sinceSeq))
    }

    func detach(subscriptionId: String) { send(.detach(subscriptionId: subscriptionId)) }

    func ping() { send(.ping) }

    /// Report this client's presence (see ``WSClientMessage/presence``).
    func reportPresence(visible: Bool, focused: Bool, idleSecs: UInt64 = 0, conversationIds: [Int],
                        talking: Bool? = nil) {
        send(.presence(visible: visible, focused: focused, idleSecs: idleSecs, conversationIds: conversationIds,
                       talking: talking))
    }

    /// A turn streams on screen: ping after 5 s of quiet instead of 20 s.
    func setStreaming(_ streaming: Bool) {
        lock.lock()
        liveness.streaming = streaming
        lock.unlock()
        scheduleCheck()
    }

    /// The phone's network changed (Wi-Fi to LTE) or came back: the socket
    /// must answer within 4 s, or it is closed at once (no probe), and the
    /// caller opens a new one. Not dropped outright: a tunnelled connection
    /// often survives the switch.
    func checkLink() {
        lock.lock()
        guard !isClosed else { lock.unlock(); return }
        let mustPing = liveness.onWake(now: clock.now)
        let current = socket
        lock.unlock()
        if mustPing { sendPing(current) }
        scheduleCheck()
    }

    func close() {
        lock.lock()
        let alreadyClosed = isClosed
        isClosed = true
        let current = socket
        checkTimer?.cancel()
        checkTimer = nil
        lock.unlock()
        guard !alreadyClosed else { return }
        ServerChangeFeed.shared.socketGone(ObjectIdentifier(self), baseURL: baseURL)
        current?.cancel()
        continuation.finish()
    }

    // MARK: - Private

    private func send(_ message: WSClientMessage) {
        guard let data = try? CodegJSON.encoder.encode(message),
              let text = String(data: data, encoding: .utf8) else { return }
        lock.lock(); let current = socket; lock.unlock()
        current?.send(text: text)
    }

    private func receiveLoop() {
        lock.lock(); let current = socket; lock.unlock()
        current?.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure(let error):
                self.finish(reason: error.localizedDescription)
            case .success(let message):
                self.lock.lock()
                let closed = self.isClosed
                if !closed { self.liveness.onInbound(now: self.clock.now, isPong: false) }
                self.lock.unlock()
                self.reachability?.noteAnswer()
                self.handle(message)
                if !closed { self.receiveLoop() }
            }
        }
    }

    private func finish(reason: String?) {
        lock.lock()
        let already = isClosed
        isClosed = true
        checkTimer?.cancel()
        checkTimer = nil
        lock.unlock()
        guard !already else { return }
        ServerChangeFeed.shared.socketGone(ObjectIdentifier(self), baseURL: baseURL)
        continuation.yield(.closed(reason: reason))
        continuation.finish()
    }

    /// The socket is dead: report it, then let it go.
    private func die(reason: String) {
        lock.lock(); let current = socket; lock.unlock()
        finish(reason: reason)
        current?.cancel()
    }

    // MARK: - Liveness

    /// Arm the check timer for when ``StreamLiveness`` next needs a look.
    /// Frames arriving in between need no new timer: a check that comes too
    /// early only waits again.
    private func scheduleCheck() {
        lock.lock()
        defer { lock.unlock() }
        guard !isClosed else { return }
        checkTimer?.cancel()
        let delay = liveness.nextCheckAt() - clock.now
        checkTimer = clock.schedule(after: max(0, delay)) { [weak self] in self?.runCheck() }
    }

    private func runCheck() {
        lock.lock()
        guard !isClosed else { lock.unlock(); return }
        let now = clock.now
        let action = liveness.onCheck(now: now)
        let current = socket
        lock.unlock()
        switch action {
        case .wait:
            scheduleCheck()
        case .ping:
            sendPing(current)
            scheduleCheck()
        case .probe:
            runProbe(startedAt: now)
            scheduleCheck()
        case .dead:
            die(reason: Self.noAnswerReason)
        }
    }

    /// Send a WebSocket ping. Its pong settles the check; an error means the
    /// socket is gone.
    private func sendPing(_ target: (any EventSocket)?) {
        target?.sendPing { [weak self] error in
            guard let self else { return }
            if let error {
                self.die(reason: error.localizedDescription)
                return
            }
            self.lock.lock()
            if !self.isClosed { self.liveness.onInbound(now: self.clock.now, isPong: true) }
            self.lock.unlock()
            self.reachability?.noteAnswer()
        }
    }

    /// A pong is overdue: ask the server over HTTP whether it is there.
    private func runProbe(startedAt: TimeInterval) {
        let probe = self.probe
        Task { [weak self] in
            let outcome = await probe()
            self?.probeSettled(outcome, startedAt: startedAt)
        }
    }

    private func probeSettled(_ outcome: StreamLiveness.ProbeOutcome, startedAt: TimeInterval) {
        lock.lock()
        guard !isClosed else { lock.unlock(); return }
        let now = clock.now
        let verdict = liveness.onProbeResult(now: now, outcome: outcome, elapsed: now - startedAt)
        let current = socket
        lock.unlock()
        switch verdict {
        case .extend:
            // A write is what makes a dead connection fail fast.
            sendPing(current)
            scheduleCheck()
        case .dead:
            die(reason: Self.noAnswerReason)
        case .ignored:
            break
        }
    }

    private func handle(_ message: URLSessionWebSocketTask.Message) {
        let data: Data
        switch message {
        case .string(let s): data = Data(s.utf8)
        case .data(let d): data = d
        @unknown default: return
        }
        decode(data)
    }

    private func decode(_ data: Data) {
        let routed = Self.route(data)
        if let global = routed.global {
            // What the lists show may have changed (see ``ServerChangeFeed``).
            ServerChangeFeed.shared.received(channel: global.channel, from: baseURL)
            if let handler = Self.globalEventHandler(for: global.channel) {
                handler(baseURL, global.channel, global.payload)
            }
        }
        for frame in routed.frames {
            // From here the server's app-wide events reach this socket.
            if case .ready = frame { ServerChangeFeed.shared.socketReady(ObjectIdentifier(self), baseURL: baseURL) }
            continuation.yield(frame)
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
        case .replay(let events): frame = .replay(events)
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
