import Foundation

// MARK: - The pace of attempts without a socket

/// When a session without a socket tries again, over a whole outage: about
/// every 1.5 s in its first minute, every 5 s until its fifth, then every
/// 15 s for as long as the screen is open. A change of network, the app coming
/// to the front and a server that answers a probe begin the first minute
/// again, with an attempt at once.
///
/// Pure; times are seconds on a monotonic clock.
struct StreamRetryPace: Equatable, Sendable {
    struct Timing: Equatable, Sendable {
        var fast: TimeInterval
        var fastFor: TimeInterval
        var medium: TimeInterval
        var mediumUntil: TimeInterval
        var slow: TimeInterval

        static let standard = Timing(fast: 1.5, fastFor: 60, medium: 5, mediumUntil: 300, slow: 15)
    }

    var timing = Timing.standard
    /// When the outage began, or was last given a fresh start. Nil while a
    /// socket works.
    private(set) var beganAt: TimeInterval?
    /// When the last attempt started. Outlives the outage, so a socket that
    /// opens and drops again and again is not reopened without a pause.
    private(set) var lastAttemptAt: TimeInterval?

    /// The pause between attempts at `now`.
    func interval(at now: TimeInterval) -> TimeInterval {
        let elapsed = beganAt.map { now - $0 } ?? 0
        if elapsed < timing.fastFor { return timing.fast }
        return elapsed < timing.mediumUntil ? timing.medium : timing.slow
    }

    /// When the next attempt is due, `now` at the earliest.
    func nextAttempt(now: TimeInterval) -> TimeInterval {
        guard let last = lastAttemptAt else { return now }
        return max(now, last + interval(at: last))
    }

    /// An attempt starts. The first of an outage begins it.
    mutating func attempted(at now: TimeInterval) {
        if beganAt == nil { beganAt = now }
        lastAttemptAt = now
    }

    /// Begin the fast phase again, with an attempt at once.
    mutating func restart(at now: TimeInterval) {
        beganAt = now
        lastAttemptAt = nil
    }

    /// A socket works again: the next outage starts from the beginning.
    mutating func recovered() {
        beganAt = nil
    }
}

// MARK: - Several sockets, the first to answer wins

/// Sockets opened next to each other, of which the first to answer stays.
/// One attempt can hang for as long as its packets are lost, while another
/// started a moment later gets through at once, so attempts overlap instead of
/// waiting for each other.
///
/// Two occasions:
///
/// - **Opening** (``Occasion/opening``): there is no socket. An attempt about
///   every 1.5 s, three at most; when a fourth is due the second oldest gives
///   way, so there is always a fresh one, and the oldest keeps its 10 s for a
///   line whose round trips take seconds. The first to be ready wins. Without
///   ``StreamRetryPace`` it ends after 10 s, or once every attempt failed;
///   with one it goes on until something answers.
/// - **Beside a late socket** (``Occasion/beside``): the open socket owes an
///   answer (``StreamLiveness``). Up to two more, 1.5 s apart. The first of
///   all three to *deliver* wins, not the first to open: `URLSession` doesn't
///   tell how much of a frame has arrived, so a pong that is late behind a
///   large frame looks exactly like a dead line. Were the new socket to win by
///   opening, a snapshot that takes ten seconds would be thrown away half
///   done and begun again, for ever. This way the old socket keeps receiving,
///   and stays if its frame lands first; the price of a wrong guess is that
///   the two share the line for that long. When none of the new ones opens
///   within 6 s the server can't be reached, and the stream ends.
///
/// Pure: ``EventStream`` opens and closes the sockets it says.
struct SocketRace {
    static let pace: TimeInterval = 1.5
    static let maxOpening = 3
    static let maxBeside = 2
    /// How long one attempt may take to open.
    static let openTimeout: TimeInterval = 10
    /// How long a race next to a late socket waits for a new one to open.
    static let besideTimeout: TimeInterval = 6
    /// How long the race goes on after a new socket last said anything.
    static let answerTimeout: TimeInterval = 30
    /// When the server is asked over HTTP whether it is there at all, so the
    /// rest of the app knows too (``ServerReachability``).
    static let probeWhenOpening: TimeInterval = 3
    static let probeWhenBeside: TimeInterval = 1.5

    enum Occasion: Equatable, Sendable {
        case opening
        case beside
    }

    struct Attempt: Equatable, Sendable {
        let id: Int
        let startedAt: TimeInterval
        /// When it last said anything, its ready frame first.
        var heardAt: TimeInterval?
        /// Until when what it owes next holds another attempt back.
        var patientUntil: TimeInterval = 0
    }

    enum Action: Equatable {
        /// Open socket `id`, after closing those in `dropping`.
        case open(id: Int, dropping: [Int])
        /// Close these: they had their time.
        case drop([Int])
        /// Ask the server over HTTP.
        case probe
        /// Nothing answered.
        case giveUp
        case wait
    }

