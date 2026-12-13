import Foundation

// Speech mode's pure logic: what of the session on screen is read, when a
// turn is read from its start, what the person sending does, when the audio
// is held, and which sessions have it on. Foundation and Talk/Core only, so
// the Talk harness can run its tests on macOS.

/// What speech mode reads of the session on screen: the live turn's
/// main-thread text as it streams, and the turns background work adds, each
/// past its own cursor so nothing is said twice. Talk's ``TalkFeed`` without
/// its cues, read with ``SpeechText/MarkdownOptions/speechMode``.
///
/// - Sentences are read as soon as they are complete
///   (``IncrementalSpeechText``): code blocks, lists of files and Markdown
///   symbols are left out, and a reply that goes on after a tool call goes on
///   in the same queue. Sub-agents' text and tool cards never reach it (the
///   session passes the main thread only).
/// - A turn not seen before is read from its start when it began while the
///   person watched (`fromStart`). Otherwise it was running before (a session
///   opened mid-reply): what is there is taken as heard, and reading starts
///   with its next sentence.
/// - A new turn stops what was being read of the one before.
/// - A cancelled turn stops at once; any other end says its last sentence, as
///   does the turn being held only for background work.
/// - ``muteLive()``: the rest of the live turn isn't read (the person queued
///   a message, or stopped the reply on the Lock Screen). ``skipLive()``:
///   what is there is taken as heard and reading goes on with what comes
///   next (a message went into the turn).
/// - After a reconnect the text may be rebuilt: reading resumes at the longer
///   of the common prefix and the cursor.
struct SpeechModeFeed: Sendable {
    struct Output: Equatable, Sendable {
        var units: [SpeechUnit] = []
        /// Stop what is being read now.
        var stopsSpeech = false
        /// The live turn is one this feed hadn't seen before.
        var newTurn = false
    }

    let options: SpeechText.MarkdownOptions

    private var live: Cursor?
    private var background: [String: Cursor] = [:]

    init(options: SpeechText.MarkdownOptions = .speechMode) {
        self.options = options
    }

    /// The live turn being followed.
    var liveTurnID: String? { live?.reply }

    /// The rest of the live turn is left unread.
    var liveIsMuted: Bool { live?.muted ?? false }

    /// The live turn's text so far (its main-thread runs joined, "\n\n"
    /// where a tool ran). `fromStart` decides how a turn not seen before is
    /// read: from its start, or from its next sentence.
    mutating func liveText(turnID: String, text: String, isStreaming: Bool, fromStart: Bool) -> Output {
        var output = Output()
        if live?.reply != turnID {
            output.newTurn = true
            output.stopsSpeech = live != nil
            var cursor = Cursor(reply: turnID, options: options)
            if !fromStart { cursor.takeAsHeard(text) }
            live = cursor
        }
        guard var cursor = live else { return output }
        output.units = cursor.update(text)
        if !isStreaming { output.units += cursor.finish() }
        live = cursor
        return output
    }

    /// The live turn ended. A cancelled one stops what is being read; any
    /// other says its last sentence.
    mutating func turnEnded(turnID: String, stopReason: String?) -> Output {
        guard var cursor = live, cursor.reply == turnID else { return Output() }
        var output = Output()
        if stopReason == "cancelled" {
            output.stopsSpeech = true
            cursor.drop()
        } else {
            output.units = cursor.finish()
        }
        live = cursor
        return output
    }

    /// The turn is held only for background work: the agent answered, so its
    /// last sentence is said. Text that comes when it picks up again goes on
    /// from there.
    mutating func awaitingBackground(_ awaiting: Bool) -> [SpeechUnit] {
        guard awaiting, var cursor = live else { return [] }
        let units = cursor.finish()
        live = cursor
        return units
    }

    /// The rest of the live turn isn't read: text that comes is followed
    /// (so ``skipLive()`` can go on after it) but not said.
    mutating func muteLive() {
        live?.muted = true
    }

    /// What the live turn holds now is taken as heard, the sentence in
    /// progress too, and reading goes on with what comes next (unmuted).
    mutating func skipLive() {
        guard var cursor = live else { return }
        cursor.muted = false
        cursor.skipSentenceInProgress()
        live = cursor
    }

