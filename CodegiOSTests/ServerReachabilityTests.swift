import XCTest
@testable import Codeg

/// Whether a codeg server answers (``ServerReachability``): a request that
/// hears nothing is given up about 8 s after it started instead of hanging,
/// a slow server that answers its probes is left alone, and what waits for
/// the server goes the moment it answers again. The rules on their own, then
/// the watch on a stepped clock with a scripted probe.
final class ServerReachabilityTests: XCTestCase {

    // MARK: - The rules

    func testARequestThatHearsNothingHasTheServerProbedAfterThreeSeconds() {
        var rules = ReachabilityRules()
        XCTAssertEqual(rules.probeDue(requestStartedAt: 10), 13)
        _ = rules.answered(now: 9)
        XCTAssertEqual(rules.probeDue(requestStartedAt: 10), 13, "an answer from before the request vouches for nothing")
        _ = rules.answered(now: 11)
        XCTAssertEqual(rules.probeDue(requestStartedAt: 10), 16, "once answered, checked again after 5 s of quiet")
    }

    func testAnUnansweredProbeMakesTheServerUnreachableUntilSomethingAnswers() {
        var rules = ReachabilityRules()
        XCTAssertEqual(rules.verdict, .unknown)
        XCTAssertTrue(rules.beginProbe())
        XCTAssertFalse(rules.beginProbe(), "one probe at a time")
        XCTAssertEqual(rules.endProbe(now: 8, answered: false), .unreachable)
        XCTAssertTrue(rules.failsAtOnce(now: 9.9), "a request right after fails at once")
        XCTAssertFalse(rules.failsAtOnce(now: 10), "a while later, it probes first")
        XCTAssertNil(rules.endProbe(now: 12, answered: false), "still unreachable: no change")
        XCTAssertEqual(rules.answered(now: 20), .reachable)
        XCTAssertFalse(rules.failsAtOnce(now: 20.5))
        XCTAssertNil(rules.answered(now: 21))
    }

    func testProbesWhileUnreachableBackOffToFiveSeconds() {
        var rules = ReachabilityRules()
        var delays: [TimeInterval] = []
        for n in 0..<6 {
            XCTAssertTrue(rules.beginProbe())
            _ = rules.endProbe(now: Double(n * 10), answered: false)
            delays.append(rules.retryDelay)
        }
        XCTAssertEqual(delays, [1, 2, 3, 5, 5, 5])
        _ = rules.answered(now: 70)
        _ = rules.endProbe(now: 80, answered: false)
        XCTAssertEqual(rules.retryDelay, 1, "an answer starts the pauses over")
    }

    func testANetworkChangeForgetsWhatTheOldPathSaid() {
        var rules = ReachabilityRules()
        _ = rules.answered(now: 5)
        XCTAssertFalse(rules.networkChanged(), "a server known to answer needs no probe")
        XCTAssertEqual(rules.probeDue(requestStartedAt: 4), 7, "answers over the old path vouch for nothing")
        _ = rules.endProbe(now: 10, answered: false)
        XCTAssertTrue(rules.failsAtOnce(now: 10.5))
        XCTAssertTrue(rules.networkChanged(), "an unreachable server is probed on the new path")
        XCTAssertFalse(rules.failsAtOnce(now: 10.6), "and a request probes rather than failing at once")
        XCTAssertEqual(rules.verdict, .unreachable)
    }

    func testTheStandardTimingGivesUpWithinEightSeconds() {
        let timing = ReachabilityRules.Timing.standard
        XCTAssertEqual(timing.stallAfter + timing.probeTimeout, 8)
        XCTAssertLessThanOrEqual(timing.retryDelays.max() ?? 0, 5)
    }

    // MARK: - Watched requests

