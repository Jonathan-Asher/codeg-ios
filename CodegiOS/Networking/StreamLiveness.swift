import Foundation

/// When an open event socket is asked whether it still works, and when it has
/// taken too long to say so.
///
/// A socket iOS still holds open can be dead: the phone left the network, the
/// tunnel dropped, the box went to sleep. Or it is stuck: a TCP connection
/// that lost packets waits longer and longer before it sends again, while a
/// new connection to the same server works at once. Only a ping tells. But a
/// pong can also be late because the server is busy, or because it queues
/// behind a large frame on a slow line. So a late pong closes nothing: it
/// only has a second socket opened next to the first (``SocketRace``), and
/// whichever answers first stays. That is what makes a short deadline safe.
///
/// - **Quiet.** While a turn streams on screen, a ping goes after 3 s without
///   a frame; on screen between turns after 8 s; in the background never (the
///   server pings every 30 s itself, and iOS answers those). The server
///   closes a socket after 60 s of silence, so these pings keep it well
///   inside that.
/// - **Late.** A pong is due within `clamp(2 × p95, 1.5 s, 4 s)` of its ping,
///   the p95 taken over recent pong delays. Any frame settles it.
/// - **An attach is a question too.** A catch-up is due like a pong. A whole
///   snapshot can be large, and asking for it twice only makes it slower, so
///   while one is on its way nothing else counts as late: the server's first
///   word on it, its head, is due within 4 s, and the rest within 10 s of
///   that. An older server sends no head and doesn't compress: its answer has
///   15 s.
/// - **Network change.** Wi-Fi to LTE, the network back, or the app back in
///   front: a ping goes at once. A tunnelled connection often survives the
///   switch, so it is checked rather than dropped.
///
/// Pure: ``EventStream`` feeds it clock readings and frames, and acts on what
/// it returns. Times are seconds on a monotonic clock.
struct StreamLiveness {
    /// Quiet before a ping: a turn streams on screen, or not.
    static let streamQuiet: TimeInterval = 3
    static let idleQuiet: TimeInterval = 8
    /// The bounds of the pong deadline.
    static let lateFloor: TimeInterval = 1.5
    static let lateCeiling: TimeInterval = 4
    /// What an attach may take before its socket counts as late: until the
    /// head of a snapshot, from there until the rest of it, and until the
    /// whole answer of a server that sends no heads.
    static let headPatience: TimeInterval = 4
    static let snapshotPatience: TimeInterval = 10
    static let olderServerPatience: TimeInterval = 15
    /// Round-trip samples kept.
    static let sampleCount = 16
    /// A timer that fires this much early is on time: sums of seconds don't
    /// always come out even, and it would be set again for no time at all.
    static let slack: TimeInterval = 0.001

    /// Who is watching what this socket brings.
    enum Attention: Equatable, Sendable {
        /// A turn streams on screen (or is heard in Talk).
        case streaming
        /// On screen, with no turn running.
        case onScreen
        /// Nobody: the app is in the background.
        case background
    }

    enum Action: Equatable {
        /// Send a ping now.
        case ping
        /// The answer is overdue: open a second socket next to this one. Said
        /// once; from then on only a frame or a pong changes anything.
        case late
        case wait
    }

    /// Something the server owes an answer to: a ping, or an attach.
    private struct Awaited {
        var sentAt: TimeInterval
        var dueAt: TimeInterval
        var isPing: Bool
        /// ``Action/late`` was said.
        var isLate = false
    }

    /// Recent round trips, newest last. Handed from socket to socket.
    private(set) var samples: [TimeInterval]
    private var lastInboundAt: TimeInterval
    private var awaited: Awaited?
    /// A whole snapshot is on its way: pongs may queue behind it until then.
    private var snapshotUntil: TimeInterval?
    var attention: Attention

    /// A socket that just said its first word (the ready frame).
    init(now: TimeInterval, samples: [TimeInterval] = [], attention: Attention = .onScreen) {
        self.lastInboundAt = now
        self.samples = samples
        self.attention = attention
    }

