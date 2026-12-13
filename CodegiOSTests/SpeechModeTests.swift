import XCTest
@testable import Codeg

// Speech mode's logic, without the iPhone: the streamed reply cut into
// sentences (Hebrew and English, Markdown, code blocks opening and closing
// mid-stream, lists of files), when a turn is read from its start, what a
// send does, when the audio is held, the switch per session, and the
// controller over a fake audio engine, voice and session. Runs in the Talk
// harness too (TESTS=... with TalkSpeechTextTests.swift for its helpers).

// MARK: - The feed

final class SpeechModeFeedTests: XCTestCase {
    private typealias Reader = TalkIncrementalSpeechTextTests

    /// Stream `chunks` into one live turn of a feed (each call carries the
    /// whole text so far, as the session does), then end it.
    private func stream(_ chunks: [String], fromStart: Bool = true, end: String? = "end_turn") -> [String] {
        var feed = SpeechModeFeed()
        var text = ""
        var said: [String] = []
        for chunk in chunks {
            text += chunk
            said += feed.liveText(turnID: "t", text: text, isStreaming: true, fromStart: fromStart).units.map(\.text)
        }
        if let end {
            said += feed.liveText(turnID: "t", text: text, isStreaming: false, fromStart: fromStart).units.map(\.text)
            said += feed.turnEnded(turnID: "t", stopReason: end).units.map(\.text)
        }
        return said
    }

    private func letters(_ text: String) -> [String] { text.map { String($0) } }

    func testEnglishDeltasBecomeWholeSentences() {
        let reply = "I fixed the login bug. The tests pass now! Want me to push it?"
        var feed = SpeechModeFeed()
        var text = ""
        var said: [String] = []
        for letter in letters(reply) {
            text += letter
            let units = feed.liveText(turnID: "t", text: text, isStreaming: true, fromStart: true).units
            // Never half a sentence: each unit said ends a sentence.
            for unit in units { XCTAssertTrue([".", "!", "?"].contains(unit.text.last), unit.text) }
            said += units.map(\.text)
        }
        said += feed.turnEnded(turnID: "t", stopReason: "end_turn").units.map(\.text)
        XCTAssertEqual(said, ["I fixed the login bug.", "The tests pass now!", "Want me to push it?"])
    }

    func testHebrewDeltasBecomeWholeSentences() {
        let reply = "עדכנתי את הקובץ. הבדיקות עוברות עכשיו! לדחוף?"
        XCTAssertEqual(stream(letters(reply)), ["עדכנתי את הקובץ.", "הבדיקות עוברות עכשיו!", "לדחוף?"])
        var feed = SpeechModeFeed()
        let first = feed.liveText(turnID: "t", text: "עדכנתי את הקובץ. הבדי", isStreaming: true, fromStart: true)
        XCTAssertEqual(first.units.map(\.text), ["עדכנתי את הקובץ."])
        XCTAssertEqual(first.units.first?.language, .hebrew)
    }

    func testMixedLanguagesKeepTheirHints() {
        let said = SpeechModeFeed().reading("The build passed. הבדיקות עברו.")
        XCTAssertEqual(said.map(\.text), ["The build passed.", "הבדיקות עברו."])
        XCTAssertEqual(said.map(\.language), [.english, .hebrew])
    }

    func testMarkdownSymbolsAreNotRead() {
        let reply = "## The plan\n\n**First** I check `login.ts`, then *fix* it. See [the docs](https://example.com/x).\n\n> Quoted note.\n"
        let said = stream(Reader.chunkings(of: reply)[0]).joined(separator: " ")
        for symbol in ["#", "*", "`", "[", "](", ">"] {
            XCTAssertFalse(said.contains(symbol), "\(symbol) in \(said)")
        }
        XCTAssertTrue(said.contains("The plan"))
        XCTAssertTrue(said.contains("First I check login.ts, then fix it."), said)
        XCTAssertTrue(said.contains("See the docs."), said)
    }

    func testACodeFenceOpenedAndClosedMidStreamIsSkipped() {
        let chunks = ["Before the code.\n\n``", "`swi", "ft\nlet x = 1. y = 2\n", "print(x)\n``", "`\n\nAfter the", " code.\n"]
        XCTAssertEqual(stream(chunks), ["Before the code.", "After the code."])
        // Cut anywhere, the same.
        let reply = chunks.joined()
        for chunking in Reader.chunkings(of: reply) {
            XCTAssertEqual(stream(chunking), ["Before the code.", "After the code."], "\(chunking)")
        }
    }

    func testAFenceStillOpenWhenTheReplyEndsIsSkipped() {
        XCTAssertEqual(stream(["Here it is.\n\n```sh\nnpm test. And", " more\n"]), ["Here it is."])
    }

    func testDiffsAndListsOfFilesAreSkipped() {
        let reply = """
            I changed three files:

            - `src/app.ts`
            - CodegiOS/Features/Voice/SpeechText.swift:42
            - [README.md](README.md), `docs/FORK.md`

            ```diff
            - old line.
            + new line.
            ```

            All done.
            """
        let said = stream(Reader.chunkings(of: reply)[0])
        XCTAssertEqual(said.count, 2, "\(said)")
        XCTAssertTrue(said.first?.hasPrefix("I changed three files") == true, "\(said)")
        XCTAssertEqual(said.last, "All done.")
        let joined = said.joined(separator: " ")
        for name in ["app.ts", "SpeechText", "README", "FORK", "old line", "new line"] {
            XCTAssertFalse(joined.contains(name), "\(name) in \(joined)")
        }
    }

