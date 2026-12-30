import XCTest
@testable import Codeg

/// When an open event socket is asked whether it still works, and when it has
/// taken too long: the quiet before a ping, the pong deadline, the patience
/// for a snapshot, a network change. The rules on their own, then
/// ``EventStream`` with one socket at a time, a manual clock and the server's
/// ``ServerReachability``. What happens next to a late socket is in
/// ``StreamSwitchTests``.
final class StreamLivenessTests: XCTestCase {

    // MARK: - The rules

    func testTheDeadlineFollowsTheRoundTripWithinItsBounds() {
        XCTAssertEqual(StreamLiveness.deadline(p95: nil), 1.5)
        XCTAssertEqual(StreamLiveness.deadline(p95: 0.3), 1.5)
        XCTAssertEqual(StreamLiveness.deadline(p95: 1.25), 2.5)
        XCTAssertEqual(StreamLiveness.deadline(p95: 20), 4)
        XCTAssertNil(StreamLiveness.p95([]))
        XCTAssertEqual(StreamLiveness.p95((1...19).map(Double.init) + [100]), 19)
    }

    func testAQuietSocketIsPingedAndALatePongIsSaidOnce() {
        var live = StreamLiveness(now: 1)
        XCTAssertEqual(live.nextCheckAt(), 9, "between turns: a ping after 8 s of quiet")
        live.attention = .streaming
        XCTAssertEqual(live.nextCheckAt(), 4, "a turn streaming: after 3 s")
        XCTAssertEqual(live.onCheck(now: 3.9), .wait)
        XCTAssertEqual(live.onCheck(now: 4), .ping)
        XCTAssertEqual(live.nextCheckAt(), 5.5, "the pong is due within 1.5 s")
        XCTAssertEqual(live.onCheck(now: 5.4), .wait)
        XCTAssertEqual(live.onCheck(now: 5.5), .late)
        XCTAssertEqual(live.nextCheckAt(), .infinity, "from here the race decides")
        XCTAssertEqual(live.onCheck(now: 60), .wait)
    }

    func testNobodyWatchingMeansNoPings() {
        var live = StreamLiveness(now: 0, attention: .background)
        XCTAssertEqual(live.nextCheckAt(), .infinity)
        XCTAssertEqual(live.onCheck(now: 3_600), .wait)
        live.attention = .onScreen
        XCTAssertEqual(live.onCheck(now: 3_600), .ping, "watched again: asked at once")
    }

    func testAnyFrameSettlesThePingAndAPongIsARoundTrip() {
        var live = StreamLiveness(now: 0)
        XCTAssertEqual(live.onCheck(now: 8), .ping)
        live.onInbound(now: 9, isPong: false)
        XCTAssertFalse(live.isAwaiting)
        XCTAssertEqual(live.samples, [])
        XCTAssertEqual(live.onCheck(now: 16), .wait)
        XCTAssertEqual(live.onCheck(now: 17), .ping)
        live.onInbound(now: 18, isPong: true)
        XCTAssertEqual(live.samples, [1])
        XCTAssertEqual(live.deadline, 2, "twice what round trips take here")
    }

    func testAnAttachIsAQuestionTooAndASnapshotGetsMoreTime() {
        var catchingUp = StreamLiveness(now: 0, attention: .streaming)
        catchingUp.onAttach(now: 0, wholeSnapshot: false, sendsHeads: true)
        XCTAssertEqual(catchingUp.nextCheckAt(), 1.5)
        XCTAssertEqual(catchingUp.onCheck(now: 1.5), .late)

        var whole = StreamLiveness(now: 0, attention: .streaming)
        whole.onAttach(now: 0, wholeSnapshot: true, sendsHeads: true)
        XCTAssertEqual(whole.nextCheckAt(), 4, "its head")
        // A pong says the line is alive, not that the snapshot is in.
        whole.onInbound(now: 0.3, isPong: true)
        XCTAssertEqual(whole.onCheck(now: 3.3), .ping)
        XCTAssertEqual(whole.nextCheckAt(), 4.8, accuracy: 0.001)
        // Its head came: the rest is on its way.
        whole.onInbound(now: 4, isPong: false)
        whole.onSnapshotHead(now: 4)
        XCTAssertEqual(whole.onCheck(now: 7), .ping)
        XCTAssertEqual(whole.nextCheckAt(), 14, "a pong may queue behind it")
        whole.onInbound(now: 9, isPong: false)
        XCTAssertEqual(whole.onCheck(now: 12), .ping)
        XCTAssertEqual(whole.nextCheckAt(), 13.5, "in: back to the usual deadline")
    }

