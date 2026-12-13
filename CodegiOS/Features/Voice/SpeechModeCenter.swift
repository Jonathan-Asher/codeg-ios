import Foundation
import MediaPlayer
import Observation
import UIKit

/// The session screen's model is the session speech mode follows: it tells
/// ``SessionDetailViewModel/speechModeObserver`` what Talk hears.
extension SessionDetailViewModel: SpeechModeSource {}

/// Speech mode in the app: which sessions have it on (remembered per session
/// on this iPhone), the session screen it follows (the one on screen, which
/// stays so while the app is in the background), and the app's side of
/// ``SpeechModeController``: Talk, read aloud, clips and dictation taking the
/// audio, the app's moves, the Lock Screen and the voice.
@MainActor
@Observable
final class SpeechModeCenter {
    static let shared = SpeechModeCenter()

    /// The sessions with speech mode on (``SpeechModePrefs`` keys).
    private(set) var onKeys: Set<String>
    /// The followed session is being read (something queued or playing).
    private(set) var isSpeaking = false
    private(set) var isPaused = false

    @ObservationIgnored private let prefs: SpeechModePrefs
    @ObservationIgnored private let voice: SpeechModeVoice
    @ObservationIgnored private let controller: SpeechModeController
    /// The session screen on screen, and its server.
    @ObservationIgnored private weak var model: SessionDetailViewModel?
    @ObservationIgnored private var serverID: UUID?
    @ObservationIgnored private var sends = SpeechModeSendDetector()
    @ObservationIgnored private var screen: SpeechModeScreen?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var preload: Task<Void, Never>?

    init(prefs: SpeechModePrefs = SpeechModePrefs()) {
        self.prefs = prefs
        onKeys = Set(prefs.keys)
        voice = SpeechModeVoice()
        controller = SpeechModeController(audio: SpeechModeEngine(owner: .shared), synthesizer: voice)
        controller.host = self
        voice.onFallback = { [weak self] error in
            self?.notice("Speech mode is using the iPhone’s voice: \(SpeechModeController.describe(error))")
        }
        controller.setAppPhase(Self.phase(UIApplication.shared.applicationState))
        observe()
    }

    // MARK: - The switch

    func isOn(server: UUID, conversation: Int?) -> Bool {
        guard let conversation else { return false }
        return onKeys.contains(SpeechModePrefs.key(server: server, conversation: conversation))
    }

    /// The session's speaker button. On, the replies that start from now on
    /// are read; off, the speech stops at once.
    func setOn(_ on: Bool, model: SessionDetailViewModel, server: UUID) {
        guard let conversation = model.conversationID else { return }
        prefs.set(on, server: server, conversation: conversation)
        onKeys = Set(prefs.keys)
        Breadcrumbs.add("speechMode.switch", on ? "on" : "off")
        if self.model == nil || self.model === model {
            bind(model: model, server: server)
        }
    }

    /// The button's session is the one followed and being read.
    func isSpeaking(_ model: SessionDetailViewModel) -> Bool {
        isSpeaking && controller.follows(model)
    }

    // MARK: - The session on screen

    /// A session screen appeared (or its conversation changed): it is the
    /// session on screen. Followed when speech mode is on for it.
    func bind(model: SessionDetailViewModel, server: UUID) {
        if self.model !== model {
            sends.reset()
            screen = nil
        }
        self.model = model
        serverID = server
        refresh()
    }

    /// The screen went (in the foreground): the speech stops.
    func unbind(model: SessionDetailViewModel) {
        guard self.model === model else { return }
        controller.stopFollowing()
        self.model = nil
        serverID = nil
        sends.reset()
        screen = nil
        stateChanged()
    }

    /// What the screen shows (see ``SpeechModeArming``).
    func observeScreen(_ state: SpeechModeScreen, model: SessionDetailViewModel) {
        guard self.model === model else { return }
        screen = state
        controller.observeScreen(loaded: state.loaded, current: state.current, inFlight: state.inFlight,
                                 serverRunning: state.serverRunning, suspended: state.suspended)
    }

    /// The messages on their way from the screen's message bar.
    func outgoing(_ outgoing: SpeechModeSendDetector.Outgoing, model: SessionDetailViewModel) {
        guard self.model === model else { return }
        guard let send = sends.update(outgoing) else { return }
        controller.personSent(send)
    }

    func setTitle(_ title: String?, model: SessionDetailViewModel) {
        guard controller.follows(model) else { return }
        controller.setTitle(title)
    }

    /// Dictation records (the microphone has the audio).
    func setDictating(_ on: Bool) {
        controller.setBlocked(.dictation, on)
    }

    private func refresh() {
        guard let model, let serverID, isOn(server: serverID, conversation: model.conversationID) else {
            controller.stopFollowing()
            stateChanged()
            return
        }
        guard !controller.follows(model) else {
            controller.setTitle(model.summary?.trimmedTitle)
            return
        }
        voice.reset()
        controller.follow(model, title: model.summary?.trimmedTitle)
        if let screen {
            controller.observeScreen(loaded: screen.loaded, current: screen.current, inFlight: screen.inFlight,
                                     serverRunning: screen.serverRunning, suspended: screen.suspended)
        }
    }

    // MARK: - The app