    func testListItemsThatAreNotJustFilesAreRead() {
        let said = stream(["- Node.js is fast enough here.\n- Run `npm test` before pushing.\n- 1/2 of them pass.\n"])
        XCTAssertEqual(said, ["Node.js is fast enough here.", "Run npm test before pushing.", "1/2 of them pass."])
    }

    func testFileListItems() {
        for item in ["`src/app.ts`", "src/app.ts", "~/Work/codeg/", "`README.md`", "[README.md](README.md)",
                     "`a.ts`, `b.ts`", "**src/x.swift:12**", "app/main.go#L10-L20", "./run.sh", "`src/components`",
                     "Sources/", "/etc/hosts"] {
            XCTAssertTrue(SpeechText.isFileListItem(item), item)
        }
        for item in ["README.md", "Node.js is fast", "Fixed src/app.ts", "1/2", "2026/12/12", "and/or", "read/write",
                     "TCP/IP", "", "[the docs](https://x.com/a.md)"] {
            XCTAssertFalse(SpeechText.isFileListItem(item), item)
        }
    }

    func testEveryChunkingReadsLikeTheWholeReply() {
        for fixture in Reader.allFixtures {
            let whole = Reader.read([fixture], options: .speechMode)
            XCTAssertEqual(Reader.joined(whole), Reader.batch(fixture, options: .speechMode), fixture.debugDescription)
            for chunks in Reader.chunkings(of: fixture).prefix(8) {
                XCTAssertEqual(Reader.read(chunks, options: .speechMode), whole, fixture.debugDescription)
            }
        }
    }

    func testAReplyThatGoesOnAfterAToolGoesOnInTheSameQueue() {
        var feed = SpeechModeFeed()
        var said = feed.liveText(turnID: "t", text: "Looking at the log", isStreaming: true, fromStart: true).units
        XCTAssertTrue(said.isEmpty, "half a sentence waits")
        // A tool ran: the session joins the runs with a blank line.
        said += feed.liveText(turnID: "t", text: "Looking at the log.\n\n", isStreaming: true, fromStart: true).units
        said += feed.liveText(turnID: "t", text: "Looking at the log.\n\nFound it: a typo.", isStreaming: true,
                              fromStart: true).units
        said += feed.turnEnded(turnID: "t", stopReason: "end_turn").units
        XCTAssertEqual(said.map(\.text), ["Looking at the log.", "Found it: a typo."])
        XCTAssertEqual(said.map(\.id.reply), ["t", "t"])
    }

    func testATurnSeenMidReplyStartsAtItsNextSentence() {
        var feed = SpeechModeFeed()
        let first = feed.liveText(turnID: "t", text: "Old news. Half a sen", isStreaming: true, fromStart: false)
        XCTAssertTrue(first.newTurn)
        XCTAssertTrue(first.units.isEmpty, "what is there is taken as heard")
        let more = feed.liveText(turnID: "t", text: "Old news. Half a sentence. Fresh news. ", isStreaming: true,
                                 fromStart: false)
        let end = feed.turnEnded(turnID: "t", stopReason: "end_turn")
        XCTAssertEqual((more.units + end.units).map(\.text), ["Fresh news."])
    }

    func testAFinishedReplyIsNotReadAgain() {
        var feed = SpeechModeFeed()
        let replay = feed.liveText(turnID: "t", text: "All done. Bye.", isStreaming: false, fromStart: false)
        XCTAssertTrue(replay.units.isEmpty)
        XCTAssertTrue(feed.turnEnded(turnID: "t", stopReason: "end_turn").units.isEmpty)
    }

    func testANewTurnStopsTheOneBefore() {
        var feed = SpeechModeFeed()
        _ = feed.liveText(turnID: "a", text: "One. Two", isStreaming: true, fromStart: true)
        let next = feed.liveText(turnID: "b", text: "Three. ", isStreaming: true, fromStart: true)
        XCTAssertTrue(next.newTurn)
        XCTAssertTrue(next.stopsSpeech)
        XCTAssertEqual(next.units.map(\.text), ["Three."])
        XCTAssertEqual(feed.liveTurnID, "b")
    }

    func testACancelledTurnStopsAndAnyOtherSaysItsLastSentence() {
        var feed = SpeechModeFeed()
        _ = feed.liveText(turnID: "a", text: "One. Two without end", isStreaming: true, fromStart: true)
        let cancelled = feed.turnEnded(turnID: "a", stopReason: "cancelled")
        XCTAssertTrue(cancelled.stopsSpeech)
        XCTAssertTrue(cancelled.units.isEmpty)

        _ = feed.liveText(turnID: "b", text: "Three. Four without end", isStreaming: true, fromStart: true)
        let ended = feed.turnEnded(turnID: "b", stopReason: "end_turn")
        XCTAssertFalse(ended.stopsSpeech)
        XCTAssertEqual(ended.units.map(\.text), ["Four without end."])
        XCTAssertTrue(feed.turnEnded(turnID: "b", stopReason: "end_turn").units.isEmpty, "once")
        XCTAssertTrue(feed.turnEnded(turnID: "other", stopReason: "end_turn").units.isEmpty)
    }

    func testTheBackgroundHoldSaysTheLastSentenceAndGoesOn() {
        var feed = SpeechModeFeed()
        _ = feed.liveText(turnID: "a", text: "Started the build. Waiting for it", isStreaming: true, fromStart: true)
        XCTAssertEqual(feed.awaitingBackground(true).map(\.text), ["Waiting for it."])
        XCTAssertTrue(feed.awaitingBackground(false).isEmpty)
        let more = feed.liveText(turnID: "a", text: "Started the build. Waiting for it\n\nIt passed. ", isStreaming: true,
                                 fromStart: true)
        XCTAssertEqual(more.units.map(\.text), ["It passed."])
    }