    func testAnOlderServersAnswerHasLonger() {
        for wholeSnapshot in [true, false] {
            var live = StreamLiveness(now: 0, attention: .streaming)
            live.onAttach(now: 0, wholeSnapshot: wholeSnapshot, sendsHeads: false)
            XCTAssertEqual(live.nextCheckAt(), 15, "a megabyte, uncompressed, with nothing ahead of it")
        }
    }

    func testANetworkChangeAsksAtOnce() {
        var live = StreamLiveness(now: 0)
        XCTAssertTrue(live.onWake(now: 3), "a ping goes at once")
        XCTAssertEqual(live.nextCheckAt(), 4.5)
        XCTAssertFalse(live.onWake(now: 4), "one just sent stands")
        XCTAssertEqual(live.nextCheckAt(), 4.5)
        XCTAssertEqual(live.onCheck(now: 4.5), .late)
        XCTAssertFalse(live.onWake(now: 5), "a second socket is already deciding")

        var loading = StreamLiveness(now: 0)
        loading.onAttach(now: 0, wholeSnapshot: true, sendsHeads: true)
        XCTAssertTrue(loading.onWake(now: 1), "an attach is no answer to a new network")
        XCTAssertEqual(loading.nextCheckAt(), 2.5)
    }

    func testAnAnsweredSocketGoesBackToItsHeartbeat() {
        var live = StreamLiveness(now: 0)
        XCTAssertTrue(live.onWake(now: 3))
        live.onInbound(now: 3.2, isPong: true)
        XCTAssertFalse(live.isAwaiting)
        XCTAssertEqual(live.nextCheckAt(), 11.2, "the next ping after 8 s of quiet")
        XCTAssertEqual(live.onCheck(now: 11.2), .ping)
        XCTAssertEqual(live.onCheck(now: 12.7), .late)
        live.onInbound(now: 13, isPong: false)
        XCTAssertFalse(live.isLate, "late, but alive")
    }

    // MARK: - The stream

    private struct Bench {
        let stream: EventStream
        let sockets: FakeEventSockets
        let clock: ManualLivenessClock
        let log: StreamLog
    }

    private func open(reachability: ServerReachability? = nil, clock: ManualLivenessClock = .init(),
                      probe: @escaping EventStream.Probe = { .alive }) -> Bench {
        let sockets = FakeEventSockets()
        let stream = EventStream(baseURL: URL(string: "http://box.test")!, token: "t",
                                 makeSocket: { _, _ in sockets.make() }, clock: clock, probe: probe,
                                 reachability: reachability)
        let log = StreamLog(stream)
        stream.start()
        return Bench(stream: stream, sockets: sockets, clock: clock, log: log)
    }

    func testAPongKeepsTheOneSocket() async {
        let bench = open()
        bench.sockets[0].deliver(ServerFrame.ready)
        bench.stream.setStreaming(true)
        for _ in 0..<20 {
            bench.clock.advance(by: 3)
            bench.clock.advance(by: 0.3)
            bench.sockets[0].answerPings()
        }
        XCTAssertEqual(bench.sockets[0].pingCount, 20, "one every 3 s of quiet while a turn streams")
        XCTAssertEqual(bench.sockets.count, 1)
        XCTAssertNil(bench.log.closedReason)
    }

