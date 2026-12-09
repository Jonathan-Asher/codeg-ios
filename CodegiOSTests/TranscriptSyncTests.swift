import XCTest
@testable import Codeg

// MARK: - A transcript server with the turn-window protocol

/// Plays a codeg server's `get_folder_conversation` (with `tailTurns` /
/// `fromIndex`) and `get_folder_conversation_turns` over a synthetic
/// transcript, on a ``MockCodegServer``. Its fingerprint is a separate,
/// byte-by-byte implementation of the server's (`prefix_fingerprint`), so
/// the app's own is checked against it rather than against itself.
final class WindowedTranscriptServer: @unchecked Sendable {
    struct Turn {
        var id: String
        var role: String
        var timestamp: String
        var text: String
    }

    private let lock = NSLock()
    private var _turns: [Turn]
    /// Answer as a server without windows (the whole transcript, no window fields).
    var legacy = false
    /// Pretend the server is behind: answer as if only this many turns existed.
    var visibleCount: Int?
    /// The conversation's status (`in_progress` while a turn runs).
    var status = "pending_review"

    var turns: [Turn] {
        get { lock.withLock { _turns } }
        set { lock.withLock { _turns = newValue } }
    }

    init(count: Int, start: Int64 = 1_791_129_600_000) {
        _turns = (0..<count).map { WindowedTranscriptServer.makeTurn(index: $0, start: start) }
    }

    static func makeTurn(index: Int, start: Int64 = 1_791_129_600_000) -> Turn {
        // A user prompt every fifth turn, replies between.
        let role = index % 5 == 0 ? "user" : "assistant"
        let millis = start + Int64(index) * 1_000 + Int64(index % 7) * 13
        return Turn(id: "turn-\(index)", role: role, timestamp: TranscriptTime.string(millis: millis),
                    text: "\(role) message \(index)")
    }

    func append(_ count: Int) {
        lock.withLock {
            let base = _turns.count
            _turns += (0..<count).map { WindowedTranscriptServer.makeTurn(index: base + $0) }
        }
    }

    /// Turns written now: a minute after the last one there, a second apart.
    func write(_ added: [(role: String, text: String)]) {
        lock.withLock {
            let base = (_turns.last.flatMap { TranscriptTime.millis($0.timestamp) } ?? 1_791_129_600_000) + 60_000
            for (offset, turn) in added.enumerated() {
                let millis = base + Int64(offset) * 1_000
                _turns.append(Turn(id: "turn-\(_turns.count)", role: turn.role,
                                   timestamp: TranscriptTime.string(millis: millis), text: turn.text))
            }
        }
    }

    /// The prompt at `index` edited in place, as codeg does where the agent
    /// rewinds its session: it and every turn after it give way to the
    /// edited prompt and its replies, written now.
    func rewind(at index: Int, prompt: String, replies: [String]) {
        lock.withLock { _turns.removeSubrange(index...) }
        var added: [(role: String, text: String)] = [(role: "user", text: prompt)]
        added += replies.map { (role: "assistant", text: $0) }
        write(added)
    }

    /// Weakly: a request can reach the server after the test let this go
    /// (an app of the last test, still loading as it goes), and answers "null".
    func install(on server: MockCodegServer, conversationID: Int = Fixtures.conversationID) {
        server.on("get_folder_conversation") { [weak self] call in
            .body(self?.detail(call.body, id: conversationID) ?? "null")
        }
        server.on("get_folder_conversation_turns") { [weak self] call in .body(self?.page(call.body) ?? "null") }
    }

    // MARK: Responses

    private var served: [Turn] {
        let all = turns
        guard let visibleCount else { return all }
        return Array(all.prefix(visibleCount))
    }

    func detail(_ body: [String: Any], id: Int) -> String {
        let all = served
        let summary = """
        {"id": \(id), "folder_id": 1, "title": "Long session", "agent_type": "claude_code",
         "status": "\(status)", "external_id": "ext-\(id)", "message_count": \(all.count),
         "created_at": "2026-10-04T16:00:00Z", "updated_at": "2026-10-04T18:00:00Z", "turn_state": null}
        """
        if legacy {
            return #"{"summary": \#(summary), "turns": [\#(json(all[...]))], "session_stats": null}"#
        }
        let start: Int
        if let tail = body["tailTurns"] as? Int {
            start = alignBack(all, max(0, all.count - tail))
        } else if let from = body["fromIndex"] as? Int {
            start = min(from, all.count)
        } else {
            return #"{"summary": \#(summary), "turns": [\#(json(all[...]))], "session_stats": null}"#
        }
        return """
        {"summary": \(summary), "turns": [\(json(all[start...]))], "session_stats": null,
         "turns_offset": \(start), "turns_total": \(all.count), "prefix_hash": "\(Self.fingerprint(all[..<start]))"}
        """
    }

