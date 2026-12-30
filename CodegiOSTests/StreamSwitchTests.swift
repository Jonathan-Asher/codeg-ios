import Compression
import XCTest
@testable import Codeg

/// ``EventStream`` over several sockets: attempts that overlap while it
/// opens, a second socket next to one that owes an answer (whichever delivers
/// first stays, and whoever reads the stream notices nothing), events handed
/// on once whichever socket brought them, a snapshot's head ahead of it, and
/// compressed frames. Sockets by hand, on a manual clock.
final class StreamSwitchTests: XCTestCase {
    private struct Bench {
        let stream: EventStream
        let sockets: FakeEventSockets
        let clock: ManualLivenessClock
        let log: StreamLog
    }

    private var benches: [Bench] = []

    override func tearDown() {
        benches.forEach { $0.stream.close() }
        benches = []
    }

    private func make(probe: @escaping EventStream.Probe = { .alive }) -> Bench {
        let sockets = FakeEventSockets()
        let clock = ManualLivenessClock()
        let stream = EventStream(baseURL: URL(string: "http://switch-\(UUID().uuidString.lowercased()).test")!,
                                 token: "t", makeSocket: { _, _ in sockets.make() }, clock: clock, probe: probe)
        let bench = Bench(stream: stream, sockets: sockets, clock: clock, log: StreamLog(stream))
        benches.append(bench)
        return bench
    }

    /// A stream attached at event 10, a turn streaming on screen.
    private func attached() async -> Bench {
        let bench = make()
        bench.stream.start()
        bench.sockets[0].deliver(ServerFrame.ready)
        bench.stream.attach(subscriptionId: "s", connectionId: "conn-1")
        bench.sockets[0].deliver(ServerFrame.snapshot(10))
        bench.stream.setStreaming(true)
        let taken = await holds { bench.log.kinds == ["ready", "snapshot"] }
        XCTAssertTrue(taken)
        return bench
    }

    /// Let its socket go silent until a second one stands next to it.
    private func fallSilent(_ bench: Bench) {
        bench.clock.advance(by: 3)
        bench.clock.advance(by: 1.5)
    }

    // MARK: - Opening

    func testTheFirstSocketToOpenWinsAndTheOthersAreClosed() async {
        let bench = make()
        bench.stream.start()
        bench.clock.advance(by: 3)
        XCTAssertEqual(bench.sockets.count, 3, "one every 1.5 s")
        bench.sockets[1].deliver(ServerFrame.ready)
        let ready = await holds { bench.log.readyCount == 1 }
        XCTAssertTrue(ready)
        XCTAssertEqual(bench.sockets.all.map(\.isCancelled), [true, false, true])
        bench.sockets[0].deliver(ServerFrame.ready)
        bench.clock.advance(by: 7)
        XCTAssertEqual(bench.sockets.count, 3)
        XCTAssertEqual(bench.log.kinds, ["ready"])
    }

    func testAnAttemptThatGivesWayIsReallyClosed() {
        let bench = make()
        bench.stream.start(retrying: StreamRetryPace())
        bench.clock.advance(by: 30)
        XCTAssertEqual(bench.sockets.count, 21)
        XCTAssertLessThanOrEqual(bench.sockets.open.count, 3)
    }

    func testAStreamThatOnlyStartsEndsWhenEverySocketFails() async {
        let bench = make()
        bench.stream.start()
        bench.clock.advance(by: 1.5)
        bench.sockets[0].fail()
        XCTAssertNil(bench.log.closedReason)
        bench.sockets[1].fail(URLError(.cannotConnectToHost))
        let closed = await holds { bench.log.closedReason != nil }
        XCTAssertTrue(closed)
        XCTAssertEqual(bench.log.closedReason, URLError(.cannotConnectToHost).localizedDescription, "with why")
    }

    func testAStreamThatNeverOpensEndsAfterTenSeconds() async {
        let bench = make()
        bench.stream.start()
        bench.clock.advance(by: 9.9)
        XCTAssertNil(bench.log.closedReason)
        bench.clock.advance(by: 0.2)
        let closed = await holds { bench.log.closedReason != nil }
        XCTAssertTrue(closed)
        XCTAssertEqual(bench.log.closedReason, EventStream.noAnswerReason)
        XCTAssertTrue(bench.sockets.open.isEmpty)
    }