    func testFramesNeedNoPings() {
        let bench = open()
        bench.sockets[0].deliver(ServerFrame.ready)
        bench.stream.setStreaming(true)
        for seq in 1...60 {
            bench.clock.advance(by: 1)
            bench.sockets[0].deliver(ServerFrame.event(UInt64(seq)))
        }
        XCTAssertEqual(bench.sockets[0].pingCount, 0)
    }

    func testNobodyWatchingSendsNoPings() {
        let bench = open()
        bench.sockets[0].deliver(ServerFrame.ready)
        bench.stream.setStreaming(true)
        bench.stream.setWatched(false)
        bench.clock.advance(by: 600)
        XCTAssertEqual(bench.sockets[0].pingCount, 0)
        bench.stream.setWatched(true)
        bench.clock.advance(by: 0.1)
        XCTAssertEqual(bench.sockets[0].pingCount, 1, "back on screen: asked at once")
    }

    func testAPingThatFailsEndsTheStreamAtOnce() async {
        let bench = open()
        bench.sockets[0].deliver(ServerFrame.ready)
        bench.clock.advance(by: 8)
        XCTAssertEqual(bench.sockets[0].pingCount, 1)
        bench.sockets[0].answerPings(error: URLError(.networkConnectionLost))
        let closed = await holds { bench.log.closedReason != nil }
        XCTAssertTrue(closed)
        XCTAssertTrue(bench.sockets[0].isCancelled)
    }

    func testAClosedStreamStopsChecking() {
        let bench = open()
        bench.sockets[0].deliver(ServerFrame.ready)
        bench.stream.close()
        XCTAssertTrue(bench.sockets[0].isCancelled)
        bench.clock.advance(by: 120)
        XCTAssertEqual(bench.sockets[0].pingCount, 0)
        XCTAssertEqual(bench.sockets.count, 1)
    }

    // MARK: - The server's reachability

    func testFramesAndPongsTellTheServerItAnswers() async {
        let clock = ManualLivenessClock()
        let reachability = ServerReachability(serverName: "Box", clock: clock, probe: { nil })
        _ = await reachability.probe()
        XCTAssertEqual(reachability.verdict, .unreachable)
        let bench = open(reachability: reachability, clock: clock,
                         probe: EventStream.healthProbe(through: reachability))
        bench.sockets[0].deliver(ServerFrame.ready)
        XCTAssertEqual(reachability.verdict, .reachable, "a frame is an answer")

        _ = await reachability.probe()
        XCTAssertEqual(reachability.verdict, .unreachable)
        clock.advance(by: 8)
        XCTAssertEqual(bench.sockets[0].pingCount, 1)
        bench.sockets[0].answerPings()
        XCTAssertEqual(reachability.verdict, .reachable, "so is a pong")
        bench.stream.close()
    }

    func testAServerNoSocketReachesIsProbedAndTheVerdictCountsForAll() async {
        let clock = ManualLivenessClock()
        let reachability = ServerReachability(serverName: "Box", clock: clock, probe: { nil })
        let bench = open(reachability: reachability, clock: clock,
                         probe: EventStream.healthProbe(through: reachability))
        bench.sockets[0].deliver(ServerFrame.ready)
        clock.advance(by: 8)
        clock.advance(by: 1.5)
        XCTAssertEqual(bench.sockets.count, 2, "late: a second socket")
        XCTAssertNotEqual(reachability.verdict, .unreachable)
        clock.advance(by: 1.5)
        let closed = await holds { bench.log.closedReason != nil }
        XCTAssertTrue(closed, "it doesn't open either, and the server doesn't answer a health request")
        XCTAssertEqual(bench.log.closedReason, EventStream.noAnswerReason)
        XCTAssertEqual(reachability.verdict, .unreachable, "what the probe found holds for the server")
        XCTAssertTrue(bench.sockets.open.isEmpty)
    }
}
