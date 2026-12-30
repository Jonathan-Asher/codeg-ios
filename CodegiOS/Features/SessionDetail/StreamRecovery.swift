import Foundation

// MARK: - The session screen's event socket

/// What the session screen needs from its event socket. ``EventStream`` is the
/// real one; the unit tests use a scripted one.
protocol SessionEventStream: AnyObject, Sendable {
    var frames: AsyncStream<EventStream.Frame> { get }
    func start()
    /// Open the stream however long that takes, at `pace`.
    func start(retrying pace: StreamRetryPace)
    /// `sinceSeq`: the last event taken in, to get only what came after it.
    func attach(subscriptionId: String, connectionId: String, sinceSeq: UInt64?)
    func detach(subscriptionId: String)
    func close()
    /// A turn streams on screen: the socket is checked sooner when it goes
    /// quiet (see ``StreamLiveness``).
    func setStreaming(_ streaming: Bool)
    /// Whether anyone sees or hears what the stream brings: nobody does while
    /// the app is in the background, except in Talk.
    func setWatched(_ watched: Bool)
    /// The phone's network changed or came back: check an open socket at once
    /// rather than drop it, and make an attempt at once while there is none.
    func checkLink()
    /// The server was heard from elsewhere: make an attempt at once while there
    /// is no socket. One that works is left alone.
    func tryNow()
}

extension SessionEventStream {
    func start(retrying pace: StreamRetryPace) { start() }
    func setStreaming(_ streaming: Bool) {}
    func setWatched(_ watched: Bool) {}
    func checkLink() {}
    func tryNow() {}
}

extension EventStream: SessionEventStream {}

// MARK: - Attach handshake of a send

/// What a send does when its event socket doesn't attach. Only the prompt
/// itself can fail a send: the socket is retried a few times, and when it
/// still won't attach the prompt goes anyway and the stream is recovered once
/// the turn runs. That attach brings the whole reply streamed so far, so
/// nothing is lost by attaching late.
enum StreamHandshake {
    /// Sockets a send opens before it prompts without one.
    static let maxAttempts = 3
    /// How long the server gets to confirm an attach. A healthy server answers
    /// at once with a snapshot (or a detach).
    static let attachTimeout: Duration = .seconds(12)

    enum Failure: Error, Equatable {
        /// The socket closed, or the server detached it for a passing reason
        /// (`lagged`, `server_shutdown`), before the attach was confirmed:
        /// a frame too large for the socket, a dropped LTE connection.
        case dropped(reason: String?)
        /// No confirmation within ``attachTimeout``.
        case timedOut
    }

    enum Next: Equatable {
        /// Open a fresh socket after this pause.
        case retry(after: Duration)
        /// Send the prompt without a stream and recover the stream afterwards.
        case promptWithoutStream
    }

    /// `attempt` counts from 1. A drop is retried with a short backoff; a
    /// timeout is not (another 12 seconds would only delay the message).
    static func next(after failure: Failure, attempt: Int) -> Next {
        switch failure {
        case .timedOut:
            return .promptWithoutStream
        case .dropped:
            guard attempt < maxAttempts else { return .promptWithoutStream }
            return .retry(after: .milliseconds(500 * (1 << max(0, attempt - 1))))
        }
    }
}

// MARK: - Where a reconnect picks up

/// The last event of a connection this screen took in, so that a reconnect
/// asks only for what came after it (`since_seq`) instead of the running
/// turn's whole snapshot, up to 1 MB in a long turn.
///
/// It vouches for what is on screen: everything up to that event is in it. So
/// only a snapshot that was taken in starts it, the events after that one
/// carry it on, and anything that leaves a gap (a snapshot left unread, a turn
/// settled from the transcript) forgets it. The next attach then asks for the
/// snapshot again.
struct StreamCursor: Equatable, Sendable {
    private(set) var connectionID: String?
    private(set) var seq: UInt64?

    /// A snapshot of `connection` is on screen. An older server doesn't number
    /// it: the first event after it does.
    mutating func took(snapshotAt seq: UInt64?, of connection: String) {
        connectionID = connection
        self.seq = seq.flatMap { $0 > 0 ? $0 : nil }
    }