    func page(_ body: [String: Any]) -> String {
        let all = served
        let before = body["beforeIndex"] as? Int ?? 0
        let limit = body["limit"] as? Int ?? 150
        let end = min(before, all.count)
        let start = alignBack(all, max(0, end - limit))
        return """
        {"turns": [\(json(all[start..<end]))], "turns_offset": \(start), "turns_total": \(all.count),
         "assistant_turns_before_offset": 0, "prefix_hash": "\(Self.fingerprint(all[..<start]))",
         "prefix_hash_before_index": "\(Self.fingerprint(all[..<end]))"}
        """
    }

    private func alignBack(_ all: [Turn], _ start: Int) -> Int {
        var i = start
        while i > 0, i < all.count, all[i].role != "user" { i -= 1 }
        return i
    }

    private func json(_ turns: ArraySlice<Turn>) -> String {
        turns.map { t in
            #"{"id": "\#(t.id)", "role": "\#(t.role)", "blocks": [{"type": "text", "text": "\#(t.text)"}], "timestamp": "\#(t.timestamp)"}"#
        }.joined(separator: ", ")
    }

    /// The server's fingerprint, written out byte by byte.
    static func fingerprint(_ turns: ArraySlice<Turn>) -> String {
        var bytes: [UInt8] = []
        for turn in turns {
            bytes.append(turn.role == "user" ? 0 : turn.role == "assistant" ? 1 : 2)
            let millis = UInt64(bitPattern: TranscriptTime.millis(turn.timestamp)!)
            for shift in stride(from: 0, to: 64, by: 8) { bytes.append(UInt8((millis >> UInt64(shift)) & 0xff)) }
        }
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in bytes {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        let hex = String(hash, radix: 16)
        return String(repeating: "0", count: 16 - hex.count) + hex
    }
}

// MARK: - Times and fingerprints

final class TranscriptTimeTests: XCTestCase {
    func testReadsTheServersTimestampsToTheMillisecond() {
        XCTAssertEqual(TranscriptTime.millis("2026-10-04T16:00:00Z"), 1_791_129_600_000)
        XCTAssertEqual(TranscriptTime.millis("2026-10-04T16:00:05.25Z"), 1_791_129_605_250)
        XCTAssertEqual(TranscriptTime.millis("2026-10-04T16:00:09.999Z"), 1_791_129_609_999)
        // chrono cuts the fraction to milliseconds; it never rounds.
        XCTAssertEqual(TranscriptTime.millis("2026-10-09T11:41:43.178776Z"), 1_791_546_103_178)
        XCTAssertEqual(TranscriptTime.millis("2026-10-09T11:41:43.178999999Z"), 1_791_546_103_178)
        // An offset is the same instant.
        XCTAssertEqual(TranscriptTime.millis("2026-10-04T19:00:00.500+03:00"), 1_791_129_600_500)
        XCTAssertEqual(TranscriptTime.millis("1969-12-31T23:59:59.500Z"), -500)
    }

    func testRejectsWhatIsNotRFC3339() {
        for text in ["", "2026-10-04", "2026-10-04T16:00:00", "2026-13-04T16:00:00Z", "2026-10-04T16:00:00.Z",
                     "2026-10-04T16:00:00Zjunk", "yesterday"] {
            XCTAssertNil(TranscriptTime.millis(text), text)
        }
    }

    func testWritesMillisecondsThatReadBackTheSame() {
        for millis: Int64 in [0, 1_791_129_609_999, 1_791_546_103_178, -500, 951_782_400_123] {
            XCTAssertEqual(TranscriptTime.millis(TranscriptTime.string(millis: millis)), millis)
        }
        XCTAssertEqual(TranscriptTime.string(millis: 1_791_129_605_250), "2026-10-04T16:00:05.250Z")
    }

    func testATranscriptTurnKeepsTheServersMilliseconds() throws {
        let json = #"{"id": "turn-0", "role": "user", "blocks": [], "timestamp": "2026-10-09T11:41:43.178776Z"}"#
        let turn = try CodegJSON.decoder.decode(MessageTurn.self, from: Data(json.utf8))
        XCTAssertEqual(turn.serverMillis, 1_791_546_103_178)
        XCTAssertEqual(turn.timestamp.timeIntervalSince1970, 1_791_546_103.178, accuracy: 0.0005)
    }
}

final class TranscriptFingerprintTests: XCTestCase {
    private func turn(_ role: TurnRole, _ text: String) -> MessageTurn {
        let millis = TranscriptTime.millis(text)!
        return MessageTurn(id: text, role: role, blocks: [], timestamp: Date(), serverMillis: millis)
    }