    func testAStreamThatRetriesOutlivesAnyOutage() async {
        let bench = make(probe: { .unreachable })
        bench.stream.start(retrying: StreamRetryPace())
        bench.sockets[0].fail()
        bench.clock.advance(by: 700)
        XCTAssertNil(bench.log.closedReason)
        // Every 15 s by now, each with 10 s to open.
        while bench.sockets.open.isEmpty { bench.clock.advance(by: 1) }
        bench.sockets.open.last?.deliver(ServerFrame.ready)
        let ready = await holds { bench.log.readyCount == 1 }
        XCTAssertTrue(ready)
        XCTAssertEqual(bench.sockets.open.count, 1)
    }

    func testANewNetworkMakesAnAttemptAtOnce() {
        let bench = make()
        var pace = StreamRetryPace()
        pace.attempted(at: -400)
        bench.stream.start(retrying: pace)
        bench.clock.advance(by: 1)
        XCTAssertEqual(bench.sockets.count, 1, "the slow phase: the next in 15 s")
        bench.stream.checkLink()
        XCTAssertEqual(bench.sockets.count, 2)
        bench.clock.advance(by: 1.5)
        XCTAssertEqual(bench.sockets.count, 3, "and the fast phase again")
    }

    func testAServerHeardFromElsewhereHurriesOnlyAStreamWithoutASocket() async {
        let bench = make()
        var pace = StreamRetryPace()
        pace.attempted(at: -400)
        bench.stream.start(retrying: pace)
        bench.stream.tryNow()
        XCTAssertEqual(bench.sockets.count, 2)
        bench.sockets[1].deliver(ServerFrame.ready)
        bench.stream.attach(subscriptionId: "s", connectionId: "conn-1")
        // Its own first frame says the server answers.
        bench.stream.tryNow()
        XCTAssertEqual(bench.sockets.count, 2)
        XCTAssertEqual(bench.sockets[1].pingCount, 0, "a snapshot is on its way: nothing to ask")
    }

    // MARK: - A second socket next to a late one

    func testAStuckSocketIsReplacedFromTheLastEventAndTheReaderNoticesNothing() async {
        let bench = await attached()
        bench.sockets[0].deliver(ServerFrame.event(11))
        bench.sockets[0].deliver(ServerFrame.event(12))
        fallSilent(bench)
        XCTAssertEqual(bench.sockets.count, 2)
        XCTAssertFalse(bench.sockets[0].isCancelled, "the first keeps its chance")

        bench.clock.advance(by: 0.6)
        bench.sockets[1].deliver(ServerFrame.ready)
        XCTAssertFalse(bench.sockets[0].isCancelled, "being open wins nothing yet")
        let attach = bench.sockets[1].attaches.first
        XCTAssertEqual(attach?["since_seq"] as? Int, 12)
        XCTAssertEqual(attach?["catch_up"] as? Bool, true)
        XCTAssertEqual(attach?["connection_id"] as? String, "conn-1")

        bench.sockets[1].deliver(ServerFrame.replay([13, 14], upTo: 14))
        XCTAssertTrue(bench.sockets[0].isCancelled)
        bench.sockets[1].deliver(ServerFrame.event(15))
        let caughtUp = await holds { bench.log.eventNumbers == [11, 12, 13, 14, 15] }
        XCTAssertTrue(caughtUp)
        XCTAssertEqual(bench.log.kinds, ["ready", "snapshot", "event", "event", "replay(2)", "event"],
                       "no second ready, no close")
    }

    func testASlowButLivingSocketStaysAndTheSecondIsClosed() async {
        let bench = await attached()
        fallSilent(bench)
        bench.sockets[1].deliver(ServerFrame.ready)
        // The pong was late, not lost.
        bench.sockets[0].answerPings()
        XCTAssertTrue(bench.sockets[1].isCancelled)
        XCTAssertFalse(bench.sockets[0].isCancelled)
        bench.sockets[1].deliver(ServerFrame.replay([11], upTo: 11))
        bench.sockets[0].deliver(ServerFrame.event(11))
        let one = await holds { bench.log.eventNumbers == [11] }
        XCTAssertTrue(one)
        XCTAssertEqual(bench.log.kinds, ["ready", "snapshot", "event"])
        // From here it is an ordinary socket again, with a longer deadline.
        bench.clock.advance(by: 3)
        XCTAssertEqual(bench.sockets[0].pingCount, 2)
        bench.clock.advance(by: 2.9)
        XCTAssertEqual(bench.sockets.count, 2, "its last pong took 1.5 s: this one gets 3")
        bench.clock.advance(by: 0.2)
        XCTAssertEqual(bench.sockets.count, 3)
    }

