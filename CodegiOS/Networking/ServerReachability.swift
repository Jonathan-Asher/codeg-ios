import Foundation

// MARK: - The rules

/// Whether a codeg server answers, judged by round trips alone.
///
/// The phone can have a network while the server can't be reached: the box is
/// off while the tailnet is up, or the link goes one-way for minutes on mobile
/// data (the phone's packets reach the box, its replies never come back). A
/// request then hangs until URLSession gives up, 30 s to minutes later, and a
/// socket looks alive until its pong deadline passes. A slow answer is not that:
/// an agent spawning, a long turn or a busy server all take time and still
/// answer. So only a round trip with no answer counts:
///
/// - **Answers.** Any HTTP response from the server, of any status, and any
///   frame or pong on one of its sockets, proves it reachable.
/// - **A request that hears nothing.** A watched request (a send, a dictation
///   clean-up) that has heard nothing from the server ``Timing/stallAfter``
///   seconds after it started gets the server probed; once something answered,
///   it is checked again after ``Timing/keepAnswering`` seconds of quiet.
/// - **The probe.** `POST /api/health` on a fresh connection. No answer within
///   ``Timing/probeTimeout`` seconds: the server is unreachable. One probe at a
///   time per server; everyone waiting shares its result.
/// - **Coming back.** While the server is unreachable and something waits for
///   it (a message to resend, a socket to reopen), it is probed again after a
///   short pause (``Timing/retryDelays``); the first answer wakes everything
///   that waits. A network change or the app coming to the front probes at
///   once.
///
/// Pure: ``ServerReachability`` feeds it clock readings and probe results.
/// Times are seconds on a monotonic clock.
struct ReachabilityRules: Sendable {
    struct Timing: Equatable, Sendable {
        /// A watched request that has heard nothing from the server this long
        /// gets the server probed.
        var stallAfter: TimeInterval
        /// After the server last answered, a watched request still running is
        /// checked again once it has been quiet this long.
        var keepAnswering: TimeInterval
        /// A probe that hears nothing this long has no answer.
        var probeTimeout: TimeInterval
        /// A probe that went unanswered this recently fails a new request at
        /// once, without another probe.
        var trustFailure: TimeInterval
        /// Pauses between probes while the server is unreachable and something
        /// waits for it, one per failed probe in a row, then the last again.
        var retryDelays: [TimeInterval]

        /// A request that hears nothing is given up 3 + 5 = 8 s after it
        /// started (5 + 5 = 10 s when the server went silent after answering
        /// it once); a server that comes back is noticed within about 10 s.
        static let standard = Timing(stallAfter: 3, keepAnswering: 5, probeTimeout: 5, trustFailure: 2,
                                     retryDelays: [1, 2, 3, 5])
    }

    enum Verdict: Equatable, Sendable {
        /// Nothing known yet: requests go out as usual.
        case unknown
        case reachable
        /// A probe got no answer, and nothing has answered since.
        case unreachable
    }

    let timing: Timing
    private(set) var verdict: Verdict = .unknown
    /// When the server last answered anything.
    private(set) var lastAnswerAt: TimeInterval?
    /// When a probe last went unanswered, while nothing has answered since.
    private(set) var lastFailureAt: TimeInterval?
    /// A probe is on its way.
    private(set) var probing = false
    /// Probes unanswered in a row.
    private(set) var failedProbes = 0

    init(timing: Timing = .standard) {
        self.timing = timing
    }

    /// The server answered something. Returns the new verdict when it changed.
    mutating func answered(now: TimeInterval) -> Verdict? {
        lastAnswerAt = max(lastAnswerAt ?? now, now)
        lastFailureAt = nil
        failedProbes = 0
        return set(.reachable)
    }

    /// When a watched request that started at `start` must have the server
    /// probed, unless something answers first.
    func probeDue(requestStartedAt start: TimeInterval) -> TimeInterval {
        if let last = lastAnswerAt, last >= start { return last + timing.keepAnswering }
        return start + timing.stallAfter
    }

    /// A request starting now fails at once: a probe just went unanswered.
    func failsAtOnce(now: TimeInterval) -> Bool {
        guard verdict == .unreachable, !probing, let failed = lastFailureAt else { return false }
        return now - failed < timing.trustFailure
    }