    /// Values computed by the server's algorithm outside the app.
    func testMatchesTheServersFingerprint() {
        let turns = [
            turn(.user, "2026-10-04T16:00:00.000Z"),
            turn(.assistant, "2026-10-04T16:00:05.250Z"),
            turn(.assistant, "2026-10-04T16:00:09.999Z"),
            turn(.user, "2026-10-04T16:01:00Z"),
        ]
        XCTAssertEqual(TranscriptFingerprint.extend(TranscriptFingerprint.empty, over: []), "cbf29ce484222325")
        XCTAssertEqual(TranscriptFingerprint.extend(TranscriptFingerprint.empty, over: turns[..<2]), "0de3836406d7e602")
        XCTAssertEqual(TranscriptFingerprint.extend(TranscriptFingerprint.empty, over: turns), "291bd7cb11685eb0")
        // Chained: extending the fingerprint of the first two by the rest.
        XCTAssertEqual(TranscriptFingerprint.extend("0de3836406d7e602", over: turns[2...]), "291bd7cb11685eb0")
    }

    func testAPhoneMadeTurnHasNoFingerprint() {
        let local = MessageTurn(id: "pending", role: .user, blocks: [], timestamp: Date())
        XCTAssertNil(TranscriptFingerprint.extend(TranscriptFingerprint.empty, over: [local]))
        XCTAssertNil(TranscriptFingerprint.extend("not-hex", over: []))
    }
}

// MARK: - Window requests and merges

final class TranscriptSyncPlanTests: XCTestCase {
    private func window(offset: Int, count: Int, prefixHash: String?) -> TranscriptWindow {
        let turns = (offset..<(offset + count)).map { index -> MessageTurn in
            let millis = 1_791_129_600_000 + Int64(index) * 1000
            return MessageTurn(id: "turn-\(index)", role: index % 5 == 0 ? .user : .assistant, blocks: [],
                               timestamp: Date(), serverMillis: millis)
        }
        return TranscriptWindow(offset: offset, prefixHash: prefixHash, total: offset + count, turns: turns)
    }

    func testNothingHeldAsksForTheTail() {
        XCTAssertEqual(TranscriptSync.request(for: nil, overlap: 8), .tail(TranscriptSync.tailTurns))
    }

    func testAHeldWindowAsksOnlyForItsLastTurns() {
        let held = window(offset: 100, count: 50, prefixHash: "0123456789abcdef")
        guard case .from(let index, let expected) = TranscriptSync.request(for: held, overlap: 8) else {
            return XCTFail("expected a fromIndex request")
        }
        XCTAssertEqual(index, 142)
        XCTAssertEqual(expected, TranscriptFingerprint.extend("0123456789abcdef", over: held.turns[..<42]))
        // An overlap wider than the window starts at the window.
        guard case .from(let start, let hash) = TranscriptSync.request(for: held, overlap: 500) else {
            return XCTFail("expected a fromIndex request")
        }
        XCTAssertEqual(start, 100)
        XCTAssertEqual(hash, "0123456789abcdef")
    }

    func testAPhoneMadeTurnAtTheEndIsFetchedAgain() {
        var held = window(offset: 0, count: 10, prefixHash: TranscriptFingerprint.empty)
        held.turns.append(MessageTurn(id: "local", role: .assistant, blocks: [.text("kept")], timestamp: Date()))
        guard case .from(let index, _) = TranscriptSync.request(for: held, overlap: 2) else {
            return XCTFail("expected a fromIndex request")
        }
        XCTAssertEqual(index, 8, "counted back from the server's turns, not the phone's")
    }

    func testAJoiningResponseIsMerged() throws {
        let held = window(offset: 10, count: 20, prefixHash: "00000000000000aa")
        let request = TranscriptSync.request(for: held, overlap: 5)
        guard case .from(let index, let expected) = request else { return XCTFail() }
        var response = try detail(turns: Array(held.turns[(index - 10)...]) + [extraTurn(30), extraTurn(31)])
        response.turnsOffset = index
        response.turnsTotal = 32
        response.prefixHash = expected
        let outcome = try XCTUnwrap(TranscriptSync.merge(held: held, request: request, response: response))
        XCTAssertTrue(outcome.continuesHeld)
        XCTAssertEqual(outcome.window.offset, 10)
        XCTAssertEqual(outcome.window.end, 32)
        XCTAssertEqual(outcome.window.prefixHash, "00000000000000aa")
        XCTAssertEqual(outcome.detail.turns.count, 22)
    }

