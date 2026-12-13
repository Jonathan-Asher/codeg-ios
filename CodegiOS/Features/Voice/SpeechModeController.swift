import Foundation

// Speech mode: the session on screen reads its replies aloud as they stream.
// This is its logic, over protocols (Foundation and Talk/Core only): the app's
// side is SpeechModeCenter.swift (the switch per session, the app's moves,
// the Lock Screen) and SpeechModeEngine.swift (the audio session and engine).

/// The session speech mode follows: in the app, the session screen's model
/// (``SessionDetailViewModel/speechModeObserver``). Setting the observer
/// replays the live turn's text and the background hold to it.
@MainActor
protocol SpeechModeSource: AnyObject {
    var speechModeObserver: SessionTalkObserver? { get set }
}

/// What happened to speech mode's audio.
enum SpeechModeAudioEvent: Equatable, Sendable {
    /// A call, Siri or another app's audio interrupted it: iOS stopped the
    /// engine where it was.
    case interrupted
    /// The interruption ended; `shouldResume`: iOS says to go on.
    case interruptionEnded(shouldResume: Bool)
    /// The engine was built again (the route changed, or the media services
    /// were reset): what was queued is gone and is said again.
    case restarted
    /// The headphones went away: the speech paused, as other audio does.
    case routeLost
    /// Another part of the app took the audio session.
    case taken
}

/// Speech mode's audio: the audio session for speech mode, and an engine
/// that plays the speech. While it is held the engine runs (silent between
/// sentences), which keeps the app running in the background.
@MainActor
protocol SpeechModeAudio: SpeechAudioOutput {
    /// The session is held and the engine built.
    var isHolding: Bool { get }
    var onEvent: ((SpeechModeAudioEvent) -> Void)? { get set }
    /// Take the audio session and start the engine. Throws (an error with a
    /// plain description) when it can't.
    func hold() throws
    /// Stop the engine and let the session go, so other apps' audio resumes.
    func release()
    /// Pause what plays; what is queued waits.
    func pause()
    /// Play again. Returns true when the engine had to be built again, so
    /// what was queued is gone (and is to be said again).
    func resume() throws -> Bool
}

/// What speech mode shows and asks of the rest of the app.
@MainActor
protocol SpeechModeHost: AnyObject {
    /// The Lock Screen's Now Playing (nil: speech mode shows nothing).
    func showNowPlaying(_ nowPlaying: SpeechModeNowPlaying?)
    /// The Lock Screen's and the AirPods' commands come to speech mode (true)
    /// or no longer do.
    func takeRemoteCommands(_ take: Bool)
    /// Keep the voice loaded (and load it now) while a reply is on its way or
    /// being read; let it go after a quiet spell otherwise.
    func keepVoiceLoaded(_ keep: Bool)
    /// A one-line notice in the session (a failure); never blocks anything.
    func notice(_ text: String)
    /// Speaking, paused or holding changed (the session's button shows it).
    func stateChanged()
}

/// What the Lock Screen shows while speech mode holds the audio.
struct SpeechModeNowPlaying: Equatable, Sendable {
    var title: String
    var playing: Bool
}

/// Who else has the audio; speech mode stays quiet while any does.
enum SpeechModeBlocker: String, Hashable, Sendable {
    case talk
    case readAloud
    case media
    case dictation
    /// Another part of the app took the session without saying so first;
    /// until the person sends or a new turn starts.
    case taken
}

/// Where the app is.
enum SpeechModeAppPhase: Equatable, Sendable {
    case active
    /// Leaving the foreground, or only covered for a moment (Control Center,
    /// the notification shade, a call's banner).
    case inactive
    case background
}