    func testAMutedTurnIsFollowedButNotSaidUntilAMessageGoesIntoIt() {
        var feed = SpeechModeFeed()
        _ = feed.liveText(turnID: "a", text: "One. Two", isStreaming: true, fromStart: true)
        feed.muteLive()
        XCTAssertTrue(feed.liveIsMuted)
        let muted = feed.liveText(turnID: "a", text: "One. Two three.\n\n```\ncode. here", isStreaming: true,
                                  fromStart: true)
        XCTAssertTrue(muted.units.isEmpty)
        // A message went in: what is there stays unread, the answer is read,
        // and the code block opened while muted is still known to be code.
        feed.skipLive()
        XCTAssertFalse(feed.liveIsMuted)
        let answer = feed.liveText(turnID: "a", text: "One. Two three.\n\n```\ncode. here\n```\n\nYou asked, so: yes. ",
                                   isStreaming: true, fromStart: true)
        XCTAssertEqual(answer.units.map(\.text), ["You asked, so: yes."])
        XCTAssertTrue(feed.turnEnded(turnID: "a", stopReason: "end_turn").units.isEmpty)
    }

    func testAMutedTurnEndsSilently() {
        var feed = SpeechModeFeed()
        _ = feed.liveText(turnID: "a", text: "One. Two", isStreaming: true, fromStart: true)
        feed.muteLive()
        XCTAssertTrue(feed.turnEnded(turnID: "a", stopReason: "end_turn").units.isEmpty)
        let next = feed.liveText(turnID: "b", text: "Next reply. ", isStreaming: true, fromStart: true)
        XCTAssertEqual(next.units.map(\.text), ["Next reply."], "the next turn isn't muted")
    }

    func testARebuiltTextIsNotReadTwice() {
        var feed = SpeechModeFeed()
        var said = feed.liveText(turnID: "a", text: "One. Two. Thr", isStreaming: true, fromStart: true).units
        // A reconnect rebuilt the turn: the same text, then more.
        said += feed.liveText(turnID: "a", text: "One. Two. Three. Four. ", isStreaming: true, fromStart: true).units
        XCTAssertEqual(said.map(\.text), ["One.", "Two.", "Three.", "Four."])
    }

    func testBackgroundTurnsWrittenBeforeFollowingAreNotRead() {
        var feed = SpeechModeFeed()
        let cutoff = Date()
        let old = MessageTurn(id: "bg-old", role: .assistant, blocks: [.text("Old work done.")],
                              timestamp: cutoff.addingTimeInterval(-60))
        let fresh = MessageTurn(id: "bg-new", role: .assistant, blocks: [.text("The build passed.")],
                                timestamp: cutoff.addingTimeInterval(5))
        let user = MessageTurn(id: "u", role: .user, blocks: [.text("Hello there.")], timestamp: cutoff.addingTimeInterval(5))
        XCTAssertEqual(feed.backgroundTurns([old, fresh, user], heardBefore: cutoff).map(\.text), ["The build passed."])
        let grown = MessageTurn(id: "bg-old", role: .assistant, blocks: [.text("Old work done."), .text("And more.")],
                                timestamp: old.timestamp)
        XCTAssertEqual(feed.backgroundTurns([grown], heardBefore: cutoff).map(\.text), ["And more."])
        XCTAssertTrue(feed.backgroundTurns([fresh], heardBefore: cutoff).isEmpty, "said once")
    }
}

private extension SpeechModeFeed {
    /// The whole reply in one piece, ended.
    func reading(_ text: String) -> [SpeechUnit] {
        var feed = self
        var units = feed.liveText(turnID: "t", text: text, isStreaming: false, fromStart: true).units
        units += feed.turnEnded(turnID: "t", stopReason: "end_turn").units
        return units
    }
}

// MARK: - The rules

final class SpeechModeRulesTests: XCTestCase {
    func testArmedOnceTheScreenIsCurrentAndIdle() {
        var arming = SpeechModeArming()
        XCTAssertFalse(arming.armed)
        arming.observe(loaded: false, current: true, inFlight: false, serverRunning: false, suspended: false)
        XCTAssertFalse(arming.armed, "still loading")
        arming.observe(loaded: true, current: false, inFlight: false, serverRunning: false, suspended: false)
        XCTAssertFalse(arming.armed, "a saved copy while the server's is read")
        arming.observe(loaded: true, current: true, inFlight: false, serverRunning: true, suspended: false)
        XCTAssertFalse(arming.armed, "the server says a turn runs: it began before")
        arming.observe(loaded: true, current: true, inFlight: true, serverRunning: false, suspended: false)
        XCTAssertFalse(arming.armed)
        arming.observe(loaded: true, current: true, inFlight: false, serverRunning: false, suspended: false)
        XCTAssertTrue(arming.armed)
    }

    func testATurnThatEndsArmsIt() {
        var arming = SpeechModeArming()
        arming.turnEnded(inForeground: false)
        XCTAssertTrue(arming.armed)
    }