    func testARewrittenPrefixDoesNotJoin() throws {
        let held = window(offset: 0, count: 20, prefixHash: TranscriptFingerprint.empty)
        let request = TranscriptSync.request(for: held, overlap: 5)
        var response = try detail(turns: [extraTurn(15)])
        response.turnsOffset = 15
        response.turnsTotal = 16
        response.prefixHash = "ffffffffffffffff"
        XCTAssertNil(TranscriptSync.merge(held: held, request: request, response: response))
    }

    func testAnOlderServersWholeTranscriptIsTakenAsIs() throws {
        let held = window(offset: 0, count: 3, prefixHash: nil)
        let response = try detail(turns: (0..<5).map(extraTurn))
        let outcome = try XCTUnwrap(TranscriptSync.merge(held: held, request: .from(index: 0, expected: "x"),
                                                         response: response))
        XCTAssertFalse(outcome.continuesHeld)
        XCTAssertEqual(outcome.window.offset, 0)
        XCTAssertNil(outcome.window.prefixHash)
        XCTAssertEqual(outcome.window.turns.count, 5)
    }

    func testAnOlderPageJoinsOnlyTheWindowItWasAskedFor() throws {
        let held = window(offset: 40, count: 10, prefixHash: "00000000000000bb")
        let pageJSON = """
        {"turns": [], "turns_offset": 40, "turns_total": 50, "assistant_turns_before_offset": 0,
         "prefix_hash": "00000000000000cc", "prefix_hash_before_index": "00000000000000bb"}
        """
        var page = try CodegJSON.decoder.decode(ConversationTurnsPage.self, from: Data(pageJSON.utf8))
        XCTAssertNotNil(TranscriptSync.prepend(page: page, to: held))
        let otherJSON = pageJSON.replacingOccurrences(of: "\"prefix_hash_before_index\": \"00000000000000bb\"",
                                                      with: "\"prefix_hash_before_index\": \"00000000000000dd\"")
        page = try CodegJSON.decoder.decode(ConversationTurnsPage.self, from: Data(otherJSON.utf8))
        XCTAssertNil(TranscriptSync.prepend(page: page, to: held), "the history before the window changed")
    }

    // MARK: A shorter read: stale, or a history rewound by an edit

    /// A transcript of `count` turns, a prompt every fifth, a second apart.
    private func history(_ count: Int) -> [MessageTurn] {
        window(offset: 0, count: count, prefixHash: TranscriptFingerprint.empty).turns
    }

    /// `all[offset ..< end]` as the server sends it, with the fingerprint of
    /// the turns before it.
    private func slice(_ all: [MessageTurn], _ range: Range<Int>) -> TranscriptWindow {
        let before = TranscriptFingerprint.extend(TranscriptFingerprint.empty, over: all[..<range.lowerBound])
        return TranscriptWindow(offset: range.lowerBound, prefixHash: before, total: all.count,
                                turns: Array(all[range]))
    }

    /// `all` with the prompt at `index` edited in place: it and every turn
    /// after it replaced by the edited prompt and a reply, written an hour on.
    private func edited(_ all: [MessageTurn], at index: Int) -> [MessageTurn] {
        let later = 1_791_129_600_000 + 3_600_000 + Int64(all.count) * 1000
        return Array(all[..<index]) + [
            MessageTurn(id: "turn-\(index)", role: .user, blocks: [.text("edited")], timestamp: Date(),
                        serverMillis: later),
            MessageTurn(id: "turn-\(index + 1)", role: .assistant, blocks: [.text("reply")], timestamp: Date(),
                        serverMillis: later + 1000),
        ]
    }

    func testALaterOrALateCopyOfTheSameHistoryRewritesNothing() {
        let all = history(200)
        let held = slice(all, 80..<200)
        XCTAssertNil(TranscriptSync.rewrite(of: held, by: slice(all, 80..<195)), "a late copy, shorter")
        XCTAssertNil(TranscriptSync.rewrite(of: held, by: slice(all, 70..<190)), "a late fresh tail")
        XCTAssertNil(TranscriptSync.rewrite(of: held, by: slice(history(203), 80..<203)), "a later copy")
        XCTAssertNil(TranscriptSync.rewrite(of: held, by: slice(history(400), 280..<400)), "a tail past the held turns")
    }