/// Reads the replies of the session it follows aloud, sentence by sentence as
/// they stream (``SpeechModeFeed``), on ``SentenceSpeaker`` over speech
/// mode's audio.
///
/// - Following starts when the session's screen is on screen with speech
///   mode on: what the session already shows (history, a reply that finished
///   or is half written) is taken as heard.
/// - Speech stops at once when following stops (switched off, the screen
///   left), the person sends a message, the turn is stopped, or Talk,
///   dictation, read aloud or a clip takes the audio.
/// - The audio is held as ``SpeechModeKeepAlive`` says, and let go a moment
///   (``Timing/releaseGrace``) after nothing needs it.
/// - The Lock Screen pauses, resumes, skips a sentence, says it again or
///   stops the reply. Calls and other apps' audio pause it; it goes on when
///   iOS says so.
/// - A failure (the audio, the voice) is said once in the session's notice
///   line; the session goes on as if speech mode were off.
@MainActor
final class SpeechModeController: SessionTalkObserver {
    struct Timing: Sendable {
        /// How long the audio stays held once nothing needs it, so a turn
        /// that follows at once (a queued message) keeps it.
        var releaseGrace: Duration = .seconds(3)
        /// Paused this long, the rest of what was being read is dropped and
        /// the audio let go.
        var pauseLimit: Duration = .seconds(300)
        /// A reply expected (a message sent, the screen shows a turn starting)
        /// without a word of the turn yet stops being expected after this.
        var replyWait: Duration = .seconds(120)
    }

    /// The session followed (speech mode on and its screen on screen).
    private(set) var isFollowing = false
    /// Paused from the Lock Screen, the AirPods or a lost route.
    private(set) var isPaused = false
    /// A call or another app's audio interrupted it, and it hasn't resumed.
    private(set) var isInterrupted = false
    /// Something is queued or playing.
    var isSpeaking: Bool { speaker.isActive }
    var holdsAudio: Bool { audio.isHolding }
    /// Who else has the audio now.
    private(set) var blockers: Set<SpeechModeBlocker> = []
    /// The keep-alive inputs as last worked out (tests, diagnostics).
    private(set) var keepAlive = SpeechModeKeepAlive()

    private let audio: SpeechModeAudio
    /// Set once, after the app's center is made.
    weak var host: SpeechModeHost?
    private let speaker: SentenceSpeaker
    private let timing: Timing
    private let now: () -> Date

    private weak var source: SpeechModeSource?
    private var title: String?
    private var feed = SpeechModeFeed()
    private var arming = SpeechModeArming()
    private var phase: SpeechModeAppPhase = .active
    /// The live turn streams (``SessionTalkObserver/talkLiveText(turnID:text:isStreaming:)``).
    private var streaming = false
    /// The turn is held only for background work.
    private var awaiting = false
    /// A reply is on its way that the session hasn't passed a word of yet: a
    /// message just went out, or the screen shows a turn starting. Locking
    /// the phone right after sending keeps the app running for it.
    private var expectingReply = false
    private var expectTask: Task<Void, Never>?
    /// The observer is being set: the session replays what it shows, which
    /// is taken as heard.
    private var startingUp = false
    /// Background turns written before this are taken as heard.
    private var followedSince = Date.distantPast
    private var noticeGiven = false
    private var voiceKept = false
    /// The audio couldn't be had: not tried again until something changes
    /// (a new turn, a send, the app's move, the other use letting go), so a
    /// stream of text doesn't retry it on every piece.
    private var holdFailed = false
    /// Speech mode set the Lock Screen (Now Playing and the commands): only
    /// then does it clear them.
    private var ownsLockScreen = false
    private var lastNowPlaying: SpeechModeNowPlaying?
    private var releaseTask: Task<Void, Never>?
    private var pauseTask: Task<Void, Never>?

    init(audio: SpeechModeAudio, synthesizer: Synthesizer, host: SpeechModeHost? = nil,
         clock: TalkClock = SystemTalkClock(), timing: Timing = Timing(), now: @escaping () -> Date = Date.init) {
        self.audio = audio
        self.host = host
        self.timing = timing
        self.now = now
        speaker = SentenceSpeaker(audio: audio, synthesizer: synthesizer, clock: clock)
        speaker.onUnitStarted = { [weak self] _ in
            guard let self else { return }
            self.keepAlive.spokeThisTurn = true
            self.update()
        }
        speaker.onFinished = { [weak self] in self?.update() }
        speaker.onFailure = { [weak self] _, error in
            self?.tell("Speech mode couldn’t read part of the reply: \(Self.describe(error))")
        }
        self.audio.onEvent = { [weak self] event in self?.audioEvent(event) }
    }