    func testAfterTheAppMayHaveBeenSuspendedItWaitsForTheNextRead() {
        var arming = SpeechModeArming()
        arming.observe(loaded: true, current: true, inFlight: false, serverRunning: false, suspended: false)
        arming.mayBeSuspended()
        XCTAssertFalse(arming.armed)
        arming.observe(loaded: true, current: true, inFlight: false, serverRunning: false, suspended: false)
        XCTAssertFalse(arming.armed, "the screen still shows what it had before")
        arming.turnEnded(inForeground: false)
        XCTAssertFalse(arming.armed, "a turn that ended unseen")
        arming.observe(loaded: true, current: false, inFlight: false, serverRunning: false, suspended: false)
        arming.observe(loaded: true, current: true, inFlight: false, serverRunning: false, suspended: false)
        XCTAssertTrue(arming.armed, "the server's copy was read again")
    }

    func testAPutAwayModelWaitsForTheNextRead() {
        var arming = SpeechModeArming()
        arming.observe(loaded: true, current: true, inFlight: false, serverRunning: false, suspended: false)
        arming.observe(loaded: true, current: true, inFlight: false, serverRunning: false, suspended: true)
        XCTAssertFalse(arming.armed)
        arming.observe(loaded: true, current: true, inFlight: false, serverRunning: false, suspended: false)
        XCTAssertFalse(arming.armed)
        arming.turnEnded(inForeground: true)
        XCTAssertTrue(arming.armed, "a turn seen to its end in front")
    }

    func testSendingArmsIt() {
        var arming = SpeechModeArming()
        arming.mayBeSuspended()
        arming.personSent()
        XCTAssertTrue(arming.armed)
    }

    func testTheSendDetector() {
        var detector = SpeechModeSendDetector()
        typealias Outgoing = SpeechModeSendDetector.Outgoing
        XCTAssertNil(detector.update(Outgoing(prompts: ["p0"], intoTurn: ["i0"], queued: ["q0"])), "the first look learns")
        XCTAssertNil(detector.update(Outgoing(prompts: ["p0"], intoTurn: ["i0"], queued: ["q0"])))
        XCTAssertEqual(detector.update(Outgoing(prompts: ["p0", "p1"], intoTurn: ["i0"], queued: ["q0"])), .prompt)
        XCTAssertEqual(detector.update(Outgoing(prompts: ["p1"], intoTurn: ["i0", "i1"], queued: ["q0"])), .intoTurn)
        XCTAssertEqual(detector.update(Outgoing(prompts: ["p1"], intoTurn: ["i1"], queued: ["q0", "q1"])), .queued)
        XCTAssertNil(detector.update(Outgoing(prompts: [], intoTurn: [], queued: [])), "going away is no send")
        detector.reset()
        XCTAssertNil(detector.update(Outgoing(prompts: ["p9"])), "after a reset the first look learns again")
    }

    func testWhenTheAudioIsHeld() {
        func holds(_ change: (inout SpeechModeKeepAlive) -> Void) -> Bool {
            var keepAlive = SpeechModeKeepAlive(enabled: true)
            change(&keepAlive)
            return keepAlive.holdsAudio
        }
        XCTAssertFalse(holds { _ in }, "nothing pending, nothing said")
        XCTAssertTrue(holds { $0.speaking = true })
        XCTAssertFalse(holds { $0.speaking = true; $0.enabled = false })
        XCTAssertFalse(holds { $0.speaking = true; $0.blocked = true })
        XCTAssertFalse(holds { $0.replyPending = true }, "in front, nothing before the first sentence")
        XCTAssertTrue(holds { $0.replyPending = true; $0.spokeThisTurn = true }, "in front, between sentences")
        XCTAssertTrue(holds { $0.replyPending = true; $0.inBackground = true }, "in the background, while it comes")
        XCTAssertFalse(holds { $0.inBackground = true }, "in the background with nothing pending: suspend")
        XCTAssertFalse(holds { $0.inBackground = true; $0.spokeThisTurn = true })
        XCTAssertFalse(holds { $0.replyPending = true; $0.inBackground = true; $0.blocked = true })
    }

    func testTheSwitchIsPerSessionOffByDefaultAndRemembered() throws {
        let suite = "speech-mode-prefs-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let server = UUID()
        let other = UUID()
        let prefs = SpeechModePrefs(defaults: defaults)
        XCTAssertFalse(prefs.isOn(server: server, conversation: 7))
        prefs.set(true, server: server, conversation: 7)
        XCTAssertTrue(prefs.isOn(server: server, conversation: 7))
        XCTAssertFalse(prefs.isOn(server: server, conversation: 8), "another session")
        XCTAssertFalse(prefs.isOn(server: other, conversation: 7), "the same id on another server")
        // Another launch reads the same.
        let again = SpeechModePrefs(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        XCTAssertTrue(again.isOn(server: server, conversation: 7))
        again.set(false, server: server, conversation: 7)
        XCTAssertFalse(prefs.isOn(server: server, conversation: 7))
        XCTAssertEqual(prefs.keys, [])
    }

    func testTheOldestSessionsAreForgottenPastTheLimit() throws {
        let suite = "speech-mode-prefs-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = SpeechModePrefs(defaults: defaults)
        let server = UUID()
        for id in 0...SpeechModePrefs.limit { prefs.set(true, server: server, conversation: id) }
        XCTAssertEqual(prefs.keys.count, SpeechModePrefs.limit)
        XCTAssertFalse(prefs.isOn(server: server, conversation: 0))
        XCTAssertTrue(prefs.isOn(server: server, conversation: SpeechModePrefs.limit))
    }
}

// MARK: - Fakes

@MainActor
final class SpeechModeFakeAudio: SpeechModeAudio {
    struct Queued {
        let samples: Int
        let onPlayed: @Sendable () -> Void
    }