    func testARequestTheServerNeverAnswersIsGivenUpEightSecondsAfterItStarted() async {
        let clock = SteppedClock()
        let probe = ScriptedProbe(.silent)
        let reachability = ServerReachability(serverName: "Box", clock: clock, probe: probe.run)
        let operation = HangingOperation()
        let outcome = RequestOutcome()
        Task { await outcome.record { try await reachability.guarded { try await operation.run() } } }
        let started = await waitUntil { operation.started }
        XCTAssertTrue(started)

        clock.advance(by: 2.9)
        await pause()
        XCTAssertEqual(probe.calls, 0, "no probe before 3 s")
        clock.advance(by: 0.1)
        let probed = await waitUntil { probe.calls == 1 }
        XCTAssertTrue(probed, "the server is probed at 3 s")
        clock.advance(by: 4.9)
        await pause()
        XCTAssertFalse(outcome.done, "the probe has 5 s")

        clock.advance(by: 0.1)
        let ended = await waitUntil { outcome.done }
        XCTAssertTrue(ended)
        XCTAssertEqual(outcome.error as? ServerUnreachableError, ServerUnreachableError(serverName: "Box"))
        XCTAssertEqual((outcome.error as? LocalizedError)?.errorDescription, "Can't reach Box.")
        let cancelled = await waitUntil { operation.cancelled }
        XCTAssertTrue(cancelled, "the request is cancelled, not left hanging")
        XCTAssertEqual(reachability.verdict, .unreachable)
    }

    func testASlowRequestRunsOnWhileTheServerAnswersItsProbes() async {
        let clock = SteppedClock()
        let probe = ScriptedProbe(.answer(200))
        let reachability = ServerReachability(serverName: "Box", clock: clock, probe: probe.run)
        let operation = HangingOperation()
        let outcome = RequestOutcome()
        Task { await outcome.record { try await reachability.guarded { try await operation.run() } } }
        _ = await waitUntil { operation.started }

        clock.advance(by: 3)
        let answered = await waitUntil { reachability.verdict == .reachable }
        XCTAssertTrue(answered)
        XCTAssertEqual(probe.calls, 1)
        clock.advance(by: 4.9)
        await pause()
        XCTAssertEqual(probe.calls, 1, "checked again only after 5 s of quiet")
        clock.advance(by: 0.1)
        let again = await waitUntil { probe.calls == 2 }
        XCTAssertTrue(again)

        operation.finish(42)
        let ended = await waitUntil { outcome.done }
        XCTAssertTrue(ended)
        XCTAssertEqual(outcome.value, 42, "a slow answer is not an unreachable server")
        XCTAssertNil(outcome.error)
        XCTAssertFalse(operation.cancelled)
    }

    func testAnAnswerFromAnywhereCountsForAWatchedRequest() async {
        let clock = SteppedClock()
        let probe = ScriptedProbe(.silent)
        let reachability = ServerReachability(serverName: "Box", clock: clock, probe: probe.run)
        let operation = HangingOperation()
        let outcome = RequestOutcome()
        let caller = Task { await outcome.record { try await reachability.guarded { try await operation.run() } } }
        _ = await waitUntil { operation.started }

        clock.advance(by: 2)
        reachability.noteAnswer()   // a frame on the session's socket, say
        clock.advance(by: 1)
        await pause()
        XCTAssertEqual(probe.calls, 0, "the server answered 1 s ago")
        clock.advance(by: 3.9)
        await pause()
        XCTAssertEqual(probe.calls, 0)
        clock.advance(by: 0.1)
        let probed = await waitUntil { probe.calls == 1 }
        XCTAssertTrue(probed, "after 5 s of quiet it is checked")

        // The caller gives up: the request is cancelled and ends with its own error.
        caller.cancel()
        let ended = await waitUntil { outcome.done }
        XCTAssertTrue(ended)
        XCTAssertTrue(outcome.error is CancellationError)
        XCTAssertTrue(operation.cancelled)
    }

