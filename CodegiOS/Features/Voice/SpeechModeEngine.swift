import AVFoundation
import os

extension Notification.Name {
    /// Speech mode is about to take the audio session. Posted on the main
    /// thread, before the session changes (the Camera Control's standing-by
    /// microphone steps aside, as for read aloud).
    static let speechModeWillClaimAudio = Notification.Name("codeg.speechMode.willClaimAudio")
    /// Speech mode let go of the audio session. Main thread.
    static let speechModeDidReleaseAudio = Notification.Name("codeg.speechMode.didReleaseAudio")
}

/// Speech mode's audio on the iPhone (``SpeechModeAudio``): the session as
/// ``AudioSessionUse/speechMode`` (`.playback`, spoken audio, as read aloud)
/// through ``AudioSessionOwner``, and an `AVAudioEngine` with one player node
/// for the speech.
///
/// - Holding it keeps the engine running, silent between sentences: with the
///   `audio` background mode that is what keeps the app (and the session's
///   event socket) running with the screen locked. Nothing else plays, no
///   silent file and no timer; the engine's output only mixes nothing.
/// - A fresh engine for every hold and every restart, so it reads the route
///   as it is now.
/// - Speech comes at any rate and is played at 44.1 kHz (BlueTTS's own),
///   converted when it differs (the iPhone's voice).
/// - An interruption (a call, Siri, another app) stops the engine; its end
///   says whether to go on, and ``resume()`` builds it again. Headphones
///   taken out pause the speech. Another use of the app taking the session
///   is ``SpeechModeAudioEvent/taken``.
/// - Every AVFAudio call that can raise runs through ``AVFAudioGuard``.
@MainActor
final class SpeechModeEngine: SpeechModeAudio {
    nonisolated static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "codeg", category: "speech-mode")
    /// Speech plays at BlueTTS's own rate; other rates are converted to it.
    nonisolated static let sampleRate: Double = 44_100

    var onEvent: ((SpeechModeAudioEvent) -> Void)?
    private(set) var isHolding = false

    private let owner: AudioSessionOwner
    private let format: AVAudioFormat
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var converters: [Double: AVAudioConverter] = [:]
    /// Bumped when queued speech is dropped, so its completions are ignored.
    private var generation = 0
    /// Paused: what is queued waits, and a rebuilt engine doesn't play.
    private var paused = false
    /// iOS interrupted the session; the engine is stopped until ``resume()``.
    private var interrupted = false
    /// Posted ``Notification/Name/speechModeWillClaimAudio`` and not yet the
    /// release.
    private var claimed = false
    private var restartCheck: Task<Void, Never>?
    /// The app's one engine lives as long as the app; its observers too.
    private var observers: [NSObjectProtocol] = []

    init(owner: AudioSessionOwner = .shared) {
        self.owner = owner
        // The standard 44.1 kHz mono format always exists.
        format = AVAudioFormat(standardFormatWithSampleRate: Self.sampleRate, channels: 1)!
        observe()
    }

    // MARK: - Holding

    func hold() throws {
        if isHolding { return }
        claim()
        do {
            try acquireAndBuild()
        } catch {
            Self.log.error("Speech mode's audio didn't start: \(AudioErrorText(error).logLine, privacy: .public)")
            Breadcrumbs.add("speechMode.audio.start_failed")
            teardownEngine()
            releaseClaim()
            throw error
        }
        isHolding = true
        interrupted = false
        Breadcrumbs.add("speechMode.audio.hold")
    }

    func release() {
        guard isHolding || engine != nil || claimed else { return }
        let wasHolding = isHolding
        isHolding = false
        paused = false
        interrupted = false
        restartCheck?.cancel()
        restartCheck = nil
        teardownEngine()
        owner.release(.speechMode)
        releaseClaim()
        if wasHolding { Breadcrumbs.add("speechMode.audio.release") }
    }

    func pause() {
        paused = true
        try? AVFAudioGuard.run("pause speech mode's speech") { player?.pause() }
    }

    func resume() throws -> Bool {
        paused = false
        if !interrupted, let engine, engine.isRunning, let player {
            try AVFAudioGuard.run("resume speech mode's speech") { player.play() }
            return false
        }
        // The engine stopped (an interruption, a route change): the session
        // is activated again and a new engine built; what was queued is gone.
        do {
            try acquireAndBuild()
        } catch {
            Self.log.error("Speech mode's audio didn't come back: \(AudioErrorText(error).logLine, privacy: .public)")
            throw error
        }
        interrupted = false
        Breadcrumbs.add("speechMode.audio.resumed")
        return true
    }

    // MARK: - Speech

    func schedule(_ samples: [Float], sampleRate: Double, onPlayed: @escaping @Sendable () -> Void) {
        guard !samples.isEmpty else { return }
        guard let engine, engine.isRunning, let player else {
            Self.log.notice("Speech dropped: speech mode's audio isn't running")
            return
        }
        guard let buffer = speechBuffer(samples, sampleRate: sampleRate) else {
            Self.log.error("Speech dropped: it didn't convert from \(Int(sampleRate)) Hz")
            return
        }
        let generation = self.generation
        do {
            try AVFAudioGuard.run("queue speech mode's speech") {
                player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                    Task { @MainActor in
                        // Cut off by stopSpeech, a rebuild or the release: not heard.
                        guard let self, self.generation == generation else { return }
                        onPlayed()
                    }
                }
            }
            if !paused, !player.isPlaying {
                try AVFAudioGuard.run("play speech mode's speech") { player.play() }
            }
        } catch {
            Self.log.error("Speech mode couldn't queue speech: \(AudioErrorText(error).logLine, privacy: .public)")
        }
    }

    func stopSpeech() {
        generation &+= 1
        // A stopped player needs `play()` again: `schedule` does it.
        try? AVFAudioGuard.run("stop speech mode's speech") { player?.stop() }
    }

    // MARK: - The engine

    /// Activate the session for speech mode (nothing happens when it is
    /// active for it already) and build the engine, with the owner's one
    /// retry after a clean deactivate. The owner runs the build at once, on
    /// this (the main) thread.
    private func acquireAndBuild() throws {
        try owner.acquire(.speechMode) {
            try MainActor.assumeIsolated { try self.buildEngine() }
        }
    }

    private func buildEngine() throws {
        teardownEngine()
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        self.engine = engine
        self.player = player
        do {
            try AVFAudioGuard.run("set up speech mode's player") {
                engine.attach(player)
                engine.connect(player, to: engine.mainMixerNode, format: format)
            }
            try AVFAudioGuard.run("start speech mode's audio") {
                engine.prepare()
                try engine.start()
            }
            if !paused {
                try AVFAudioGuard.run("start speech mode's player") { player.play() }
            }
        } catch {
            teardownEngine()
            throw error
        }
    }

    /// Drop the engine (the session stays as it is).
    private func teardownEngine() {
        generation &+= 1
        guard let engine else { return }
        let player = self.player
        self.engine = nil
        self.player = nil
        try? AVFAudioGuard.run("stop speech mode's player") { player?.stop() }
        try? AVFAudioGuard.run("stop speech mode's audio") { engine.stop() }
    }

    /// `samples` at `sampleRate` as a buffer in the player's format.
    private func speechBuffer(_ samples: [Float], sampleRate: Double) -> AVAudioPCMBuffer? {
        guard sampleRate > 0 else { return nil }
        if abs(sampleRate - Self.sampleRate) < 1 { return TalkAudioEngine.pcmBuffer(samples, format: format) }
        guard let sourceFormat = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
              let source = TalkAudioEngine.pcmBuffer(samples, format: sourceFormat) else { return nil }
        let converter: AVAudioConverter
        if let cached = converters[sampleRate] {
            converter = cached
        } else {
            guard let made = AVAudioConverter(from: sourceFormat, to: format) else { return nil }
            converters[sampleRate] = made
            converter = made
        }
        // Each piece of speech is a whole of its own.
        converter.reset()
        let capacity = AVAudioFrameCount(Double(samples.count) * Self.sampleRate / sampleRate) + 1024
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: out, error: &error) { _, inputStatus in
            if supplied {
                inputStatus.pointee = .endOfStream
                return nil
            }
            supplied = true
            inputStatus.pointee = .haveData
            return source
        }
        guard status != .error, error == nil, out.frameLength > 0 else { return nil }
        return out
    }

    // MARK: - The session's events

    private func observe() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil,
                                            queue: .main) { [weak self] note in
            let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
                .flatMap { AVAudioSession.InterruptionType(rawValue: $0) }
            let options = (note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt)
                .map { AVAudioSession.InterruptionOptions(rawValue: $0) } ?? []
            MainActor.assumeIsolated { self?.interruption(type, shouldResume: options.contains(.shouldResume)) }
        })
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil,
                                            queue: .main) { [weak self] note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt)
                .flatMap { AVAudioSession.RouteChangeReason(rawValue: $0) }
            MainActor.assumeIsolated { self?.routeChanged(reason) }
        })
        observers.append(center.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil,
                                            queue: .main) { [weak self] note in
            let changed = note.object as AnyObject?
            MainActor.assumeIsolated {
                // Only this engine's change matters (read aloud, Talk and the
                // dictation recorder have engines of their own).
                guard let self, let engine = self.engine, changed === engine else { return }
                self.scheduleRestartCheck()
            }
        })
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil,
                                            queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.mediaServicesWereReset() }
        })
        // Another use of the app took the session. Posted inside the owner's
        // acquire, maybe off the main thread.
        let owner = self.owner
        observers.append(center.addObserver(forName: .audioSessionUseWillChange, object: nil,
                                            queue: nil) { [weak self] note in
            guard (note.object as AnyObject?) === owner,
                  note.userInfo?["from"] as? String == AudioSessionUse.speechMode.rawValue else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.sessionTaken() }
            }
        })
    }

    private func interruption(_ type: AVAudioSession.InterruptionType?, shouldResume: Bool) {
        guard isHolding else { return }
        switch type {
        case .began?:
            guard !interrupted else { return }
            interrupted = true
            restartCheck?.cancel()
            restartCheck = nil
            // iOS stopped the engine; what was queued won't be heard.
            teardownEngine()
            Breadcrumbs.add("speechMode.audio.interrupted")
            onEvent?(.interrupted)
        case .ended?:
            guard interrupted else { return }
            Breadcrumbs.add("speechMode.audio.interruption_ended", shouldResume ? "resume" : "wait")
            onEvent?(.interruptionEnded(shouldResume: shouldResume))
        default:
            break
        }
    }

    private func routeChanged(_ reason: AVAudioSession.RouteChangeReason?) {
        guard isHolding, !interrupted else { return }
        if reason == .oldDeviceUnavailable {
            // Headphones out: pause, as other audio does, rather than go on
            // out loud.
            if !paused {
                pause()
                onEvent?(.routeLost)
            }
        }
        scheduleRestartCheck()
    }

    /// A route or configuration change: once things settle, build the
    /// engine again if it stopped.
    private func scheduleRestartCheck() {
        guard isHolding, !interrupted else { return }
        restartCheck?.cancel()
        restartCheck = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled, let self else { return }
            self.restartCheck = nil
            self.restartIfStopped()
        }
    }

    private func restartIfStopped() {
        guard isHolding, !interrupted, engine?.isRunning != true else { return }
        Self.log.notice("Speech mode's engine stopped; starting it again")
        Breadcrumbs.add("speechMode.audio.restart")
        do {
            try acquireAndBuild()
            onEvent?(.restarted)
        } catch {
            Self.log.error("Speech mode's audio stopped: \(AudioErrorText(error).logLine, privacy: .public)")
            lose()
        }
    }

    private func mediaServicesWereReset() {
        guard isHolding else { return }
        // Every audio object is gone: drop ours without calling into them.
        engine = nil
        player = nil
        converters = [:]
        generation &+= 1
        Breadcrumbs.add("speechMode.audio.media_reset")
        lose()
    }

    /// Another use of the app took the session from speech mode.
    private func sessionTaken() {
        guard isHolding, owner.activeUse != .speechMode else { return }
        Breadcrumbs.add("speechMode.audio.taken")
        lose()
    }

    /// The audio is gone without speech mode letting go: drop the engine,
    /// leave the session to whoever has it, and say so.
    private func lose() {
        isHolding = false
        paused = false
        interrupted = false
        restartCheck?.cancel()
        restartCheck = nil
        teardownEngine()
        releaseClaim()
        onEvent?(.taken)
    }

    private func claim() {
        guard !claimed else { return }
        claimed = true
        NotificationCenter.default.post(name: .speechModeWillClaimAudio, object: self)
    }

    private func releaseClaim() {
        guard claimed else { return }
        claimed = false
        NotificationCenter.default.post(name: .speechModeDidReleaseAudio, object: self)
    }
}