    struct HoldFailure: LocalizedError {
        var errorDescription: String? { "A call or another app is using the audio (!pri)." }
    }

    var onEvent: ((SpeechModeAudioEvent) -> Void)?
    private(set) var isHolding = false
    private(set) var holdAttempts = 0
    private(set) var releases = 0
    private(set) var pauses = 0
    private(set) var resumes = 0
    private(set) var speechStops = 0
    private(set) var paused = false
    var failHold = false
    /// `resume()` builds the engine again (what was queued is gone).
    var resumeRestarts = false
    var queued: [Queued] = []

    func hold() throws {
        holdAttempts += 1
        if failHold { throw HoldFailure() }
        isHolding = true
    }

    func release() {
        releases += 1
        isHolding = false
        paused = false
        queued = []
    }

    func pause() {
        pauses += 1
        paused = true
    }

    func resume() throws -> Bool {
        resumes += 1
        paused = false
        if resumeRestarts { queued = [] }
        return resumeRestarts
    }

    func schedule(_ samples: [Float], sampleRate: Double, onPlayed: @escaping @Sendable () -> Void) {
        guard isHolding else { return }
        queued.append(Queued(samples: samples.count, onPlayed: onPlayed))
    }

    func stopSpeech() {
        speechStops += 1
        queued = []
    }

    /// The oldest queued chunk was heard.
    func playOne() {
        guard !paused, !queued.isEmpty else { return }
        queued.removeFirst().onPlayed()
    }

    func send(_ event: SpeechModeAudioEvent) {
        if event == .taken { isHolding = false }
        if event == .interrupted { queued = [] }
        onEvent?(event)
    }
}

@MainActor
final class SpeechModeFakeVoice: Synthesizer {
    struct Failure: LocalizedError {
        var errorDescription: String? { "The voice model didn't load" }
    }

    /// Every sentence handed to the voice, in order.
    private(set) var spoken: [String] = []
    var failing: Set<String> = []

    func synthesize(_ unit: SpeechUnit) -> AsyncThrowingStream<SpeechChunk, Error> {
        spoken.append(unit.text)
        let fails = failing.contains(unit.text)
        let samples = [Float](repeating: 0.2, count: max(441, unit.text.count * 441))
        return AsyncThrowingStream { continuation in
            if fails {
                continuation.finish(throwing: Failure())
            } else {
                continuation.yield(SpeechChunk(samples: samples, sampleRate: 44_100))
                continuation.finish()
            }
        }
    }
}

@MainActor
final class SpeechModeFakeHost: SpeechModeHost {
    private(set) var nowPlaying: [SpeechModeNowPlaying?] = []
    private(set) var remote: [Bool] = []
    private(set) var voiceKept: [Bool] = []
    private(set) var notices: [String] = []

    func showNowPlaying(_ nowPlaying: SpeechModeNowPlaying?) { self.nowPlaying.append(nowPlaying) }
    func takeRemoteCommands(_ take: Bool) { remote.append(take) }
    func keepVoiceLoaded(_ keep: Bool) { voiceKept.append(keep) }
    func notice(_ text: String) { notices.append(text) }
    func stateChanged() {}
}

/// A session as speech mode sees it: setting the observer replays the live
/// turn and the background hold, as the session screen's model does.
@MainActor
final class SpeechModeFakeSession: SpeechModeSource {
    private(set) var turn: String?
    private(set) var text = ""
    private(set) var streaming = false
    private(set) var awaiting = false

    weak var speechModeObserver: SessionTalkObserver? {
        didSet {
            guard speechModeObserver !== oldValue, let observer = speechModeObserver else { return }
            if let turn { observer.talkLiveText(turnID: turn, text: text, isStreaming: streaming) }
            observer.talkAwaitingBackground(awaiting)
        }
    }

    /// The live turn as it is before speech mode follows.
    func preset(turn: String, text: String, streaming: Bool) {
        self.turn = turn
        self.text = text
        self.streaming = streaming
    }

    /// More of `turn`'s reply (a new turn when the id changes).
    func say(_ more: String, turn: String = "t1") {
        if self.turn != turn {
            self.turn = turn
            text = ""
            awaiting = false
        }
        streaming = true
        text += more
        speechModeObserver?.talkLiveText(turnID: turn, text: text, isStreaming: true)
    }

    func end(_ reason: String? = "end_turn") {
        guard let turn else { return }
        streaming = false
        speechModeObserver?.talkLiveText(turnID: turn, text: text, isStreaming: false)
        speechModeObserver?.talkTurnEnded(turnID: turn, stopReason: reason)
    }

    func hold(_ awaiting: Bool) {
        self.awaiting = awaiting
        speechModeObserver?.talkAwaitingBackground(awaiting)
    }
}

// MARK: - The controller

@MainActor
final class SpeechModeControllerTests: XCTestCase {
    // A fresh set for every test (XCTest makes an instance per test).
    private lazy var audio = SpeechModeFakeAudio()
    private lazy var voice = SpeechModeFakeVoice()
    private lazy var host = SpeechModeFakeHost()
    private lazy var session = SpeechModeFakeSession()
    private lazy var controller = SpeechModeController(
        audio: audio, synthesizer: voice, host: host, timing: .init(releaseGrace: .zero, pauseLimit: .seconds(60)))

    private func settle() async {
        for _ in 0..<5 {
            for _ in 0..<20 { await Task.yield() }
            try? await Task.sleep(for: .milliseconds(1))
        }
    }