    /// Start a probe; false when one is already on its way.
    mutating func beginProbe() -> Bool {
        guard !probing else { return false }
        probing = true
        return true
    }

    /// The probe ended, answered or not. Returns the new verdict when it changed.
    mutating func endProbe(now: TimeInterval, answered: Bool) -> Verdict? {
        probing = false
        if answered { return self.answered(now: now) }
        failedProbes += 1
        lastFailureAt = now
        return set(.unreachable)
    }

    /// The pause before the next probe while the server is unreachable.
    var retryDelay: TimeInterval {
        guard let last = timing.retryDelays.last else { return timing.probeTimeout }
        let index = failedProbes - 1
        return index < timing.retryDelays.count ? timing.retryDelays[max(0, index)] : last
    }

    /// The phone's network changed, or the app came to the front: answers over
    /// the old path vouch for nothing now, and a failure is no reason to wait.
    /// Returns whether the server should be probed now (it isn't known to answer).
    mutating func networkChanged() -> Bool {
        lastAnswerAt = nil
        lastFailureAt = nil
        failedProbes = 0
        return verdict != .reachable
    }

    private mutating func set(_ new: Verdict) -> Verdict? {
        guard verdict != new else { return nil }
        verdict = new
        return new
    }
}

// MARK: - The watch on one server

/// The server could not be reached: a probe got no answer while a request
/// waited on it. Says which server, by the name it is saved under.
struct ServerUnreachableError: LocalizedError, Equatable, Sendable {
    let serverName: String

    var errorDescription: String? { "Can't reach \(serverName)." }
}

/// One server's reachability (see ``ReachabilityRules``), shared by every
/// request, screen and socket that talks to it: requests and sockets report
/// what answered, sends and dictation clean-up run ``guarded(_:)`` so a server
/// that doesn't answer ends them within seconds, and what waits for the server
/// to come back uses ``waitUntilReachable()``.
final class ServerReachability: @unchecked Sendable {
    typealias Timing = ReachabilityRules.Timing
    typealias Verdict = ReachabilityRules.Verdict
    /// One health request. Returns the HTTP status the server answered with,
    /// or nil when no answer came (a network error).
    typealias Probe = @Sendable () async -> Int?

    /// The name the server is saved under, for "Can't reach Box".
    let serverName: String
    let timing: Timing
    private let clock: any LivenessClock
    private let request: Probe
    private let lock = NSLock()
    private var rules: ReachabilityRules
    /// Callers waiting for the probe on its way.
    private var probeWaiters: [UUID: CheckedContinuation<Int?, Never>] = [:]
    /// Callers waiting for the server to answer again.
    private var reachableWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    private var observers: [UUID: @MainActor () -> Void] = [:]
    private var retryTimer: (any LivenessTimer)?

    init(serverName: String, timing: Timing = .standard, clock: any LivenessClock = SystemLivenessClock.shared,
         probe: @escaping Probe) {
        self.serverName = serverName
        self.timing = timing
        self.clock = clock
        self.request = probe
        self.rules = ReachabilityRules(timing: timing)
    }

    var verdict: Verdict { lock.withLock { rules.verdict } }

    private var unreachableError: ServerUnreachableError { ServerUnreachableError(serverName: serverName) }

    // MARK: Answers

    /// The server answered something: an HTTP response, a socket frame or pong.
    func noteAnswer() {
        let change = lock.withLock { rules.answered(now: clock.now) }
        if let change { verdictChanged(to: change) }
    }

    /// The network changed or came back, or the app came to the front: a
    /// server not known to answer is probed now when something waits for it,
    /// and the next request probes it rather than failing at once.
    func networkChanged() {
        let probeNow = lock.withLock { () -> Bool in
            retryTimer?.cancel()
            retryTimer = nil
            guard rules.networkChanged(), !reachableWaiters.isEmpty else { return false }
            return rules.beginProbe()
        }
        if probeNow { launchProbe() }
    }

    // MARK: Probing