    func testARequestRightAfterAnUnansweredProbeFailsAtOnceThenProbesFirst() async {
        let clock = SteppedClock()
        let probe = ScriptedProbe(.fail)
        let reachability = ServerReachability(serverName: "Box", clock: clock, probe: probe.run)
        let failed = await reachability.probe()
        XCTAssertNil(failed)
        XCTAssertEqual(reachability.verdict, .unreachable)

        let first = HangingOperation()
        let quick = RequestOutcome()
        await quick.record { try await reachability.guarded { try await first.run() } }
        XCTAssertTrue(quick.error is ServerUnreachableError, "failed at once")
        XCTAssertFalse(first.started, "without starting a request that can only hang")
        XCTAssertEqual(probe.calls, 1, "and without another probe")

        clock.advance(by: 2)
        probe.mode = .answer(200)
        let second = HangingOperation()
        let later = RequestOutcome()
        Task { await later.record { try await reachability.guarded { try await second.run() } } }
        let started = await waitUntil { second.started }
        XCTAssertTrue(started, "2 s later it probed first, and the server answered")
        XCTAssertEqual(probe.calls, 2)
        second.finish(7)
        _ = await waitUntil { later.done }
        XCTAssertEqual(later.value, 7)
    }

    // MARK: - Waiting for the server

    func testWaitingForTheServerProbesItEveryFewSecondsUntilItAnswers() async {
        let clock = SteppedClock()
        let probe = ScriptedProbe(.fail)
        let reachability = ServerReachability(serverName: "Box", clock: clock, probe: probe.run)
        _ = await reachability.probe()
        let back = Flag()
        Task {
            await reachability.waitUntilReachable()
            back.set()
        }
        await pause()
        XCTAssertEqual(probe.calls, 1)
        clock.advance(by: 1)
        let second = await waitUntil { probe.calls == 2 }
        XCTAssertTrue(second, "probed again after 1 s")
        await pause()
        clock.advance(by: 1.9)
        await pause()
        XCTAssertEqual(probe.calls, 2)
        clock.advance(by: 0.1)
        let third = await waitUntil { probe.calls == 3 }
        XCTAssertTrue(third, "then after 2 s")
        await pause()

        probe.mode = .answer(204)
        clock.advance(by: 3)
        let answered = await waitUntil { back.isSet }
        XCTAssertTrue(answered, "the first answer wakes what waits")
        XCTAssertEqual(probe.calls, 4)
        XCTAssertEqual(reachability.verdict, .reachable)
        clock.advance(by: 30)
        await pause()
        XCTAssertEqual(probe.calls, 4, "nothing waits: no more probes")
    }

    func testNothingWaitsForAServerThatIsNotKnownDown() async {
        let reachability = ServerReachability(serverName: "Box", clock: SteppedClock(), probe: { nil })
        let back = Flag()
        Task {
            await reachability.waitUntilReachable()
            back.set()
        }
        let returned = await waitUntil { back.isSet }
        XCTAssertTrue(returned)
    }

    func testANetworkChangeProbesAServerSomethingWaitsForAtOnce() async {
        let clock = SteppedClock()
        let probe = ScriptedProbe(.fail)
        let reachability = ServerReachability(serverName: "Box", clock: clock, probe: probe.run)
        _ = await reachability.probe()
        _ = await reachability.probe()
        _ = await reachability.probe()
        let waiter = Task { await reachability.waitUntilReachable() }
        await pause()
        XCTAssertEqual(probe.calls, 3, "the next probe waits out its pause")

        probe.mode = .answer(200)
        reachability.networkChanged()
        let probed = await waitUntil { probe.calls == 4 }
        XCTAssertTrue(probed, "probed at once on the new path")
        await waiter.value
        XCTAssertEqual(reachability.verdict, .reachable)
    }

    func testOneProbeAtATimeAndEveryCallerGetsItsAnswer() async {
        let probe = ScriptedProbe(.silent)
        let reachability = ServerReachability(serverName: "Box", clock: SteppedClock(), probe: probe.run)
        let first = Task { await reachability.probe() }
        let second = Task { await reachability.probe() }
        _ = await waitUntil { probe.calls == 1 }
        await pause()
        XCTAssertEqual(probe.calls, 1)
        probe.release(401)
        let a = await first.value
        let b = await second.value
        XCTAssertEqual(a, 401)
        XCTAssertEqual(b, 401)
        XCTAssertEqual(reachability.verdict, .reachable, "any status is an answer")
    }