    /// Play everything queued, a chunk at a time.
    private func playAll() async {
        await settle()
        for _ in 0..<100 {
            guard !audio.queued.isEmpty, !audio.paused else { break }
            audio.playOne()
            await settle()
        }
    }

    /// Follow the session, its screen loaded, current and idle.
    private func followIdle() {
        controller.follow(session, title: "Fix the build")
        controller.observeScreen(loaded: true, current: true, inFlight: false, serverRunning: false, suspended: false)
    }

    func testHistoryAndAReplyAlreadyThereAreNotRead() async {
        session.preset(turn: "t1", text: "All done earlier. Half a sen", streaming: true)
        controller.follow(session, title: nil)
        await playAll()
        XCTAssertEqual(voice.spoken, [])
        XCTAssertFalse(audio.isHolding, "nothing to say, in front: nothing held")
        session.say("tence. Then this. ")
        session.end()
        await playAll()
        XCTAssertEqual(voice.spoken, ["Then this."])
    }

    func testAReplyThatFinishedBeforeSwitchingOnIsNotRead() async {
        session.preset(turn: "t1", text: "Finished reply. With two sentences.", streaming: false)
        followIdle()
        await playAll()
        XCTAssertEqual(voice.spoken, [])
    }

    func testANewReplyIsReadSentenceBySentenceAsItStreams() async {
        followIdle()
        session.say("First sentence. Sec")
        await settle()
        XCTAssertEqual(voice.spoken, ["First sentence."])
        XCTAssertTrue(audio.isHolding)
        XCTAssertEqual(host.remote, [true])
        XCTAssertEqual(host.nowPlaying.last, SpeechModeNowPlaying(title: "Fix the build", playing: true))
        session.say("ond sentence. Third")
        await playAll()
        XCTAssertEqual(voice.spoken, ["First sentence.", "Second sentence."])
        XCTAssertTrue(audio.isHolding, "between sentences of a running turn the audio stays")
        session.end()
        await playAll()
        XCTAssertEqual(voice.spoken, ["First sentence.", "Second sentence.", "Third."])
        await settle()
        XCTAssertFalse(audio.isHolding, "the turn ended and everything was said: let go")
        XCTAssertEqual(host.remote, [true, false])
        XCTAssertEqual(host.nowPlaying.last, .some(nil))
        XCTAssertEqual(host.voiceKept, [true, false])
    }

    func testATurnThatStartedBeforeTheScreenWasCurrentStartsAtItsNextSentence() async {
        controller.follow(session, title: nil)
        controller.observeScreen(loaded: true, current: true, inFlight: false, serverRunning: true, suspended: false)
        session.say("Started earlier. Midway thr")
        session.say("ough it. Now new. ")
        session.end()
        await playAll()
        XCTAssertEqual(voice.spoken, ["Now new."])
        // The turn ended: the next one is read whole.
        session.say("Next reply. ", turn: "t2")
        session.end()
        await playAll()
        XCTAssertEqual(voice.spoken, ["Now new.", "Next reply."])
    }

    func testAReplyThatGoesOnAfterAToolStaysInOneQueue() async {
        followIdle()
        session.say("Looking now.")
        session.say("\n\n")
        await settle()
        session.say("Found it. ")
        session.end()
        await playAll()
        XCTAssertEqual(voice.spoken, ["Looking now.", "Found it."])
        XCTAssertEqual(audio.holdAttempts, 1, "one hold for the whole reply")
    }

    func testSwitchingOffStopsAtOnce() async {
        followIdle()
        session.say("One sentence. Another sentence. And more")
        await settle()
        XCTAssertTrue(controller.isSpeaking)
        controller.stopFollowing()
        XCTAssertFalse(controller.isSpeaking)
        XCTAssertTrue(audio.queued.isEmpty)
        XCTAssertFalse(audio.isHolding)
        XCTAssertNil(session.speechModeObserver)
        session.say(" still coming. ")
        await playAll()
        XCTAssertFalse(voice.spoken.contains("And more still coming."))
    }

    func testSendingStopsTheSpeech() async {
        followIdle()
        session.say("A long answer. With many sentences. ")
        await settle()
        XCTAssertTrue(controller.isSpeaking)
        let stops = audio.speechStops
        controller.personSent(.prompt)
        XCTAssertGreaterThan(audio.speechStops, stops)
        XCTAssertFalse(controller.isSpeaking)
        XCTAssertTrue(audio.queued.isEmpty)
    }

    func testTheReplyToASendIsReadWhole() async {
        // The screen never looked current and idle (a turn ran when it opened).
        controller.follow(session, title: nil)
        controller.observeScreen(loaded: true, current: true, inFlight: false, serverRunning: true, suspended: false)
        XCTAssertFalse(controller.readsNewTurnsFromStart)
        controller.personSent(.prompt)
        XCTAssertTrue(controller.readsNewTurnsFromStart)
        session.say("Here is the answer. And the rest", turn: "t2")
        session.end()
        await playAll()
        XCTAssertEqual(voice.spoken, ["Here is the answer.", "And the rest."])
    }

    func testAMessageIntoTheTurnStopsAndItsAnswerIsRead() async {
        followIdle()
        session.say("Working on it. Still going")
        await settle()
        controller.personSent(.intoTurn)
        XCTAssertFalse(controller.isSpeaking)
        session.say(" on.\n\nGot your note. ")
        session.end()
        await playAll()
        XCTAssertEqual(voice.spoken.last, "Got your note.")
        XCTAssertFalse(voice.spoken.contains("Still going on."))
    }