    // MARK: Deadlines

    /// 95th percentile by nearest rank, or nil with no samples.
    static func p95(_ samples: [TimeInterval]) -> TimeInterval? {
        guard !samples.isEmpty else { return nil }
        let sorted = samples.sorted()
        let rank = Int((0.95 * Double(sorted.count)).rounded(.up)) - 1
        return sorted[max(0, rank)]
    }

    /// `clamp(2 × p95, 1.5 s, 4 s)`; the floor with no samples.
    static func deadline(p95: TimeInterval?) -> TimeInterval {
        guard let p95 else { return lateFloor }
        return min(max(2 * p95, lateFloor), lateCeiling)
    }

    /// The pong deadline for a ping sent now.
    var deadline: TimeInterval { Self.deadline(p95: Self.p95(samples)) }

    var isAwaiting: Bool { awaited != nil }
    var isLate: Bool { awaited?.isLate == true }

    private var quiet: TimeInterval {
        switch attention {
        case .streaming: return Self.streamQuiet
        case .onScreen: return Self.idleQuiet
        case .background: return .infinity
        }
    }

    // MARK: Events

    /// Any frame from the server proves the socket alive and settles what was
    /// awaited. `isPong`: it answers our ping, so its delay is a sample.
    mutating func onInbound(now: TimeInterval, isPong: Bool) {
        if isPong {
            if let awaited, awaited.isPing { addSample(now - awaited.sentAt) }
        } else {
            snapshotUntil = nil
        }
        lastInboundAt = now
        awaited = nil
    }

    /// An attach went out. `wholeSnapshot`: it asks for everything, rather
    /// than for what came since the last event taken in. `sendsHeads`: the
    /// server sends a large snapshot's head first.
    mutating func onAttach(now: TimeInterval, wholeSnapshot: Bool, sendsHeads: Bool) {
        if sendsHeads {
            snapshotUntil = wholeSnapshot ? now + Self.headPatience : nil
        } else {
            // Asked for little, it may still have to send everything.
            snapshotUntil = now + Self.olderServerPatience
        }
        awaited = Awaited(sentAt: now, dueAt: due(from: now), isPing: false)
    }

    /// The head of a snapshot came: the rest of it follows on this socket.
    mutating func onSnapshotHead(now: TimeInterval) {
        snapshotUntil = now + Self.snapshotPatience
    }

    private func due(from now: TimeInterval) -> TimeInterval {
        max(now + deadline, snapshotUntil ?? 0)
    }

    /// The network changed or came back, or the app came to the front.
    /// Returns whether a ping must go out now: one just sent stands.
    mutating func onWake(now: TimeInterval) -> Bool {
        if let awaited {
            // The second socket is already deciding.
            if awaited.isLate { return false }
            if awaited.isPing, now - awaited.sentAt < deadline { return false }
        }
        snapshotUntil = nil
        awaited = Awaited(sentAt: now, dueAt: now + deadline, isPing: true)
        return true
    }

    /// When ``onCheck(now:)`` should next be consulted (never: infinity).
    func nextCheckAt() -> TimeInterval {
        guard let awaited else { return lastInboundAt + quiet }
        return awaited.isLate ? .infinity : awaited.dueAt
    }

    mutating func onCheck(now: TimeInterval) -> Action {
        if var pending = awaited {
            guard !pending.isLate, now >= pending.dueAt - Self.slack else { return .wait }
            pending.isLate = true
            awaited = pending
            return .late
        }
        guard now - lastInboundAt >= quiet - Self.slack else { return .wait }
        awaited = Awaited(sentAt: now, dueAt: due(from: now), isPing: true)
        return .ping
    }

    private mutating func addSample(_ seconds: TimeInterval) {
        guard seconds.isFinite, seconds >= 0 else { return }
        samples.append(seconds)
        if samples.count > Self.sampleCount { samples.removeFirst(samples.count - Self.sampleCount) }
    }
}