    // MARK: - Following

    /// Follow `source` (speech mode is on and its screen shows): what it
    /// shows now is taken as heard; turns that start from now on are read.
    func follow(_ source: SpeechModeSource, title: String?) {
        if isFollowing, self.source === source {
            self.title = title
            return
        }
        stopFollowing()
        feed = SpeechModeFeed()
        arming = SpeechModeArming()
        followedSince = now()
        noticeGiven = false
        holdFailed = false
        streaming = false
        awaiting = false
        expectReply(false)
        blockers.remove(.taken)
        self.source = source
        self.title = title
        isFollowing = true
        startingUp = true
        source.speechModeObserver = self
        startingUp = false
        update()
    }

    /// Stop following (switched off, or the screen left): the speech stops
    /// now and the audio is let go.
    func stopFollowing() {
        let wasFollowing = isFollowing
        isFollowing = false
        if let source, source.speechModeObserver === self { source.speechModeObserver = nil }
        source = nil
        speaker.stop()
        streaming = false
        awaiting = false
        expectReply(false)
        blockers.remove(.taken)
        letGo()
        if wasFollowing { update() }
    }

    /// Whether `source` is the session followed.
    func follows(_ source: SpeechModeSource) -> Bool { isFollowing && self.source === source }

    /// The session's title changed (Now Playing shows it).
    func setTitle(_ title: String?) {
        guard self.title != title else { return }
        self.title = title
        showNowPlaying()
    }

    /// The session as its screen shows it (see ``SpeechModeArming``).
    func observeScreen(loaded: Bool, current: Bool, inFlight: Bool, serverRunning: Bool, suspended: Bool) {
        arming.observe(loaded: loaded, current: current, inFlight: inFlight, serverRunning: serverRunning,
                       suspended: suspended)
        guard isFollowing else { return }
        if inFlight, !streaming, !expectingReply {
            expectReply(true)
            update()
        } else if !inFlight, expectingReply {
            expectReply(false)
            update()
        }
    }

    /// Whether a turn that starts now is read from its start (tests).
    var readsNewTurnsFromStart: Bool { arming.armed }

    // MARK: - What the person does

    /// The person sent a message: the speech stops now. A prompt's reply is
    /// read whole; a message into the turn is answered in it, so reading goes
    /// on with what comes next; a queued one leaves the rest of the reply
    /// unread (its own reply is read when it goes out).
    func personSent(_ send: SpeechModeSend) {
        blockers.remove(.taken)
        holdFailed = false
        guard isFollowing else { return }
        speaker.stop()
        switch send {
        case .prompt:
            arming.personSent()
            expectReply(true)
        case .intoTurn:
            feed.skipLive()
            arming.personSent()
        case .queued:
            feed.muteLive()
        }
        if isPaused || isInterrupted { resumePlayback() }
        update()
    }

    /// Talk, read aloud, a clip or dictation took the audio (or gave it
    /// back). Taking it stops the speech and lets the audio go at once,
    /// before the other use changes the session.
    func setBlocked(_ blocker: SpeechModeBlocker, _ on: Bool) {
        let wasBlocked = !blockers.isEmpty
        if on { blockers.insert(blocker) } else { blockers.remove(blocker) }
        if !on { holdFailed = false }
        if on, !wasBlocked {
            speaker.stop()
            letGo()
        }
        update()
    }

    /// The app moved between the foreground and the background.
    func setAppPhase(_ newPhase: SpeechModeAppPhase) {
        let old = phase
        phase = newPhase
        if newPhase != old { holdFailed = false }
        if newPhase == .background, !audio.isHolding { arming.mayBeSuspended() }
        // Back in front with speech an interruption left waiting: go on.
        if newPhase == .active, old != .active, isInterrupted, !isPaused, speaker.isActive { resumePlayback() }
        update()
    }

    // MARK: - The Lock Screen

    func pause() {
        guard audio.isHolding, !isPaused else { return }
        audio.pause()
        isPaused = true
        schedulePauseLimit()
        update()
    }