    func testAQueuedMessageLeavesTheRestOfTheReplyUnread() async {
        followIdle()
        session.say("First part. ")
        await settle()
        controller.personSent(.queued)
        session.say("Second part. Third part. ")
        session.end()
        await playAll()
        XCTAssertEqual(voice.spoken, ["First part."])
        // The queued message goes out as the next turn, which is read.
        session.say("Answer to the queued one. ", turn: "t2")
        session.end()
        await playAll()
        XCTAssertEqual(voice.spoken, ["First part.", "Answer to the queued one."])
    }

    func testStoppingTheTurnStopsTheSpeech() async {
        followIdle()
        session.say("One. Two. Three. ")
        await settle()
        XCTAssertTrue(controller.isSpeaking)
        session.end("cancelled")
        XCTAssertFalse(controller.isSpeaking)
        await settle()
        XCTAssertFalse(audio.isHolding)
    }

    func testTalkTakingTheAudioStopsAndLetsGoFirst() async {
        followIdle()
        session.say("One sentence. Two sentences. ")
        await settle()
        controller.setBlocked(.talk, true)
        XCTAssertFalse(controller.isSpeaking)
        XCTAssertFalse(audio.isHolding, "let go before Talk takes the session")
        session.say("Said while Talk runs. ")
        await playAll()
        XCTAssertFalse(voice.spoken.contains("Said while Talk runs."))
        controller.setBlocked(.talk, false)
        session.say("After Talk. ")
        session.end()
        await playAll()
        XCTAssertEqual(voice.spoken.last, "After Talk.")
    }

    func testDictationStopsTheSpeech() async {
        followIdle()
        session.say("One sentence. Two sentences. ")
        await settle()
        controller.setBlocked(.dictation, true)
        XCTAssertFalse(controller.isSpeaking)
        XCTAssertFalse(audio.isHolding)
    }

    func testAnotherUseTakingTheSessionStopsUntilTheNextTurn() async {
        followIdle()
        session.say("One sentence. ")
        await settle()
        audio.send(.taken)
        XCTAssertFalse(controller.isSpeaking)
        session.say("More of the same turn. ")
        await playAll()
        XCTAssertFalse(voice.spoken.contains("More of the same turn."), "not taken back from whoever has it")
        session.end()
        session.say("A new turn. ", turn: "t2")
        session.end()
        await playAll()
        XCTAssertEqual(voice.spoken.last, "A new turn.")
    }

    func testInTheBackgroundAPendingReplyKeepsTheAppRunning() async {
        followIdle()
        session.say("Thinking")
        await settle()
        XCTAssertFalse(audio.isHolding, "in front, nothing is held before the first sentence")
        controller.setAppPhase(.inactive)
        XCTAssertTrue(audio.isHolding, "leaving the front with a reply on its way: held")
        controller.setAppPhase(.background)
        XCTAssertTrue(audio.isHolding)
        XCTAssertEqual(audio.holdAttempts, 1)
        session.say(" about it. Done")
        await playAll()
        XCTAssertEqual(voice.spoken, ["Thinking about it."])
        XCTAssertTrue(audio.isHolding, "still on its way")
        session.end()
        await playAll()
        await settle()
        XCTAssertEqual(voice.spoken, ["Thinking about it.", "Done."])
        XCTAssertFalse(audio.isHolding, "nothing pending: let go so the app can suspend")
        XCTAssertFalse(controller.readsNewTurnsFromStart, "what comes while suspended isn't read from its start")
    }

    func testLockingRightAfterSendingKeepsTheAppRunningForTheReply() async {
        followIdle()
        controller.personSent(.prompt)
        XCTAssertFalse(audio.isHolding, "in front, nothing yet")
        controller.setAppPhase(.inactive)
        XCTAssertTrue(audio.isHolding, "the reply hasn't said a word, but it is on its way")
        controller.setAppPhase(.background)
        session.say("Here you go. ", turn: "t2")
        session.end()
        await playAll()
        await settle()
        XCTAssertEqual(voice.spoken, ["Here you go."])
        XCTAssertFalse(audio.isHolding)
    }

    func testATurnTheScreenShowsStartingIsAwaitedToo() async {
        followIdle()
        controller.observeScreen(loaded: true, current: true, inFlight: true, serverRunning: false, suspended: false)
        controller.setAppPhase(.background)
        XCTAssertTrue(audio.isHolding)
        controller.observeScreen(loaded: true, current: true, inFlight: false, serverRunning: false, suspended: false)
        await settle()
        XCTAssertFalse(audio.isHolding, "it didn't start after all")
    }

    func testAReplyThatNeverStartsStopsBeingAwaited() async {
        let controller = SpeechModeController(
            audio: audio, synthesizer: voice, host: host,
            timing: .init(releaseGrace: .zero, pauseLimit: .seconds(60), replyWait: .milliseconds(20)))
        controller.follow(session, title: nil)
        controller.personSent(.prompt)
        controller.setAppPhase(.background)
        XCTAssertTrue(audio.isHolding)
        try? await Task.sleep(for: .milliseconds(80))
        await settle()
        XCTAssertFalse(audio.isHolding, "not kept awake for a reply that never came")
        controller.stopFollowing()
    }

    func testInTheBackgroundNothingIsHeldWhenNothingIsPending() async {
        followIdle()
        controller.setAppPhase(.inactive)
        controller.setAppPhase(.background)
        XCTAssertFalse(audio.isHolding)
        XCTAssertEqual(audio.holdAttempts, 0)
    }