    private func observe() {
        let center = NotificationCenter.default
        func blocking(_ name: Notification.Name, _ blocker: SpeechModeBlocker, _ on: Bool) {
            // Posted on the main thread before the other use changes the
            // session: speech mode lets go first.
            observers.append(center.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                Self.onMain { self?.controller.setBlocked(blocker, on) }
            })
        }
        blocking(.talkWillClaimAudio, .talk, true)
        blocking(.talkDidReleaseAudio, .talk, false)
        blocking(.readAloudWillClaimAudio, .readAloud, true)
        blocking(.readAloudDidReleaseAudio, .readAloud, false)
        blocking(.mediaPlaybackWillClaimAudio, .media, true)
        blocking(.mediaPlaybackDidReleaseAudio, .media, false)
        func moving(_ name: Notification.Name, _ phase: SpeechModeAppPhase) {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.controller.setAppPhase(phase) }
            })
        }
        moving(UIApplication.willResignActiveNotification, .inactive)
        moving(UIApplication.didEnterBackgroundNotification, .background)
        moving(UIApplication.willEnterForegroundNotification, .inactive)
        moving(UIApplication.didBecomeActiveNotification, .active)
    }

    private static func phase(_ state: UIApplication.State) -> SpeechModeAppPhase {
        switch state {
        case .active: .active
        case .inactive: .inactive
        case .background: .background
        @unknown default: .active
        }
    }

    /// Run `work` on the main actor now when on the main thread (a claim must
    /// land before the session changes), else as soon as it can.
    nonisolated private static func onMain(_ work: @escaping @MainActor () -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated { work() }
        } else {
            Task { @MainActor in work() }
        }
    }
}

/// The session as its screen shows it, for ``SpeechModeArming``.
struct SpeechModeScreen: Equatable, Sendable {
    var loaded: Bool
    /// The transcript is the server's latest (no read under way).
    var current: Bool
    var inFlight: Bool
    /// The server said a turn runs.
    var serverRunning: Bool
    /// The model is put away (its screen went earlier).
    var suspended: Bool
}

extension SpeechModeCenter: SpeechModeHost {
    func showNowPlaying(_ nowPlaying: SpeechModeNowPlaying?) {
        guard let nowPlaying else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: nowPlaying.title,
            MPMediaItemPropertyArtist: AppIdentity.displayName,
            MPNowPlayingInfoPropertyPlaybackRate: nowPlaying.playing ? 1.0 : 0.0,
        ]
    }

    func takeRemoteCommands(_ take: Bool) {
        if take {
            RemoteCommandRouter.shared.claim(self)
        } else {
            RemoteCommandRouter.shared.release(self)
        }
    }

    func keepVoiceLoaded(_ keep: Bool) {
        let host = VoiceEngineHost.shared
        guard keep else {
            preload?.cancel()
            preload = nil
            host.release(.speechMode)
            return
        }
        host.acquire(.speechMode)
        // The voice loads while the agent works, so the first sentence isn't
        // kept waiting for it.
        guard VoiceModelStore.shared.isReady, !host.isLoaded, preload == nil else { return }
        preload = Task { [weak self] in
            do {
                try await host.preload()
            } catch {
                SpeechModeEngine.log.error("Speech mode's voice didn't load: \(error.localizedDescription, privacy: .public)")
            }
            self?.preload = nil
        }
    }

    func notice(_ text: String) {
        model?.notice = text
    }

    func stateChanged() {
        let speaking = controller.isSpeaking
        if isSpeaking != speaking { isSpeaking = speaking }
        let paused = controller.isPaused || controller.isInterrupted
        if isPaused != paused { isPaused = paused }
    }
}

/// The Lock Screen's, Control Center's and the AirPods' commands while speech
/// mode reads: play and pause, next (the next sentence), previous (the
/// sentence again) and stop (the rest of the reply isn't read).
extension SpeechModeCenter: RemoteControllable {
    func remotePlay() { controller.resume() }
    func remotePause() { controller.pause() }
    func remoteTogglePlayPause() { controller.togglePause() }
    func remoteStop() { controller.stopReply() }
    func remoteSeek(to seconds: TimeInterval) -> Bool { false }
    var supportsRemoteSeeking: Bool { false }
    func remoteNextTrack() { controller.skip() }
    func remotePreviousTrack() { controller.previous() }
    var supportsTrackCommands: Bool { true }
}

/// Speech mode's voice: read aloud's (BlueTTS with Settings › Voice's voice
/// and speed, Hebrew or English per sentence) once it is downloaded, the
/// iPhone's own voice until then. When BlueTTS fails before any sound, that
/// sentence and the rest are read with the iPhone's voice, and
/// ``onFallback`` says why (once, until ``reset()``).
@MainActor
final class SpeechModeVoice: Synthesizer {
    var onFallback: ((Error) -> Void)?

    private let blue = BlueVoiceSynthesizer()
    private let system = SystemVoiceSynthesizer()
    private var blueFailed = false

    /// Try BlueTTS again (speech mode followed another session).
    func reset() {
        blueFailed = false
    }

    func synthesize(_ unit: SpeechUnit) -> AsyncThrowingStream<SpeechChunk, Error> {
        guard VoiceModelStore.shared.isReady, !blueFailed else { return system.synthesize(unit) }
        let first = blue.synthesize(unit)
        return AsyncThrowingStream { continuation in
            let task = Task { @MainActor [weak self] in
                var heard = false
                do {
                    for try await chunk in first {
                        heard = true
                        continuation.yield(chunk)
                    }
                    continuation.finish()
                } catch {
                    guard !heard, !Task.isCancelled, let self else {
                        continuation.finish(throwing: error)
                        return
                    }
                    self.blueFailed = true
                    self.onFallback?(error)
                    do {
                        for try await chunk in self.system.synthesize(unit) { continuation.yield(chunk) }
                        continuation.finish()
                    } catch {
                        continuation.finish(throwing: error)
                    }
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