    func testAnEventThatCameOnBothIsHandedOnOnce() async {
        let bench = await attached()
        fallSilent(bench)
        bench.sockets[1].deliver(ServerFrame.ready)
        // The first delivers late, but wins; then falls silent for good.
        bench.sockets[0].deliver(ServerFrame.event(11))
        bench.sockets[0].deliver(ServerFrame.event(12))
        fallSilent(bench)
        XCTAssertEqual(bench.sockets.count, 3)
        bench.sockets[2].deliver(ServerFrame.ready)
        XCTAssertEqual(bench.sockets[2].attaches.first?["since_seq"] as? Int, 12)
        // A server that sends more than it was asked for.
        bench.sockets[2].deliver(ServerFrame.replay([11, 12, 13], upTo: 13))
        bench.sockets[2].deliver(ServerFrame.event(13))
        bench.sockets[2].deliver(ServerFrame.event(14))
        let once = await holds { bench.log.eventNumbers.count >= 4 }
        XCTAssertTrue(once)
        XCTAssertEqual(bench.log.eventNumbers, [11, 12, 13, 14])
    }

    func testAttachingAgainOnALiveSocketRepeatsNothing() async {
        let bench = await attached()
        bench.sockets[0].deliver(ServerFrame.event(11))
        bench.stream.attach(subscriptionId: "s", connectionId: "conn-1", sinceSeq: 11)
        // Sent before the server saw the second attach, and in its answer too.
        bench.sockets[0].deliver(ServerFrame.event(12))
        bench.sockets[0].deliver(ServerFrame.replay([12, 13], upTo: 13))
        bench.sockets[0].deliver(ServerFrame.event(14))
        let once = await holds { bench.log.eventNumbers.count >= 4 }
        XCTAssertTrue(once)
        XCTAssertEqual(bench.log.eventNumbers, [11, 12, 13, 14])
    }

    func testAnotherConnectionsEventsAreCountedOnTheirOwn() async {
        let bench = await attached()
        bench.stream.attach(subscriptionId: "s", connectionId: "conn-2")
        XCTAssertNil(bench.sockets[0].attaches.last?["since_seq"])
        bench.sockets[0].deliver(ServerFrame.snapshot(2))
        bench.sockets[0].deliver(ServerFrame.event(3).replacingOccurrences(of: "conn-1", with: "conn-2"))
        let taken = await holds { bench.log.eventNumbers == [3] }
        XCTAssertTrue(taken, "numbered from the start again")
    }

    func testAnOlderServersLargeSnapshotIsNotThrownAwayNorAskedForTwiceTooSoon() async {
        // Megabytes on a slow line, which nothing here can see arriving.
        let bench = make()
        bench.stream.start()
        bench.sockets[0].deliver(ServerFrame.bareReady)
        bench.stream.attach(subscriptionId: "s", connectionId: "conn-1")
        bench.clock.advance(by: 14.9)
        XCTAssertEqual(bench.sockets.count, 1)
        bench.clock.advance(by: 0.2)
        XCTAssertEqual(bench.sockets.count, 2)
        bench.sockets[1].deliver(ServerFrame.bareReady)
        XCTAssertNil(bench.sockets[1].attaches.first?["since_seq"], "asked the same")
        bench.clock.advance(by: 10)
        XCTAssertEqual(bench.sockets.open.count, 2, "both receive, and no third")
        bench.sockets[0].deliver(ServerFrame.snapshot(10))
        XCTAssertTrue(bench.sockets[1].isCancelled)
        let kept = await holds { bench.log.kinds == ["ready", "snapshot"] }
        XCTAssertTrue(kept)
    }

    func testAServerThatSendsHeadsOwesOneWithinFourSeconds() async {
        let bench = make()
        bench.stream.start()
        bench.sockets[0].deliver(ServerFrame.ready)
        bench.stream.attach(subscriptionId: "s", connectionId: "conn-1")
        bench.clock.advance(by: 3.9)
        XCTAssertEqual(bench.sockets.count, 1)
        bench.sockets[0].deliver(ServerFrame.snapshot(10, head: true))
        bench.clock.advance(by: 9.9)
        XCTAssertEqual(bench.sockets.count, 1, "the rest is on its way")
        bench.clock.advance(by: 0.2)
        XCTAssertEqual(bench.sockets.count, 2)

        let silent = make()
        silent.stream.start()
        silent.sockets[0].deliver(ServerFrame.ready)
        silent.stream.attach(subscriptionId: "s", connectionId: "conn-1")
        silent.clock.advance(by: 4.1)
        XCTAssertEqual(silent.sockets.count, 2)
    }