    func resume() {
        guard isPaused || isInterrupted else { return }
        isPaused = false
        resumePlayback()
        update()
    }

    func togglePause() {
        if isPaused || isInterrupted { resume() } else { pause() }
    }

    /// Next track: on to the next sentence.
    func skip() {
        speaker.skipCurrent()
        update()
    }

    /// Previous track: the sentence playing again from its start.
    func previous() {
        speaker.restartCurrent()
    }

    /// Stop: this reply isn't read further; the next one is.
    func stopReply() {
        speaker.stop()
        feed.muteLive()
        isPaused = false
        pauseTask?.cancel()
        pauseTask = nil
        update()
    }

    // MARK: - SessionTalkObserver

    func talkLiveText(turnID: String, text: String, isStreaming: Bool) {
        guard isFollowing else { return }
        let output = feed.liveText(turnID: turnID, text: text, isStreaming: isStreaming,
                                   fromStart: !startingUp && arming.armed)
        if output.newTurn {
            keepAlive.spokeThisTurn = false
            blockers.remove(.taken)
            holdFailed = false
        }
        if output.stopsSpeech { speaker.stop() }
        streaming = isStreaming
        expectReply(false)
        if !startingUp { speak(output.units) }
        update()
    }

    func talkTurnEnded(turnID: String, stopReason: String?) {
        guard isFollowing else { return }
        let output = feed.turnEnded(turnID: turnID, stopReason: stopReason)
        if output.stopsSpeech { speaker.stop() }
        streaming = false
        awaiting = false
        expectReply(false)
        // Ended while the app ran (in front, or kept running by the audio).
        arming.turnEnded(inForeground: phase == .active || audio.isHolding)
        speak(output.units)
        update()
    }

    func talkAwaitingBackground(_ awaiting: Bool) {
        guard isFollowing else { return }
        self.awaiting = awaiting
        let units = feed.awaitingBackground(awaiting)
        if !startingUp { speak(units) }
        update()
    }

    func talkBackgroundTurns(_ turns: [MessageTurn]) {
        guard isFollowing else { return }
        speak(feed.backgroundTurns(turns, heardBefore: followedSince))
        update()
    }

    func talkPendingChanged() {}

    // MARK: - Speaking

    private func speak(_ units: [SpeechUnit]) {
        guard !units.isEmpty, isFollowing, blockers.isEmpty else { return }
        if !audio.isHolding {
            guard takeAudio() else { return }
        }
        speaker.enqueue(units)
    }

    /// Work out whether the audio is held, and hold it or let it go.
    private func update() {
        keepAlive.enabled = isFollowing
        keepAlive.blocked = !blockers.isEmpty
        keepAlive.replyPending = (streaming && !awaiting) || expectingReply
        keepAlive.speaking = speaker.isActive
        keepAlive.inBackground = phase != .active
        let needsVoice = isFollowing && blockers.isEmpty && (keepAlive.replyPending || keepAlive.speaking)
        if needsVoice != voiceKept {
            voiceKept = needsVoice
            host?.keepVoiceLoaded(needsVoice)
        }
        if keepAlive.holdsAudio {
            releaseTask?.cancel()
            releaseTask = nil
            if !audio.isHolding, !isInterrupted, !holdFailed { _ = takeAudio() }
        } else if audio.isHolding {
            if !isFollowing || !blockers.isEmpty {
                letGo()
            } else if releaseTask == nil {
                let grace = timing.releaseGrace
                releaseTask = Task { [weak self] in
                    try? await Task.sleep(for: grace)
                    guard !Task.isCancelled, let self else { return }
                    self.releaseTask = nil
                    if !self.keepAlive.holdsAudio { self.letGo() }
                    self.host?.stateChanged()
                }
            }
        }
        showNowPlaying()
        host?.stateChanged()
    }