    func testTheBackgroundHoldIsNotAPendingReply() async {
        followIdle()
        session.say("Started the job. ")
        session.hold(true)
        await playAll()
        await settle()
        XCTAssertFalse(audio.isHolding, "the agent answered; only background work is left")
        controller.setAppPhase(.background)
        XCTAssertFalse(audio.isHolding)
    }

    func testTheLockScreen() async {
        followIdle()
        session.say("One. Two. Three. Four. ")
        await settle()
        controller.pause()
        XCTAssertEqual(audio.pauses, 1)
        XCTAssertTrue(controller.isPaused)
        XCTAssertEqual(host.nowPlaying.last, SpeechModeNowPlaying(title: "Fix the build", playing: false))
        controller.resume()
        XCTAssertEqual(audio.resumes, 1)
        XCTAssertEqual(host.nowPlaying.last, SpeechModeNowPlaying(title: "Fix the build", playing: true))
        controller.togglePause()
        XCTAssertTrue(controller.isPaused)
        controller.togglePause()
        XCTAssertFalse(controller.isPaused)
        // Next: on to the next sentence.
        await settle()
        controller.skip()
        await settle()
        audio.playOne()
        await settle()
        controller.previous()
        await settle()
        XCTAssertFalse(audio.queued.isEmpty, "the sentence is queued again from its start")
        // Stop: the rest of this reply isn't read.
        controller.stopReply()
        session.say("Five. ")
        session.end()
        await playAll()
        XCTAssertFalse(voice.spoken.contains("Five."))
        session.say("Next reply. ", turn: "t2")
        session.end()
        await playAll()
        XCTAssertEqual(voice.spoken.last, "Next reply.")
    }

    func testAnInterruptionPausesAndGoesOnWhenIOSSaysSo() async {
        followIdle()
        session.say("One sentence here. Two sentences here. ")
        await settle()
        audio.send(.interrupted)
        XCTAssertTrue(controller.isInterrupted)
        XCTAssertEqual(host.nowPlaying.last, SpeechModeNowPlaying(title: "Fix the build", playing: false))
        XCTAssertTrue(audio.isHolding, "the session comes back after the call")
        audio.resumeRestarts = true
        audio.send(.interruptionEnded(shouldResume: true))
        XCTAssertFalse(controller.isInterrupted)
        XCTAssertEqual(audio.resumes, 1)
        await settle()
        XCTAssertFalse(audio.queued.isEmpty, "the sentence that was playing is said again")
        session.end()
        await playAll()
        XCTAssertEqual(voice.spoken, ["One sentence here.", "Two sentences here."])
    }

    func testAnInterruptionThatDoesntSayResumeWaitsForPlay() async {
        followIdle()
        session.say("One sentence here. Two sentences here. ")
        await settle()
        audio.send(.interrupted)
        audio.send(.interruptionEnded(shouldResume: false))
        XCTAssertTrue(controller.isPaused)
        XCTAssertEqual(audio.resumes, 0)
        audio.resumeRestarts = true
        controller.resume()
        XCTAssertEqual(audio.resumes, 1)
        XCTAssertFalse(controller.isPaused)
        XCTAssertFalse(controller.isInterrupted)
    }

    func testHeadphonesOutPause() async {
        followIdle()
        session.say("One sentence here. Two sentences here. ")
        await settle()
        audio.send(.routeLost)
        XCTAssertTrue(controller.isPaused)
    }

    func testAVoiceFailureIsSaidOnceAndTheSessionGoesOn() async {
        followIdle()
        voice.failing = ["Broken one.", "Broken two."]
        session.say("Broken one. Broken two. Fine three. ")
        session.end()
        await playAll()
        XCTAssertEqual(host.notices.count, 1, "\(host.notices)")
        XCTAssertTrue(host.notices[0].hasPrefix("Speech mode couldn’t read part of the reply"), host.notices[0])
        XCTAssertEqual(voice.spoken, ["Broken one.", "Broken two.", "Fine three."])
    }

    func testAudioThatWontStartIsSaidOnceAndNotRetriedForEveryPiece() async {
        audio.failHold = true
        followIdle()
        session.say("One. ")
        session.say("Two. ")
        session.say("Three. ")
        await settle()
        XCTAssertEqual(audio.holdAttempts, 1)
        XCTAssertEqual(host.notices.count, 1)
        XCTAssertTrue(host.notices[0].contains("a call or another app is using the audio"), host.notices[0])
        // A new turn tries again.
        audio.failHold = false
        session.end()
        session.say("Next. ", turn: "t2")
        await settle()
        XCTAssertTrue(audio.isHolding)
    }

    func testBackgroundTurnsAreReadOnceFollowing() async {
        followIdle()
        let now = Date()
        let old = MessageTurn(id: "bg-0", role: .assistant, blocks: [.text("Before following.")],
                              timestamp: now.addingTimeInterval(-600))
        let fresh = MessageTurn(id: "bg-1", role: .assistant, blocks: [.text("The tests passed.")],
                                timestamp: now.addingTimeInterval(1))
        controller.talkBackgroundTurns([old, fresh])
        await playAll()
        XCTAssertEqual(voice.spoken, ["The tests passed."])
    }

    func testTheVoiceIsKeptWhileAReplyIsOnItsWay() async {
        followIdle()
        session.say("Thinking")
        await settle()
        XCTAssertEqual(host.voiceKept, [true], "loaded while the agent works")
        session.end()
        await playAll()
        await settle()
        XCTAssertEqual(host.voiceKept, [true, false])
    }
}