    let occasion: Occasion
    private(set) var attempts: [Attempt] = []
    /// Set when the race goes on until something answers.
    private(set) var retry: StreamRetryPace?
    private var startedAt: TimeInterval
    private var nextStartAt: TimeInterval
    private var nextID: Int
    private var probed = false
    private var anyFailed = false
    /// An attempt goes at once, whatever is under way.
    private var isForced = false

    /// `firstID`: past the id of the socket the race is next to.
    init(_ occasion: Occasion, now: TimeInterval, firstID: Int, retry: StreamRetryPace? = nil) {
        self.occasion = occasion
        self.startedAt = now
        self.nextID = firstID
        self.retry = occasion == .opening ? retry : nil
        self.nextStartAt = self.retry?.nextAttempt(now: now) ?? now
    }

    /// One of the attempts has said something.
    var hasAnswered: Bool { attempts.contains { $0.heardAt != nil } }

    /// What the race itself is given, nil for one without an end.
    private var endsAt: TimeInterval? {
        switch occasion {
        case .opening:
            return retry == nil ? startedAt + Self.openTimeout : nil
        case .beside:
            let heard = attempts.compactMap(\.heardAt).max()
            return heard.map { $0 + Self.answerTimeout } ?? startedAt + Self.besideTimeout
        }
    }

    private var probeAt: TimeInterval? {
        guard !probed, !hasAnswered else { return nil }
        return startedAt + (occasion == .opening ? Self.probeWhenOpening : Self.probeWhenBeside)
    }

    /// When the next attempt goes; nil while none may.
    private func startAt() -> TimeInterval? {
        if occasion == .beside {
            guard attempts.count < Self.maxBeside || isForced else { return nil }
            if isForced { return nextStartAt }
            // One that opened and owes its answer: give it time first.
            return max(nextStartAt, attempts.map(\.patientUntil).max() ?? 0)
        }
        return nextStartAt
    }

    // MARK: Events

    /// What to do now. Call again until it says ``Action/wait``.
    mutating func next(now: TimeInterval) -> Action {
        func isDue(_ time: TimeInterval) -> Bool { now >= time - StreamLiveness.slack }
        if let endsAt, isDue(endsAt) { return .giveUp }
        // Every attempt failed outright (refused, no route): no point waiting.
        if occasion == .opening, retry == nil, anyFailed, attempts.isEmpty { return .giveUp }
        let expired = attempts.filter { $0.heardAt == nil && isDue($0.startedAt + Self.openTimeout) }.map(\.id)
        if !expired.isEmpty {
            attempts.removeAll { expired.contains($0.id) }
            return .drop(expired)
        }
        if let probeAt, isDue(probeAt) {
            probed = true
            return .probe
        }
        if let startAt = startAt(), isDue(startAt) {
            var dropped: [Int] = []
            if attempts.count >= (occasion == .opening ? Self.maxOpening : Self.maxBeside) {
                // The second oldest of those that have said nothing.
                let silent = attempts.filter { $0.heardAt == nil }.map(\.id)
                dropped = Array(silent.dropFirst(silent.count > 1 ? 1 : 0).prefix(1))
                attempts.removeAll { dropped.contains($0.id) }
            }
            isForced = false
            let id = nextID
            nextID += 1
            attempts.append(Attempt(id: id, startedAt: now))
            if retry != nil {
                retry?.attempted(at: now)
                nextStartAt = retry?.nextAttempt(now: now) ?? now + Self.pace
            } else {
                nextStartAt = now + Self.pace
            }
            return .open(id: id, dropping: dropped)
        }
        return .wait
    }

    /// When ``next(now:)`` has something to say again.
    func nextCheckAt() -> TimeInterval {
        var times = [endsAt, probeAt, startAt()].compactMap { $0 }
        times += attempts.filter { $0.heardAt == nil }.map { $0.startedAt + Self.openTimeout }
        return times.min() ?? .infinity
    }

    /// Attempt `id` said something (its ready frame, the head of a snapshot),
    /// and what comes next may take `patience` seconds.
    mutating func heard(_ id: Int, now: TimeInterval, patience: TimeInterval) {
        guard let index = attempts.firstIndex(where: { $0.id == id }) else { return }
        attempts[index].heardAt = now
        attempts[index].patientUntil = now + patience
    }

    /// Attempt `id` failed.
    mutating func failed(_ id: Int) {
        guard attempts.contains(where: { $0.id == id }) else { return }
        attempts.removeAll { $0.id == id }
        anyFailed = true
    }

    /// Something changed for the better (a new network, the app in front, the
    /// server answered): an attempt goes at once, and the fast phase begins
    /// again. The race has its whole time again too.
    mutating func retryNow(now: TimeInterval) {
        retry?.restart(at: now)
        startedAt = now
        nextStartAt = now
        isForced = true
    }

    /// The health request found no server. Whether the race is over then: not
    /// while a new socket has already opened, nor for one without an end.
    var endsWhenUnreachable: Bool { retry == nil && !hasAnswered }
}