    /// Take the audio, with the Lock Screen's commands; false (and a notice)
    /// when it can't be had.
    private func takeAudio() -> Bool {
        guard !holdFailed else { return false }
        do {
            try audio.hold()
        } catch {
            holdFailed = true
            tell("Speech mode couldn’t start the audio: \(Self.describe(error))")
            return false
        }
        isInterrupted = false
        ownsLockScreen = true
        host?.takeRemoteCommands(true)
        showNowPlaying()
        return true
    }

    /// Let the audio go now, with the Lock Screen's commands. In the
    /// background the app may be suspended from here on.
    private func letGo() {
        releaseTask?.cancel()
        releaseTask = nil
        pauseTask?.cancel()
        pauseTask = nil
        isPaused = false
        isInterrupted = false
        if audio.isHolding { audio.release() }
        if ownsLockScreen {
            ownsLockScreen = false
            lastNowPlaying = nil
            host?.takeRemoteCommands(false)
            host?.showNowPlaying(nil)
        }
        if phase == .background { arming.mayBeSuspended() }
    }

    /// Play again after a pause or an interruption; what the engine lost is
    /// said again from the sentence that was playing.
    private func resumePlayback() {
        pauseTask?.cancel()
        pauseTask = nil
        isPaused = false
        guard audio.isHolding else {
            isInterrupted = false
            return
        }
        do {
            let restarted = try audio.resume()
            isInterrupted = false
            if restarted { speaker.respeak() }
        } catch {
            tell("Speech mode couldn’t start the audio again: \(Self.describe(error))")
            speaker.stop()
            feed.muteLive()
            letGo()
        }
    }

    /// Expect a reply that hasn't started yet (for at most
    /// ``Timing/replyWait``), or stop expecting one.
    private func expectReply(_ expecting: Bool) {
        expectTask?.cancel()
        expectTask = nil
        expectingReply = expecting
        guard expecting else { return }
        let wait = timing.replyWait
        expectTask = Task { [weak self] in
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled, let self, self.expectingReply else { return }
            self.expectTask = nil
            self.expectingReply = false
            self.update()
        }
    }

    private func schedulePauseLimit() {
        pauseTask?.cancel()
        let limit = timing.pauseLimit
        pauseTask = Task { [weak self] in
            try? await Task.sleep(for: limit)
            guard !Task.isCancelled, let self, self.isPaused else { return }
            self.pauseTask = nil
            self.stopReply()
        }
    }

    private func audioEvent(_ event: SpeechModeAudioEvent) {
        switch event {
        case .interrupted:
            isInterrupted = true
        case .interruptionEnded(let shouldResume):
            guard isInterrupted else { break }
            if shouldResume, !isPaused {
                resumePlayback()
            } else if speaker.isActive {
                // Waits for Play on the Lock Screen (or the app's return).
                isPaused = true
                schedulePauseLimit()
            }
        case .restarted:
            speaker.respeak()
        case .routeLost:
            if speaker.isActive, !isPaused {
                isPaused = true
                schedulePauseLimit()
            }
        case .taken:
            speaker.stop()
            blockers.insert(.taken)
            letGo()
        }
        update()
    }

    private func showNowPlaying() {
        guard ownsLockScreen, audio.isHolding, isFollowing else { return }
        let name = title.flatMap { $0.isEmpty ? nil : $0 } ?? "Agent reply"
        let nowPlaying = SpeechModeNowPlaying(title: name, playing: !isPaused && !isInterrupted)
        guard nowPlaying != lastNowPlaying else { return }
        lastNowPlaying = nowPlaying
        host?.showNowPlaying(nowPlaying)
    }

    /// A notice, once while following.
    private func tell(_ text: String) {
        guard !noticeGiven else { return }
        noticeGiven = true
        host?.notice(text)
    }

    /// An error as a clause for a notice: its own words, with a full stop.
    static func describe(_ error: Error) -> String {
        var text = ((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { text = "an error" }
        if !text.hasSuffix(".") { text += "." }
        // "A call …" → "a call …"; a name stays ("BlueTTS …", "ONNX …").
        let firstWord = text.prefix { !$0.isWhitespace }
        guard let first = text.first, first.isUppercase,
              !firstWord.dropFirst().contains(where: \.isUppercase) else { return text }
        return first.lowercased() + text.dropFirst()
    }
}