    func testAServerThatCantSayWhatWasMissedSendsASnapshot() async {
        let bench = await attached()
        fallSilent(bench)
        bench.sockets[1].deliver(ServerFrame.ready)
        bench.sockets[1].deliver(ServerFrame.snapshot(90, head: true))
        XCTAssertFalse(bench.sockets[0].isCancelled, "the head is no answer yet")
        bench.sockets[1].deliver(ServerFrame.snapshot(90))
        XCTAssertTrue(bench.sockets[0].isCancelled)
        bench.sockets[1].deliver(ServerFrame.event(90))
        bench.sockets[1].deliver(ServerFrame.event(91))
        let numbers = await holds { bench.log.eventNumbers == [91] }
        XCTAssertTrue(numbers)
        XCTAssertEqual(bench.log.kinds, ["ready", "snapshot", "head", "snapshot", "event"])
    }

    func testAStreamWithNothingAttachedIsReadyAgain() async {
        // The presence socket: whoever reads it reports again on `.ready`.
        let bench = make()
        bench.stream.start()
        bench.sockets[0].deliver(ServerFrame.ready)
        bench.clock.advance(by: 8)
        bench.clock.advance(by: 1.5)
        bench.sockets[1].deliver(ServerFrame.ready)
        let again = await holds { bench.log.kinds == ["ready", "ready"] }
        XCTAssertTrue(again)
        XCTAssertTrue(bench.sockets[0].isCancelled)
        bench.stream.reportPresence(visible: true, focused: true, conversationIds: [7])
        XCTAssertEqual(bench.sockets[1].sent.last?["action"] as? String, "presence")
        XCTAssertTrue(bench.sockets[0].sent.isEmpty)
    }

    func testASocketThatFailsWhileAnotherOpensDoesntEndTheStream() async {
        let bench = await attached()
        fallSilent(bench)
        bench.sockets[0].fail()
        XCTAssertNil(bench.log.closedReason)
        bench.sockets[1].deliver(ServerFrame.ready)
        bench.sockets[1].deliver(ServerFrame.replay([UInt64](), upTo: 10))
        let caughtUp = await holds { bench.log.kinds == ["ready", "snapshot", "replay(0)"] }
        XCTAssertTrue(caughtUp)
    }

    func testAnUnreachableServerEndsTheStreamWithinTenSecondsOfSilence() async {
        let bench = await attached()
        bench.clock.advance(by: 3 + 1.5 + 5.9)
        XCTAssertNil(bench.log.closedReason)
        XCTAssertEqual(bench.sockets.count, 3, "two next to the first")
        bench.clock.advance(by: 0.2)
        let closed = await holds { bench.log.closedReason != nil }
        XCTAssertTrue(closed)
        XCTAssertTrue(bench.sockets.open.isEmpty)
    }

    func testANetworkChangeChecksTheSocketAtOnce() async {
        let bench = await attached()
        bench.stream.checkLink()
        XCTAssertEqual(bench.sockets[0].pingCount, 1, "asked, not dropped")
        bench.sockets[0].answerPings()
        bench.clock.advance(by: 2.9)
        XCTAssertEqual(bench.sockets.count, 1, "it survived the switch")
        bench.stream.checkLink()
        bench.clock.advance(by: 1.5)
        XCTAssertEqual(bench.sockets.count, 2, "or it gets a second one after 1.5 s")
    }

    // MARK: - Attaching

    func testAnAttachSaysWhatItTakes() {
        let bench = make()
        bench.stream.start()
        bench.sockets[0].deliver(ServerFrame.ready)
        bench.stream.attach(subscriptionId: "s", connectionId: "conn-1", sinceSeq: 41)
        bench.stream.attach(subscriptionId: "s", connectionId: "conn-1", sinceSeq: nil)
        let attaches = bench.sockets[0].attaches
        XCTAssertEqual(attaches[0]["since_seq"] as? Int, 41)
        XCTAssertEqual(attaches[0]["catch_up"] as? Bool, true)
        XCTAssertEqual(attaches[0]["head_first"] as? Bool, true, "the server may still have to send a snapshot")
        XCTAssertNil(attaches[1]["since_seq"])
        XCTAssertNil(attaches[1]["catch_up"])
        XCTAssertEqual(attaches[1]["head_first"] as? Bool, true)
    }

    func testAReplayDecodesEmptyLongAndWithOneEventItCantRead() async {
        guard case .replay(let none, let position)? = EventStream.frames(
            from: Data(ServerFrame.replay([UInt64](), upTo: 77).utf8)).first else { return XCTFail("a replay") }
        XCTAssertTrue(none.isEmpty)
        XCTAssertEqual(position, 77)

        let odd = ServerFrame.replay([ServerFrame.envelope(5), #"{"seq": 6, "connection_id": "conn-1"}"#,
                                      ServerFrame.envelope(9, "joined text")], upTo: 9)
        guard case .replay(let events, _)? = EventStream.frames(from: Data(odd.utf8)).first
        else { return XCTFail("a replay") }
        XCTAssertEqual(events.map(\.seq), [5, 9], "one it can't read doesn't cost the others")
    }