    func testAMessageEditedInPlaceRewritesFromWhereItWas() {
        let all = history(200)
        let held = slice(all, 80..<200)
        XCTAssertEqual(TranscriptSync.rewrite(of: held, by: slice(edited(all, at: 195), 80..<197)), 195,
                       "the continuation of the held window, shorter")
        XCTAssertEqual(TranscriptSync.rewrite(of: held, by: slice(edited(all, at: 100), 0..<102)), 100,
                       "a fresh tail: the edit inside the held turns")
        XCTAssertEqual(TranscriptSync.rewrite(of: held, by: slice(edited(all, at: 60), 60..<62)), 62,
                       "the edit before the held window, which the read no longer reaches")
        var compacted = all
        compacted.remove(at: 40)
        XCTAssertEqual(TranscriptSync.rewrite(of: held, by: slice(compacted, 90..<199)), 90,
                       "a turn before both windows is gone: their fingerprints part")
    }

    func testATurnOnlyThePhoneHasIsNoRewrite() {
        let all = history(200)
        var held = slice(all, 80..<200)
        held.turns.append(MessageTurn(id: "local", role: .assistant, blocks: [.text("kept")], timestamp: Date()))
        XCTAssertNil(TranscriptSync.rewrite(of: held, by: slice(all, 80..<200)))
        XCTAssertNil(TranscriptSync.rewrite(of: held, by: slice(history(202), 80..<202)), "the server's copy of it")
    }

    func testARewriteAddsNewerTurnsOnlyWhenItEndsWithOne() throws {
        let all = history(200)
        let held = slice(all, 80..<200)
        let rewound = try TranscriptSync.compared(outcome(slice(edited(all, at: 195), 80..<197), continuing: true),
                                              with: held)
        XCTAssertEqual(rewound.rewrittenFrom, 195)
        XCTAssertTrue(rewound.rewriteAddsNewer, "the edited prompt's reply is newer than every held turn")
        XCTAssertTrue(rewound.advances(past: 200))

        // A turn taken out in the middle: rewritten, but nothing newer.
        var trimmed = all
        trimmed.remove(at: 150)
        let older = try TranscriptSync.compared(outcome(slice(trimmed, 80..<199), continuing: true), with: held)
        XCTAssertEqual(older.rewrittenFrom, 150)
        XCTAssertFalse(older.rewriteAddsNewer)
        XCTAssertFalse(older.advances(past: 200))

        let stale = try TranscriptSync.compared(outcome(slice(all, 80..<195), continuing: true), with: held)
        XCTAssertNil(stale.rewrittenFrom)
        XCTAssertFalse(stale.advances(past: 200))
    }

    func testOnlyARewriteOrAnAuthoritativeFreshWindowEndsSooner() throws {
        let all = history(200)
        let held = slice(all, 80..<200)
        let stale = try TranscriptSync.compared(outcome(slice(all, 80..<195), continuing: true), with: held)
        XCTAssertFalse(stale.replaces(heldEnd: 200, allowShrink: true), "a stale read never takes turns away")
        XCTAssertFalse(stale.replaces(heldEnd: 200, allowShrink: false))

        let freshTail = try TranscriptSync.compared(outcome(slice(all, 75..<195), continuing: false), with: held)
        XCTAssertTrue(freshTail.replaces(heldEnd: 200, allowShrink: true), "a reload, as before")
        XCTAssertFalse(freshTail.replaces(heldEnd: 200, allowShrink: false))

        let rewound = try TranscriptSync.compared(outcome(slice(edited(all, at: 195), 80..<197), continuing: true),
                                              with: held)
        XCTAssertTrue(rewound.replaces(heldEnd: 200, allowShrink: true))
        XCTAssertTrue(rewound.replaces(heldEnd: 200, allowShrink: false), "even where only growth was taken")

        let longer = try TranscriptSync.compared(outcome(slice(history(203), 80..<203), continuing: true), with: held)
        XCTAssertTrue(longer.replaces(heldEnd: 200, allowShrink: false))
    }

    private func outcome(_ window: TranscriptWindow, continuing: Bool) throws -> TranscriptSync.Outcome {
        try TranscriptSync.Outcome(detail: detail(turns: window.turns), window: window, continuesHeld: continuing)
    }

    private func extraTurn(_ index: Int) -> MessageTurn {
        MessageTurn(id: "turn-\(index)", role: .assistant, blocks: [.text("new \(index)")], timestamp: Date(),
                    serverMillis: 1_791_129_600_000 + Int64(index) * 1000)
    }