    /// Ask the server whether it is there. One probe at a time: a caller while
    /// one is on its way gets its result. Returns the status it answered with,
    /// or nil when no answer came within ``Timing/probeTimeout`` (or the
    /// calling task was cancelled).
    @discardableResult
    func probe() async -> Int? {
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Int?, Never>) in
                let start = lock.withLock { () -> Bool? in
                    if Task.isCancelled { return nil }
                    probeWaiters[id] = continuation
                    return rules.beginProbe()
                }
                switch start {
                case nil: continuation.resume(returning: nil)
                case true?: launchProbe()
                case false?: break
                }
            }
        } onCancel: {
            lock.withLock { probeWaiters.removeValue(forKey: id) }?.resume(returning: nil)
        }
    }

    /// Run one probe (``ReachabilityRules/beginProbe()`` already said yes).
    private func launchProbe() {
        let request = self.request
        let clock = self.clock
        let timeout = timing.probeTimeout
        Task.detached { [weak self] in
            let gate = FirstAnswer<Int?>()
            let timer = clock.schedule(after: timeout) { gate.offer(nil) }
            let work = Task { gate.offer(await request()) }
            let status = await gate.value()
            work.cancel()
            timer.cancel()
            self?.probeEnded(status)
        }
    }

    private func probeEnded(_ status: Int?) {
        let (change, waiters) = lock.withLock { () -> (Verdict?, [CheckedContinuation<Int?, Never>]) in
            let change = rules.endProbe(now: clock.now, answered: status != nil)
            let waiters = Array(probeWaiters.values)
            probeWaiters.removeAll()
            return (change, waiters)
        }
        for waiter in waiters { waiter.resume(returning: status) }
        if let change { verdictChanged(to: change) }
        armRetry()
    }

    /// While the server is unreachable and something waits for it, probe it
    /// again after the current pause (at once after a network change).
    private func armRetry() {
        lock.withLock {
            guard !reachableWaiters.isEmpty, rules.verdict == .unreachable, !rules.probing, retryTimer == nil
            else { return }
            let now = clock.now
            let due = rules.lastFailureAt.map { $0 + rules.retryDelay } ?? now
            retryTimer = clock.schedule(after: max(0, due - now)) { [weak self] in self?.retryFired() }
        }
    }

    private func retryFired() {
        let start = lock.withLock { () -> Bool in
            retryTimer = nil
            guard !reachableWaiters.isEmpty, rules.verdict == .unreachable else { return false }
            return rules.beginProbe()
        }
        if start { launchProbe() }
    }

    private func verdictChanged(to verdict: Verdict) {
        var resumed: [CheckedContinuation<Void, Never>] = []
        let notify = lock.withLock { () -> [@MainActor () -> Void] in
            if verdict == .reachable {
                resumed = Array(reachableWaiters.values)
                reachableWaiters.removeAll()
                retryTimer?.cancel()
                retryTimer = nil
            }
            return Array(observers.values)
        }
        for waiter in resumed { waiter.resume() }
        guard !notify.isEmpty else { return }
        // In order, on the main queue; observers read the verdict as it is then.
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                for handler in notify { handler() }
            }
        }
    }

    // MARK: Waiting

    /// Returns once the server answers again: at once unless it is known not
    /// to; otherwise when a probe (one every few seconds while this waits)
    /// gets an answer, or when the calling task is cancelled.
    func waitUntilReachable() async {
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let waiting = lock.withLock { () -> Bool in
                    guard rules.verdict == .unreachable, !Task.isCancelled else { return false }
                    reachableWaiters[id] = continuation
                    return true
                }
                if waiting { armRetry() } else { continuation.resume() }
            }
        } onCancel: {
            lock.withLock { reachableWaiters.removeValue(forKey: id) }?.resume()
        }
    }

    /// Calls `handler` on the main actor after every change of the verdict,
    /// until the returned token is released.
    func observe(_ handler: @escaping @MainActor () -> Void) -> ReachabilityObservation {
        let id = UUID()
        lock.withLock { observers[id] = handler }
        return ReachabilityObservation { [weak self] in
            guard let self else { return }
            self.lock.withLock { _ = self.observers.removeValue(forKey: id) }
        }
    }

    // MARK: Watched requests

    private enum Watched<T: Sendable>: Sendable {
        case value(T)
        case unreachable
        case idle
    }

    /// Run `operation`, ending it with ``ServerUnreachableError`` once the
    /// server is found not to answer (see ``ReachabilityRules``) instead of
    /// when its requests time out: about 8 s after it started when nothing
    /// answers at all. A server that is slow but answers its probe lets it run
    /// as long as it takes. When a probe went unanswered a moment ago, it
    /// fails at once; when the server was unreachable a while ago, it is
    /// probed first. The operation is cancelled when it is given up.
    func guarded<T: Sendable>(_ operation: @escaping @Sendable () async throws -> T) async throws -> T {
        let startedAt = clock.now
        let knownDown = lock.withLock { () -> Bool? in
            guard rules.verdict == .unreachable else { return nil }
            return rules.failsAtOnce(now: clock.now)
        }
        if knownDown == true { throw unreachableError }
        if knownDown == false, await probe() == nil {
            try Task.checkCancellation()
            throw unreachableError
        }
        return try await withThrowingTaskGroup(of: Watched<T>.self) { group in
            group.addTask { Watched<T>.value(try await operation()) }
            group.addTask { await self.watch(startedAt: startedAt) ? Watched<T>.unreachable : Watched<T>.idle }
            while let next = try await group.next() {
                switch next {
                case .value(let value):
                    group.cancelAll()
                    return value
                case .unreachable:
                    group.cancelAll()
                    throw unreachableError
                case .idle:
                    continue
                }
            }
            throw CancellationError()
        }
    }

    /// Watch a request that started at `startedAt` until it is cancelled
    /// (false), or until a probe gets no answer (true).
    private func watch(startedAt: TimeInterval) async -> Bool {
        while !Task.isCancelled {
            let wait = lock.withLock { rules.probeDue(requestStartedAt: startedAt) } - clock.now
            if wait > 0 {
                guard await clock.sleep(seconds: wait) else { return false }
                // Something may have answered meanwhile: look again.
                continue
            }
            let status = await probe()
            if Task.isCancelled { return false }
            if status == nil { return true }
        }
        return false
    }
}