    func testObserversHearEveryChangeOnTheMainActor() async {
        let reachability = ServerReachability(serverName: "Box", clock: SteppedClock(), probe: { nil })
        let seen = Recorder()
        let token = reachability.observe { seen.append(reachability.verdict) }
        _ = await reachability.probe()
        let first = await waitUntil { seen.values.count == 1 }
        XCTAssertTrue(first)
        reachability.noteAnswer()
        reachability.noteAnswer()
        let heard = await waitUntil { seen.values.count == 2 }
        XCTAssertTrue(heard)
        await pause()
        XCTAssertEqual(seen.values, [.unreachable, .reachable], "changes only")
        withExtendedLifetime(token) {}
    }

    // MARK: - Shared reads

    func testACallerGivenUpStopsWaitingForATaskItSharesWhileTheTaskRunsOn() async {
        let shared = Task<Int, Error> {
            try await Task.sleep(for: .milliseconds(500))
            return 5
        }
        let caller = Task { try await shared.valueUnlessCancelled() }
        try? await Task.sleep(for: .milliseconds(50))
        let started = Date()
        caller.cancel()
        let result = await caller.result
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.3, "it stopped waiting at once")
        if case .failure(let error) = result {
            XCTAssertTrue(error is CancellationError)
        } else {
            XCTFail("expected a cancellation, got \(result)")
        }
        let value = try? await shared.value
        XCTAssertEqual(value, 5, "the task ran on for the others")
        let again = try? await shared.valueUnlessCancelled()
        XCTAssertEqual(again, 5)
    }

    // MARK: - Messages

    func testAnUnsentMessageSaysItWaitsForTheServer() {
        let failure = SendFailure.next(after: ServerUnreachableError(serverName: "Box"), previous: nil)
        XCTAssertEqual(failure.reason, .network, "stored like any network failure")
        XCTAssertTrue(failure.autoRetry)
        XCTAssertEqual(failure.label(unreachableServer: "Box"), "Can't reach Box — will send when it's back")
        XCTAssertEqual(failure.label(unreachableServer: nil), "Connection lost — will resend")
        let refused = SendFailure(reason: .rejected, autoRetry: false, attempts: 1)
        XCTAssertEqual(refused.label(unreachableServer: "Box"), "Refused by the server")
    }

    // MARK: - Helpers

    private func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return condition()
    }

    /// Lets tasks that are ready run.
    private func pause() async {
        try? await Task.sleep(for: .milliseconds(60))
    }
}

/// Time that moves only when the test says.
private final class SteppedClock: LivenessClock, @unchecked Sendable {
    private final class Timer: LivenessTimer, @unchecked Sendable {
        let at: TimeInterval
        let work: @Sendable () -> Void
        private let lock = NSLock()
        private var cancelled = false
        init(at: TimeInterval, work: @escaping @Sendable () -> Void) {
            self.at = at
            self.work = work
        }
        var isCancelled: Bool { lock.withLock { cancelled } }
        func cancel() { lock.withLock { cancelled = true } }
    }

    private let lock = NSLock()
    private var current: TimeInterval = 0
    private var timers: [Timer] = []

    var now: TimeInterval { lock.withLock { current } }

    func schedule(after delay: TimeInterval, _ work: @escaping @Sendable () -> Void) -> any LivenessTimer {
        lock.withLock {
            let timer = Timer(at: current + max(0, delay), work: work)
            timers.append(timer)
            return timer
        }
    }

    /// Move time on, running each timer that falls due, in order.
    func advance(by seconds: TimeInterval) {
        let target = now + seconds
        while let due = lock.withLock({ () -> Timer? in
            timers.removeAll { $0.isCancelled }
            guard let soonest = timers.filter({ $0.at <= target + 1e-9 }).min(by: { $0.at < $1.at }) else { return nil }
            timers.removeAll { $0 === soonest }
            current = max(current, soonest.at)
            return soonest
        }) {
            due.work()
        }
        lock.withLock { current = target }
    }
}