    func testAReadyFrameWithDetailsAndNumberedGlobalEventsStillRead() {
        // What newer servers add to both.
        let ready = #"{"channel": "__ready__", "payload": {"instance": "a1", "seq": 12, "resumed": false}}"#
        guard case .ready? = EventStream.frames(from: Data(ready.utf8)).first else { return XCTFail("ready") }
        let global = #"{"channel": "app://pending-items", "payload": {"count": 2}, "seq": 13}"#
        let routed = EventStream.route(Data(global.utf8))
        XCTAssertEqual(routed.global?.channel, "app://pending-items")
        XCTAssertTrue(routed.frames.isEmpty)
    }

    // MARK: - Compressed frames

    /// A zlib stream of `text`, with its header and checksum.
    private func zlib(_ text: String) -> Data {
        let source = Array(text.utf8)
        var packed = [UInt8](repeating: 0, count: source.count + 1_024)
        let size = compression_encode_buffer(&packed, packed.count, source, source.count, nil, COMPRESSION_ZLIB)
        var (a, b) = (UInt32(1), UInt32(0))
        for byte in source { a = (a + UInt32(byte)) % 65_521; b = (b + a) % 65_521 }
        let checksum = [UInt8(b >> 8), UInt8(b & 0xFF), UInt8(a >> 8), UInt8(a & 0xFF)]
        return Data([0x78, 0x9C] + packed.prefix(size) + checksum)
    }

    func testTheStreamOffersToTakeCompressedFrames() {
        XCTAssertTrue(EventStream.protocols(token: "t").contains("codeg-deflate"))
        XCTAssertEqual(EventStream.protocols(token: "t").first, "codeg-events", "the one the server picks")
    }

    func testAFrameMadeByTheServersEncoderUnpacks() {
        // zlib's default level, as the server writes it.
        let packed = Data(base64Encoded: "eJyrViqpLEhVslJQKsjPS1fSUVDKyy8B80syUhUKSzOTsxWSivLL8xTS8isUEvNSFNDFU/LTdTAEgYqVagGHFx96")
        let text = CompressedFrame.inflate(packed ?? Data(), limit: 1_000)
        XCTAssertEqual(text.flatMap { String(data: $0, encoding: .utf8) }, #"{"type": "pong", "note": "the quick brown fox and the quick brown dog, the quick brown fox"}"#)
    }

    func testCompressedFramesAreHandedOnLikeText() async {
        let bench = make()
        bench.stream.start()
        bench.sockets[0].deliver(ServerFrame.ready)
        bench.stream.attach(subscriptionId: "s", connectionId: "conn-1")
        let long = String(repeating: "Reading the logs, line by line. ", count: 20_000)
        let packed = zlib(ServerFrame.snapshot(10, liveText: long))
        XCTAssertLessThan(packed.count, 40_000)
        bench.sockets[0].deliver(binary: packed)
        bench.sockets[0].deliver(ServerFrame.event(11))
        let taken = await holds { bench.log.kinds == ["ready", "snapshot", "event"] }
        XCTAssertTrue(taken)
        guard case .snapshot(let snapshot)? = bench.log.frames.dropFirst().first,
              case .text(let text, _)? = snapshot.liveMessage?.content.first else { return XCTFail("a snapshot") }
        XCTAssertEqual(text, long)
    }

    func testWhatIsNoCompressedFrameOrTooLargeIsRefused() {
        let packed = zlib(String(repeating: "a", count: 200_000))
        XCTAssertEqual(CompressedFrame.inflate(packed, limit: 200_000)?.count, 200_000)
        XCTAssertNil(CompressedFrame.inflate(packed, limit: 199_999), "unpacks past the limit")
        XCTAssertNil(CompressedFrame.inflate(packed.prefix(packed.count / 2), limit: 1_000_000), "cut short")
        XCTAssertNil(CompressedFrame.inflate(Data("not compressed at all".utf8), limit: 1_000))
        XCTAssertNil(CompressedFrame.inflate(Data(), limit: 1_000))
    }

    func testAnUnreadableFrameCostsItsSocketNotTheApp() async {
        let bench = await attached()
        bench.sockets[0].deliver(binary: Data("garbage".utf8))
        let closed = await holds { bench.log.closedReason != nil }
        XCTAssertTrue(closed, "a snapshot that can't be read must not leave the screen waiting for it")
        XCTAssertEqual(bench.log.closedReason, EventStream.unreadableReason)
    }
}