    /// An event of `connection` is on screen, or was found to change nothing.
    mutating func took(eventAt seq: UInt64, of connection: String) {
        guard connectionID == connection, seq > (self.seq ?? 0) else { return }
        self.seq = seq
    }

    mutating func forget() {
        connectionID = nil
        seq = nil
    }

    /// Where an attach to `connection` picks up; nil asks for everything.
    func position(in connection: String) -> UInt64? {
        connectionID == connection ? seq : nil
    }
}

// MARK: - Reconnecting the socket of a turn on screen

/// How a dropped event socket of a turn on screen comes back:
/// - never while the phone has no network, and at once when it is back;
/// - otherwise at once, with overlapping attempts at the pace of
///   ``StreamRetryPace`` (``EventStream`` makes them) for as long as the
///   screen is open, so a dead zone of any length leaves the turn running on
///   screen;
/// - after ``Timing/askServerAfter`` seconds of trying, the server is asked
///   over HTTP whether the turn ended (its reply is adopted, or a connection
///   the server let go fails the turn), and now and then after that.
enum StreamReconnect {
    struct Timing: Equatable, Sendable {
        var pace: StreamRetryPace.Timing
        /// Trying this long, with a network, before the server is asked.
        var askServerAfter: TimeInterval
        /// And again after each further stretch this long.
        var askServerEvery: TimeInterval
        /// A turn that went on after a reconnect and stays silent this long is
        /// checked with the server once: it must not be left "working" for
        /// good, whatever went wrong.
        var checkQuietTurnAfter: TimeInterval

        static let standard = Timing(pace: .standard, askServerAfter: 20, askServerEvery: 60,
                                     checkQuietTurnAfter: 20)
    }
}

// MARK: - What an attach snapshot says about the turn

extension LiveSessionSnapshot {
    /// A permission, question or plan approval waits for the user.
    var hasPendingCard: Bool {
        pendingPermission != nil || pendingQuestion != nil || pendingPlanApproval != nil
    }

    /// A turn runs on this connection right now: the agent is prompting (also
    /// while the turn is only held open for background work), or the turn
    /// waits on a card. A `live_message` alone is not a turn: when the agent
    /// keeps working after its turn ended (it woke up for a background task's
    /// notification), the server collects that out-of-turn output into
    /// `live_message` while the connection is idle. The session list, the
    /// server and the codeg web client all read such a session as idle.
    var isTurnInFlight: Bool {
        status == .prompting || hasPendingCard
    }

    enum TurnPhase: Equatable, Sendable {
        /// A turn runs (see ``LiveSessionSnapshot/isTurnInFlight``).
        case running
        /// A prompt was taken (`pending_user_message` is set) and the agent is
        /// about to start on it.
        case starting
        /// No turn runs: the last one ended.
        case ended
        /// The agent's connection is down or failed.
        case connectionDown
    }

    /// What a reconnect makes of this snapshot while the screen shows a turn.
    var turnPhase: TurnPhase {
        if isTurnInFlight { return .running }
        switch status {
        case .disconnected?, .error?:
            return .connectionDown
        default:
            return pendingUserMessageId == nil ? .ended : .starting
        }
    }
}

// MARK: - Confirming an unclear send

enum SendConfirmation {
    /// The note the server recorded for a message sent into the running turn:
    /// the newest with the same text that isn't already matched to another
    /// message on screen. `submit_session_feedback` takes no client id, so the
    /// text is what ties a note to its message.
    static func recordedNote(text: String, in notes: [FeedbackNoteSnapshot],
                             excluding claimed: Set<String>) -> FeedbackNoteSnapshot? {
        let wanted = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wanted.isEmpty else { return nil }
        return notes.last {
            !claimed.contains($0.id) && $0.text.trimmingCharacters(in: .whitespacesAndNewlines) == wanted
        }
    }

    /// The prompt with this client message id is the turn the server runs (or
    /// is about to run). The server echoes the id as the turn's
    /// `pending_user_message` until the turn ends.
    static func promptIsRunning(clientMessageID: String, in snapshot: LiveSessionSnapshot?) -> Bool {
        guard let id = snapshot?.pendingUserMessageId, !id.isEmpty else { return false }
        return id == clientMessageID
    }
}