extension CodegClient {
    /// Run `operation` under the watch of this client's server
    /// (``ServerReachability/guarded(_:)``): a server that doesn't answer ends
    /// it with ``ServerUnreachableError`` within seconds. Unwatched for a
    /// client made with its own session (the unit tests' mock server).
    func whileServerAnswers<T: Sendable>(_ operation: @escaping @Sendable () async throws -> T) async throws -> T {
        guard let reachability = ServerReachability.shared(for: self) else { return try await operation() }
        return try await reachability.guarded(operation)
    }
}

/// Keeps a ``ServerReachability`` observer registered while it lives.
final class ReachabilityObservation {
    private let cancel: () -> Void

    init(cancel: @escaping () -> Void) {
        self.cancel = cancel
    }

    deinit { cancel() }
}

// MARK: - One per server

extension ServerReachability {
    private static let registryLock = NSLock()
    nonisolated(unsafe) private static var registry: [String: ServerReachability] = [:]

    /// The app's watch on the server `client` talks to, shared by every screen
    /// and socket. Nil for a client made with its own session (the unit tests'
    /// mock server): tests bring their own.
    static func shared(for client: CodegClient) -> ServerReachability? {
        guard client.session === CodegClient.defaultSession else { return nil }
        return shared(baseURL: client.baseURL, token: client.token)
    }

    /// One per server address and token: its probe sends the token, and a
    /// socket reads a probe's 401 as a token that no longer works.
    static func shared(baseURL: URL, token: String) -> ServerReachability {
        let key = registryKey(baseURL, token)
        return registryLock.withLock {
            if let existing = registry[key] { return existing }
            let made = ServerReachability(serverName: ServerStore.savedName(for: baseURL),
                                          probe: healthRequest(baseURL: baseURL, token: token))
            registry[key] = made
            return made
        }
    }

    /// The server at `baseURL` answered a request made with `token`: tells
    /// its watch, when the app keeps one.
    static func noteAnswer(from baseURL: URL, token: String) {
        registryLock.withLock { registry[registryKey(baseURL, token)] }?.noteAnswer()
    }

    private static func registryKey(_ baseURL: URL, _ token: String) -> String {
        baseURL.absoluteString + "\n" + token
    }

    /// The app came to the front: see ``networkChanged()``.
    static func appBecameActive() {
        let all = registryLock.withLock { Array(registry.values) }
        for reachability in all { reachability.networkChanged() }
    }