    /// Turns the agent wrote outside a turn, upserted by id (a growing one
    /// comes again, whole). One first seen that was written before `cutoff`
    /// is taken as heard; the rest are read as they grow.
    mutating func backgroundTurns(_ turns: [MessageTurn], heardBefore cutoff: Date) -> [SpeechUnit] {
        var units: [SpeechUnit] = []
        for turn in turns where turn.role == .assistant {
            let text = TalkFeed.spokenText(of: turn)
            if var cursor = background[turn.id] {
                units += cursor.update(text)
                background[turn.id] = cursor
            } else {
                var cursor = Cursor(reply: turn.id, options: options)
                if turn.timestamp < cutoff {
                    cursor.takeAsHeard(text)
                } else {
                    units += cursor.update(text)
                }
                background[turn.id] = cursor
            }
        }
        return units
    }

    /// One reply read past a cursor (as ``TalkFeed`` reads one).
    private struct Cursor: Sendable {
        let reply: String
        var reader: IncrementalSpeechText
        /// The text last seen, as scalars (a combining mark never merges
        /// across a cut).
        var seen: [Unicode.Scalar] = []
        /// How much of it was read.
        var cursor = 0
        var finished = false
        /// Followed, not said: the reader still reads what comes (so it
        /// knows whether a code block is open), its sentences are dropped.
        var muted = false

        init(reply: String, options: SpeechText.MarkdownOptions) {
            self.reply = reply
            self.reader = IncrementalSpeechText(reply: reply, options: options)
        }

        mutating func update(_ text: String) -> [SpeechUnit] {
            let scalars = Array(text.unicodeScalars)
            var common = 0
            let limit = min(seen.count, scalars.count)
            while common < limit, seen[common] == scalars[common] { common += 1 }
            let from = max(common, cursor)
            seen = scalars
            guard from < scalars.count else { return [] }
            cursor = scalars.count
            finished = false
            var piece = String.UnicodeScalarView()
            piece.append(contentsOf: scalars[from...])
            let units = reader.append(String(piece))
            return muted ? [] : units
        }

        /// What is there is taken as already heard, with the sentence in
        /// progress.
        mutating func takeAsHeard(_ text: String) {
            seen = Array(text.unicodeScalars)
            cursor = seen.count
            _ = reader.append(text)
            reader.skipCurrentSentence()
        }

        /// The sentence in progress (begun before) is dropped.
        mutating func skipSentenceInProgress() {
            reader.skipCurrentSentence()
        }

        mutating func finish() -> [SpeechUnit] {
            guard !finished else { return [] }
            finished = true
            let units = reader.finish()
            return muted ? [] : units
        }

        /// End without saying the sentence in progress.
        mutating func drop() {
            guard !finished else { return }
            finished = true
            reader.skipCurrentSentence()
            _ = reader.finish()
        }
    }
}

/// Whether a turn speech mode sees start began while the person watched the
/// session (read from its start) or before (taken as heard).
///
/// - Armed once the screen showed the session loaded, current with the
///   server and idle; once a turn it followed ended; or once the person sent
///   a message (its reply is read).
/// - Disarmed when the app may have been suspended (in the background
///   without holding the audio) or the screen's model was put away: it then
///   waits for the screen's next read of the server's copy, so a turn that
///   ran meanwhile isn't read from its start.
struct SpeechModeArming: Equatable, Sendable {
    private(set) var armed = false
    /// Nothing arms until a read of the server's copy starts and ends.
    private var waitingForRead = false

    /// The session as the screen shows it now. `current`: the transcript is
    /// the server's latest (no read under way); `serverRunning`: the server
    /// said a turn runs; `suspended`: the model is put away (its screen went
    /// earlier) and reads the server again when it comes back.
    mutating func observe(loaded: Bool, current: Bool, inFlight: Bool, serverRunning: Bool, suspended: Bool) {
        if suspended {
            armed = false
            waitingForRead = true
            return
        }
        if !current { waitingForRead = false }
        guard !waitingForRead else { return }
        if loaded, current, !inFlight, !serverRunning { armed = true }
    }

    /// A turn it followed ended. One that ended in the foreground, or while
    /// the app was kept running, says the session is current.
    mutating func turnEnded(inForeground: Bool) {
        if inForeground { waitingForRead = false }
        if !waitingForRead { armed = true }
    }