/// The health request, as the test scripts it.
private final class ScriptedProbe: @unchecked Sendable {
    enum Mode {
        /// Answers at once with this status.
        case answer(Int)
        /// Fails at once (a network error).
        case fail
        /// No answer until ``release(_:)``, or until it is given up.
        case silent
    }

    private let lock = NSLock()
    private var current: Mode
    private var count = 0
    private var waiting: [UUID: CheckedContinuation<Int?, Never>] = [:]

    init(_ mode: Mode) { current = mode }

    var mode: Mode {
        get { lock.withLock { current } }
        set { lock.withLock { current = newValue } }
    }

    var calls: Int { lock.withLock { count } }

    var run: ServerReachability.Probe {
        { [self] in await self.answer() }
    }

    private func answer() async -> Int? {
        let mode = lock.withLock { () -> Mode in
            count += 1
            return current
        }
        switch mode {
        case .answer(let status): return status
        case .fail: return nil
        case .silent:
            let id = UUID()
            return await withTaskCancellationHandler {
                await withCheckedContinuation { (continuation: CheckedContinuation<Int?, Never>) in
                    let cancelled = lock.withLock { () -> Bool in
                        if Task.isCancelled { return true }
                        waiting[id] = continuation
                        return false
                    }
                    if cancelled { continuation.resume(returning: nil) }
                }
            } onCancel: {
                lock.withLock { waiting.removeValue(forKey: id) }?.resume(returning: nil)
            }
        }
    }

    /// The silent calls so far get this answer.
    func release(_ status: Int?) {
        let all = lock.withLock { () -> [CheckedContinuation<Int?, Never>] in
            defer { waiting.removeAll() }
            return Array(waiting.values)
        }
        all.forEach { $0.resume(returning: status) }
    }
}

/// A request that waits until the test finishes it, or it is cancelled.
private final class HangingOperation: @unchecked Sendable {
    private let lock = NSLock()
    private var didStart = false
    private var wasCancelled = false
    private var continuation: CheckedContinuation<Int, Error>?

    var started: Bool { lock.withLock { didStart } }
    var cancelled: Bool { lock.withLock { wasCancelled } }

    func run() async throws -> Int {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Int, Error>) in
                let cancelled = lock.withLock { () -> Bool in
                    didStart = true
                    if Task.isCancelled {
                        wasCancelled = true
                        return true
                    }
                    self.continuation = continuation
                    return false
                }
                if cancelled { continuation.resume(throwing: CancellationError()) }
            }
        } onCancel: {
            let waiting = lock.withLock { () -> CheckedContinuation<Int, Error>? in
                wasCancelled = true
                defer { continuation = nil }
                return continuation
            }
            waiting?.resume(throwing: CancellationError())
        }
    }

    func finish(_ value: Int) {
        let waiting = lock.withLock { () -> CheckedContinuation<Int, Error>? in
            defer { continuation = nil }
            return continuation
        }
        waiting?.resume(returning: value)
    }
}

/// What a watched request ended with.
private final class RequestOutcome: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Result<Int, Error>?

    var done: Bool { lock.withLock { result != nil } }
    var value: Int? { lock.withLock { try? result?.get() } }
    var error: Error? {
        lock.withLock {
            if case .failure(let error)? = result { return error }
            return nil
        }
    }

    func record(_ body: () async throws -> Int) async {
        let ended: Result<Int, Error>
        do { ended = .success(try await body()) } catch { ended = .failure(error) }
        lock.withLock { result = ended }
    }
}

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
}

private final class Recorder: @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [ServerReachability.Verdict] = []
    var values: [ServerReachability.Verdict] { lock.withLock { seen } }
    func append(_ verdict: ServerReachability.Verdict) { lock.withLock { seen.append(verdict) } }
}