    private func detail(turns: [MessageTurn]) throws -> ConversationDetail {
        let json = """
        {"summary": {"id": 7, "folder_id": 1, "title": "t", "agent_type": "claude_code", "status": "pending_review",
          "message_count": 0, "created_at": "2026-10-04T16:00:00Z", "updated_at": "2026-10-04T16:20:00Z"},
         "turns": [], "session_stats": null}
        """
        var detail = try CodegJSON.decoder.decode(ConversationDetail.self, from: Data(json.utf8))
        detail.turns = turns
        return detail
    }
}

// MARK: - The session screen against a windowed server

@MainActor
final class TranscriptWindowSessionTests: XCTestCase {
    private var server: MockCodegServer!
    private var transcript: WindowedTranscriptServer!
    private var models: [SessionDetailViewModel] = []
    private var cacheRoot: URL!

    override func setUp() async throws {
        server = MockCodegServer()
        cacheRoot = FileManager.default.temporaryDirectory.appendingPathComponent("tc-\(UUID().uuidString)")
    }

    override func tearDown() async throws {
        models.forEach { $0.teardown() }
        models = []
        server = nil
        transcript = nil
        try? FileManager.default.removeItem(at: cacheRoot)
    }

    private func makeModel(cache: TranscriptCache? = nil, factory: StreamFactory? = nil) -> SessionDetailViewModel {
        let factory = factory ?? StreamFactory([])
        let model = SessionDetailViewModel(client: server.client, conversationID: Fixtures.conversationID,
                                           makeEventStream: { _ in factory.make() }, transcriptCache: cache)
        models.append(model)
        return model
    }

    private func windowRequests() -> [[String: Any]] {
        server.calls("get_folder_conversation").map(\.body)
    }

    func testALongSessionOpensWithItsLatestTurnsAndPagesOlderOnes() async {
        transcript = WindowedTranscriptServer(count: 400)
        transcript.install(on: server)
        let model = makeModel()
        await model.load()

        XCTAssertEqual(model.phase, .loaded)
        XCTAssertEqual(windowRequests().first?["tailTurns"] as? Int, TranscriptSync.tailTurns)
        XCTAssertEqual(model.turnsOffset + model.turns.count, 400)
        XCTAssertLessThanOrEqual(model.turns.count, TranscriptSync.tailTurns + 5)
        XCTAssertEqual(model.turns.first?.role, .user, "the window starts on a prompt")
        XCTAssertTrue(model.hasOlderTurns)

        var pages = 0
        while model.hasOlderTurns, pages < 10 {
            let before = model.turnsOffset
            await model.loadOlderTurns()
            XCTAssertLessThan(model.turnsOffset, before)
            pages += 1
        }
        XCTAssertEqual(model.turnsOffset, 0)
        XCTAssertEqual(model.turns.count, 400)
        XCTAssertEqual(model.turns.map(\.id), (0..<400).map { "turn-\($0)" })
    }

    func testARefreshFetchesOnlyWhatChanged() async {
        transcript = WindowedTranscriptServer(count: 300)
        transcript.install(on: server)
        let model = makeModel()
        await model.load()
        // Scrolled up once: the screen holds more than a refresh re-reads.
        await model.loadOlderTurns()
        XCTAssertEqual(model.turnsOffset, 30)
        let kept = Array(model.turns.prefix(150))

        transcript.append(3)
        await model.refreshOnForeground()

        let refresh = windowRequests().last
        XCTAssertNil(refresh?["tailTurns"])
        XCTAssertEqual(refresh?["fromIndex"] as? Int, 300 - TranscriptSync.reopenOverlap,
                       "only the last turns held, and the new ones, are fetched")
        XCTAssertEqual(model.turnsOffset, 30)
        XCTAssertEqual(model.turnsOffset + model.turns.count, 303)
        XCTAssertEqual(model.turns.last?.id, "turn-302")
        XCTAssertEqual(Array(model.turns.prefix(150)), kept, "the turns before them stay as they were")
    }

    func testRewrittenHistoryStartsOverFromTheEnd() async {
        transcript = WindowedTranscriptServer(count: 300)
        transcript.install(on: server)
        let model = makeModel()
        await model.load()

        // A compaction: the turns before the window are no longer the same.
        var turns = transcript.turns
        turns.removeSubrange(10..<20)
        transcript.turns = turns
        await model.refreshOnForeground()

        let requests = windowRequests()
        XCTAssertNotNil(requests.last?["tailTurns"], "the delta didn't join, so a fresh tail was fetched")
        XCTAssertEqual(model.turnsOffset + model.turns.count, 290)
        XCTAssertEqual(model.turns.last?.id, "turn-299")
    }

    func testAStaleReadNeverTakesTurnsAway() async {
        transcript = WindowedTranscriptServer(count: 200)
        transcript.install(on: server)
        let model = makeModel()
        await model.load()
        let shown = model.turns

        transcript.visibleCount = 195
        await model.refreshOnForeground()
        XCTAssertEqual(model.turns, shown, "a server behind the screen leaves the screen alone")
    }