    /// The person sent a message: the turn that answers it is read whole.
    mutating func personSent() {
        armed = true
        waitingForRead = false
    }

    /// The app may be suspended from now on (in the background, not holding
    /// the audio): what happens meanwhile isn't seen.
    mutating func mayBeSuspended() {
        armed = false
        waitingForRead = true
    }
}

/// What the person did with the message bar, as speech mode sees it.
enum SpeechModeSend: Equatable, Sendable {
    /// A new prompt: a turn of its own.
    case prompt
    /// Into the running turn: the agent answers in the same turn.
    case intoTurn
    /// Waiting for the running turn to end.
    case queued
}

/// Notices the person sending: a message on its way (a prompt, one sent into
/// the running turn, one queued) that wasn't there at the last look.
struct SpeechModeSendDetector: Sendable {
    /// The ids of the messages on their way, by where they go.
    struct Outgoing: Equatable, Sendable {
        /// Prompts not yet in the transcript (the screen's optimistic turns).
        var prompts: Set<String> = []
        /// Messages sent into the running turn, above the message bar.
        var intoTurn: Set<String> = []
        /// Queued messages.
        var queued: Set<String> = []
    }

    private var known: Outgoing?

    /// The messages on their way now; what was sent since the last look, if
    /// anything. The first look only learns them. A queued message that goes
    /// out at the turn's end counts again, as what it becomes.
    mutating func update(_ outgoing: Outgoing) -> SpeechModeSend? {
        defer { known = outgoing }
        guard let known else { return nil }
        if !outgoing.intoTurn.isSubset(of: known.intoTurn) { return .intoTurn }
        if !outgoing.prompts.isSubset(of: known.prompts) { return .prompt }
        if !outgoing.queued.isSubset(of: known.queued) { return .queued }
        return nil
    }

    /// Start over (another session): the next look only learns.
    mutating func reset() {
        known = nil
    }
}

/// When speech mode holds the audio (the session and its playback engine).
/// Holding it is what keeps the app running in the background (the `audio`
/// background mode): between sentences the engine stays running and renders
/// silence, and nothing else keeps the app awake.
///
/// - While it speaks (something queued or playing), always.
/// - While a reply is on its way (a turn runs, not only held for background
///   work) and the app is leaving or out of the foreground, so the event
///   socket keeps receiving with the screen locked.
/// - In the foreground, from the turn's first sentence until it ends, so the
///   audio isn't let go between sentences (other apps' audio would come back
///   and stop again); before it, nothing is held.
struct SpeechModeKeepAlive: Equatable, Sendable {
    /// Speech mode is on for the session on screen.
    var enabled = false
    /// Talk, dictation, read aloud or a clip has the audio.
    var blocked = false
    /// A reply is on its way in that session.
    var replyPending = false
    /// Something is queued or playing.
    var speaking = false
    /// The app is inactive or in the background.
    var inBackground = false
    /// This turn's reply was heard already.
    var spokeThisTurn = false

    var holdsAudio: Bool {
        guard enabled, !blocked else { return false }
        if speaking { return true }
        guard replyPending else { return false }
        return inBackground || spokeThisTurn
    }
}

/// Which sessions have speech mode on, on this iPhone: off by default,
/// remembered per session (its server and conversation) across launches.
struct SpeechModePrefs {
    static let defaultsKey = "codeg.speechMode.sessions"
    /// The most sessions remembered; the oldest switched on go first.
    static let limit = 500

    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    static func key(server: UUID, conversation: Int) -> String {
        "\(server.uuidString.lowercased())/\(conversation)"
    }

    /// The sessions with it on, oldest first.
    var keys: [String] { defaults.stringArray(forKey: Self.defaultsKey) ?? [] }

    func isOn(server: UUID, conversation: Int) -> Bool {
        keys.contains(Self.key(server: server, conversation: conversation))
    }

    func set(_ on: Bool, server: UUID, conversation: Int) {
        let key = Self.key(server: server, conversation: conversation)
        var keys = self.keys.filter { $0 != key }
        if on { keys.append(key) }
        if keys.count > Self.limit { keys.removeFirst(keys.count - Self.limit) }
        defaults.set(keys, forKey: Self.defaultsKey)
    }
}