    /// `POST /api/health` on a connection of its own: a pooled one may be the
    /// dead one, and a probe must say whether the server can be reached now.
    /// Fails at once without a network rather than waiting for one.
    static func healthRequest(baseURL: URL, token: String) -> Probe {
        {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.timeoutIntervalForRequest = Timing.standard.probeTimeout + 1
            cfg.timeoutIntervalForResource = Timing.standard.probeTimeout + 1
            cfg.waitsForConnectivity = false
            cfg.urlCache = nil
            let session = URLSession(configuration: cfg)
            defer { session.invalidateAndCancel() }
            var request = URLRequest(url: baseURL.appendingPathComponent("api").appendingPathComponent("health"))
            request.httpMethod = "POST"
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("close", forHTTPHeaderField: "Connection")
            request.httpBody = Data("{}".utf8)
            guard let (_, response) = try? await session.data(for: request),
                  let http = response as? HTTPURLResponse else { return nil }
            return http.statusCode
        }
    }
}

// MARK: - Shared tasks

extension Task where Failure == Error {
    /// This task's value, for one of several callers that share the task:
    /// given up with `CancellationError` as soon as the calling task is
    /// cancelled (awaiting `value` would wait for the task to end), while the
    /// task runs on for the others. A watched send that is given up must not
    /// wait for a read it shares to time out.
    func valueUnlessCancelled() async throws -> Success {
        let gate = FirstAnswer<Result<Success, Error>>()
        let shared = self
        Task<Void, Never> {
            do { gate.offer(.success(try await shared.value)) } catch { gate.offer(.failure(error)) }
        }
        let result = await withTaskCancellationHandler {
            await gate.value()
        } onCancel: {
            gate.offer(.failure(cancelled()))
        }
        return try result.get()
    }
}

/// `CancellationError()`, which `Task`'s own deprecated static of that name
/// hides inside an extension of `Task`.
private func cancelled() -> Error { CancellationError() }

// MARK: - Time

extension LivenessClock {
    /// Sleep `seconds` on this clock. Returns false when the calling task was
    /// cancelled first.
    func sleep(seconds: TimeInterval) async -> Bool {
        let box = SleepBox()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                guard box.install(continuation) else { return }
                box.install(timer: schedule(after: seconds) { box.finish(true) })
            }
        } onCancel: {
            box.finish(false)
        }
    }
}

/// One sleep on a ``LivenessClock``: resumed once, by its timer or by
/// cancellation, whichever comes first.
private final class SleepBox: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Bool, Never>?
    private var timer: (any LivenessTimer)?
    private var result: Bool?

    /// False when it already ended (cancelled before it began): resumed here.
    func install(_ continuation: CheckedContinuation<Bool, Never>) -> Bool {
        let ended = lock.withLock { () -> Bool? in
            if let result { return result }
            self.continuation = continuation
            return nil
        }
        if let ended { continuation.resume(returning: ended) }
        return ended == nil
    }

    func install(timer: any LivenessTimer) {
        let ended = lock.withLock { () -> Bool in
            if result != nil { return true }
            self.timer = timer
            return false
        }
        if ended { timer.cancel() }
    }

    func finish(_ value: Bool) {
        let (continuation, timer) = lock.withLock { () -> (CheckedContinuation<Bool, Never>?, (any LivenessTimer)?) in
            guard result == nil else { return (nil, nil) }
            result = value
            defer {
                self.continuation = nil
                self.timer = nil
            }
            return (self.continuation, self.timer)
        }
        timer?.cancel()
        continuation?.resume(returning: value)
    }
}

/// Hands the first offered value to the one waiter; later offers are dropped.
private final class FirstAnswer<T: Sendable>: @unchecked Sendable {
    private enum State {
        case empty
        case waiting(CheckedContinuation<T, Never>)
        case done(T)
    }

    private let lock = NSLock()
    private var state = State.empty

    func offer(_ offered: T) {
        let waiting = lock.withLock { () -> CheckedContinuation<T, Never>? in
            switch state {
            case .done:
                return nil
            case .empty:
                state = .done(offered)
                return nil
            case .waiting(let continuation):
                state = .done(offered)
                return continuation
            }
        }
        waiting?.resume(returning: offered)
    }

    func value() async -> T {
        await withCheckedContinuation { (continuation: CheckedContinuation<T, Never>) in
            let ready = lock.withLock { () -> T? in
                if case .done(let value) = state { return value }
                state = .waiting(continuation)
                return nil
            }
            // `T?` here is "a value or not yet", even when `T` is optional.
            if let ready { continuation.resume(returning: ready) }
        }
    }
}