    func testAMessageEditedElsewhereRewindsTheConversationHere() async {
        transcript = WindowedTranscriptServer(count: 200)
        transcript.install(on: server)
        let model = makeModel()
        await model.load()
        let kept = Array(model.turns.prefix(195 - model.turnsOffset))
        model.setPinnedToBottom(false)

        // The message at 195 edited in place on the desktop: the agent's
        // session was rewound, so the conversation is now shorter.
        transcript.rewind(at: 195, prompt: "Edited prompt", replies: ["Edited reply"])
        await model.refreshOnForeground()

        XCTAssertEqual(model.turnsOffset + model.turns.count, 197, "the turns the edit dropped are gone")
        XCTAssertEqual(text(model.turns[195 - model.turnsOffset]), "Edited prompt")
        XCTAssertEqual(text(model.turns.last), "Edited reply")
        XCTAssertEqual(Array(model.turns.prefix(195 - model.turnsOffset)), kept, "the turns before it stay")
        XCTAssertTrue(model.hasNewMessagesBelow, "what replaced them is new to a reader scrolled up")

        // A stale read of the rewound conversation still takes nothing away.
        let shown = model.turns
        transcript.visibleCount = 196
        await model.refreshOnForeground()
        XCTAssertEqual(model.turns, shown)
    }

    /// The reconcile after a turn only took a transcript that grew past
    /// what the screen held, so a conversation rewound elsewhere kept its
    /// dropped turns, with the reply added after them.
    func testATurnOnAConversationRewoundElsewhereShowsTheRewoundHistory() async {
        transcript = WindowedTranscriptServer(count: 30)
        transcript.install(on: server)
        server.on("acp_connect") { _ in .body(#""conn-1""#) }
        let factory = StreamFactory([.attach(Fixtures.snapshot(status: "connected"))])
        let model = makeModel(factory: factory)
        await model.load()
        XCTAssertEqual(model.turns.count, 30)

        // The message at 25 was edited on the desktop; this screen hasn't
        // read the transcript since.
        transcript.rewind(at: 25, prompt: "Edited prompt", replies: ["Edited reply"])
        model.draft = "And then?"
        model.sendFromComposer()
        let prompted = await eventually { self.server.calls("acp_prompt").count == 1 }
        XCTAssertTrue(prompted)
        XCTAssertEqual(model.turnsOffset + model.turns.count, 30, "nothing read the transcript before the turn ended")

        let socket = factory.opened[0]
        socket.push(Wire.delta("Done."))
        transcript.write([(role: "user", text: "And then?"), (role: "assistant", text: "Done.")])
        socket.push(Wire.turnComplete)

        let reconciled = await eventually { model.liveTurn == nil && model.pendingUserTurns.isEmpty }
        XCTAssertTrue(reconciled)
        XCTAssertEqual(model.turnsOffset + model.turns.count, 29,
                       "the server's rewound conversation, not the old one with the reply added")
        XCTAssertEqual(text(model.turns[25 - model.turnsOffset]), "Edited prompt")
        XCTAssertEqual(text(model.turns.last), "Done.")
    }

    private func text(_ turn: MessageTurn?) -> String? {
        guard case .text(let text)? = turn?.blocks.first else { return nil }
        return text
    }

    func testAnOlderServerStillGetsTheWholeTranscript() async {
        transcript = WindowedTranscriptServer(count: 30)
        transcript.legacy = true
        transcript.install(on: server)
        let model = makeModel()
        await model.load()

        XCTAssertEqual(model.turns.count, 30)
        XCTAssertEqual(model.turnsOffset, 0)
        XCTAssertFalse(model.hasOlderTurns)
        transcript.append(2)
        await model.refreshOnForeground()
        XCTAssertEqual(model.turns.count, 32)
    }

    // MARK: Cache

    func testACachedSessionShowsAtOnceEvenWhenTheServerIsUnreachable() async throws {
        transcript = WindowedTranscriptServer(count: 200)
        transcript.install(on: server)
        let cache = TranscriptCache(root: cacheRoot)
        let first = makeModel(cache: cache)
        await first.load()
        let shown = first.turns
        // The save is debounced; give it a moment, then check it landed.
        let saved = await eventuallyAsync { await cache.contains(serverKey: TranscriptCache.serverKey(for: self.server.client),
                                                                 conversationID: Fixtures.conversationID) }
        XCTAssertTrue(saved)

        server.on("get_folder_conversation") { _ in .fail(.notConnectedToInternet) }
        let second = makeModel(cache: cache)
        await second.load()
        XCTAssertEqual(second.phase, .loaded, "the saved copy shows, not an error")
        XCTAssertTrue(second.openedFromCache)
        XCTAssertEqual(second.turns, shown)
        XCTAssertEqual(second.summary?.title, "Long session")
    }

    func testACachedSessionAsksOnlyForWhatChangedSinceItWasSaved() async throws {
        transcript = WindowedTranscriptServer(count: 250)
        transcript.install(on: server)
        let cache = TranscriptCache(root: cacheRoot)
        let first = makeModel(cache: cache)
        await first.load()
        let key = TranscriptCache.serverKey(for: server.client)
        _ = await eventuallyAsync { await cache.contains(serverKey: key, conversationID: Fixtures.conversationID) }

        transcript.append(4)
        let before = windowRequests().count
        let second = makeModel(cache: cache)
        await second.load()

        let requests = Array(windowRequests().dropFirst(before))
        XCTAssertEqual(requests.count, 1)
        XCTAssertNil(requests.first?["tailTurns"], "no fresh tail: the cache's window is extended")
        XCTAssertNotNil(requests.first?["fromIndex"])
        XCTAssertEqual(second.turnsOffset + second.turns.count, 254)
        XCTAssertEqual(second.turns.last?.id, "turn-253")

        let updated = await eventuallyAsync {
            await cache.load(serverKey: key, conversationID: Fixtures.conversationID)?.turns.last?.id == "turn-253"
        }
        XCTAssertTrue(updated, "the cache holds what the screen now shows")
    }

    /// The prefetcher refreshes a saved copy after a turn: a stale read never
    /// shortens it, a conversation rewound by an edit elsewhere does.
    func testThePrefetcherKeepsARewoundHistoryButNotAStaleRead() async throws {
        transcript = WindowedTranscriptServer(count: 200)
        transcript.install(on: server)
        let cache = TranscriptCache(root: cacheRoot)
        let key = TranscriptCache.serverKey(for: server.client)
        let id = Fixtures.conversationID
        let first = try await TranscriptSync.fetch(client: server.client, id: id, held: nil, overlap: 0)
        await cache.save(CachedTranscript(
            conversationID: id, savedAt: Date(), summary: first.detail.summary,
            selectorState: first.detail.summary.selectorState, sessionStats: nil, folder: nil,
            turnsOffset: first.window.offset, prefixHash: first.window.prefixHash, turnsTotal: first.window.total,
            turns: first.window.turns
        ), serverKey: key)
        let savedEnd = await cache.load(serverKey: key, conversationID: id)?.window.end
        XCTAssertEqual(savedEnd, 200)

        let prefetcher = TranscriptPrefetcher(cache: cache)
        var updated = Date().addingTimeInterval(-3600)
        // Activity sees the session again, with a turn finished since.
        func turnFinished() throws {
            updated = updated.addingTimeInterval(60)
            let json = """
            {"id": \(id), "folder_id": 1, "title": "Long session", "agent_type": "claude_code",
             "status": "pending_review", "message_count": 4, "created_at": "2026-10-04T16:00:00Z",
             "updated_at": "\(TranscriptTime.string(date: updated))", "turn_state": null}
            """
            let summary = try CodegJSON.decoder.decode(ConversationSummary.self, from: Data(json.utf8))
            prefetcher.activityRefreshed(client: server.client, shown: [summary], excluding: [])
        }
        try turnFinished() // the first sighting only records it

        transcript.visibleCount = 195
        let reads = windowRequests().count
        try turnFinished()
        let asked = await eventually { self.windowRequests().count > reads }
        XCTAssertTrue(asked)
        try? await Task.sleep(for: .milliseconds(400))
        let afterStale = await cache.load(serverKey: key, conversationID: id)?.window.end
        XCTAssertEqual(afterStale, 200, "a server behind the saved copy leaves it alone")

        transcript.visibleCount = nil
        transcript.rewind(at: 195, prompt: "Edited prompt", replies: ["Edited reply"])
        // Again until the refresh before has let go.
        let rewound = await eventuallyAsync {
            try? turnFinished()
            try? await Task.sleep(for: .milliseconds(100))
            return await cache.load(serverKey: key, conversationID: id)?.window.end == 197
        }
        XCTAssertTrue(rewound, "the saved copy follows the edit")
        let entry = await cache.load(serverKey: key, conversationID: id)
        XCTAssertEqual(entry.flatMap { text($0.turns[195 - $0.turnsOffset]) }, "Edited prompt")
    }

    /// Poll an async condition until it holds or `timeout` passes.
    private func eventuallyAsync(timeout: TimeInterval = 5, _ condition: () async -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return await condition()
    }
}
