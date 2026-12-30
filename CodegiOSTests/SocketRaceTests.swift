import XCTest
@testable import Codeg

/// Attempts that overlap (``SocketRace``) and their pace over an outage
/// (``StreamRetryPace``), as rules on their own.
final class SocketRaceTests: XCTestCase {

    /// Run `race` from `start` to `end`, taking note of what it does and when.
    private func run(_ race: inout SocketRace, from start: TimeInterval, to end: TimeInterval)
        -> [(at: TimeInterval, action: SocketRace.Action)] {
        var out: [(TimeInterval, SocketRace.Action)] = []
        var now = start
        while now <= end {
            let action = race.next(now: now)
            if action == .wait {
                now = race.nextCheckAt()
                continue
            }
            out.append((now, action))
            if action == .giveUp { break }
        }
        return out
    }

    private func openings(_ log: [(at: TimeInterval, action: SocketRace.Action)]) -> [TimeInterval] {
        log.compactMap { entry in
            if case .open = entry.action { return entry.at }
            return nil
        }
    }

    // MARK: - The pace

    func testAttemptsSlowDownOverALongOutage() {
        var pace = StreamRetryPace()
        XCTAssertEqual(pace.nextAttempt(now: 100), 100, "the first at once")
        var now: TimeInterval = 100
        var times: [TimeInterval] = []
        while now < 100 + 400 {
            pace.attempted(at: now)
            times.append(now - 100)
            now = pace.nextAttempt(now: now)
        }
        XCTAssertEqual(Array(times.prefix(4)), [0, 1.5, 3, 4.5])
        XCTAssertEqual(times.filter { $0 < 60 }.count, 40, "every 1.5 s in the first minute")
        XCTAssertEqual(times.filter { $0 >= 60 && $0 < 300 }.count, 48, "then every 5 s until the fifth")
        XCTAssertEqual(times.filter { $0 >= 300 }.count, 7, "then every 15 s")
    }

    func testAFreshStartBeginsTheFastPhaseAgainAtOnce() {
        var pace = StreamRetryPace()
        pace.attempted(at: 0)
        pace.attempted(at: 400)
        XCTAssertEqual(pace.nextAttempt(now: 401), 415)
        pace.restart(at: 401)
        XCTAssertEqual(pace.nextAttempt(now: 401), 401)
        pace.attempted(at: 401)
        XCTAssertEqual(pace.nextAttempt(now: 401), 402.5)
    }

    func testASocketThatOpensAndDropsAgainIsNotReopenedWithoutAPause() {
        var pace = StreamRetryPace()
        pace.attempted(at: 10)
        pace.recovered()
        XCTAssertEqual(pace.nextAttempt(now: 10.4), 11.5)
        XCTAssertEqual(pace.nextAttempt(now: 60), 60, "one that worked for a while is, at once")
    }

    // MARK: - Opening

    func testAttemptsOverlapAndTheOldestKeepsItsTime() {
        var race = SocketRace(.opening, now: 0, firstID: 0, retry: StreamRetryPace())
        let log = run(&race, from: 0, to: 9)
        XCTAssertEqual(openings(log), [0, 1.5, 3, 4.5, 6, 7.5, 9])
        let dropped = log.compactMap { entry -> [Int]? in
            if case .open(_, let dropping) = entry.action { return dropping }
            return nil
        }
        XCTAssertEqual(dropped, [[], [], [], [1], [2], [3], [4]],
                       "three at a time: the second oldest gives way, the first keeps waiting")
        XCTAssertEqual(race.attempts.map(\.id), [0, 5, 6])
        XCTAssertEqual(race.next(now: 10), .drop([0]), "until its 10 s are up")
    }

    func testWithoutAPaceItEndsAfterTenSecondsOrWhenEveryAttemptFailed() {
        var hanging = SocketRace(.opening, now: 0, firstID: 0)
        let log = run(&hanging, from: 0, to: 60)
        XCTAssertEqual(log.last?.action, .giveUp)
        XCTAssertEqual(log.last?.at, 10)
        XCTAssertEqual(log.first { $0.action == .probe }?.at, 3, "the server is asked over HTTP once")

        var refused = SocketRace(.opening, now: 0, firstID: 0)
        XCTAssertEqual(refused.next(now: 0), .open(id: 0, dropping: []))
        refused.failed(0)
        XCTAssertEqual(refused.next(now: 0.1), .giveUp)
    }

    func testWithAPaceItNeverEnds() {
        var race = SocketRace(.opening, now: 0, firstID: 0, retry: StreamRetryPace())
        XCTAssertEqual(race.next(now: 0), .open(id: 0, dropping: []))
        race.failed(0)
        XCTAssertEqual(race.next(now: 0.1), .wait, "refused: the next goes at its pace")
        XCTAssertEqual(race.nextCheckAt(), 1.5)
        let log = run(&race, from: 0.1, to: 3_600)
        XCTAssertFalse(log.contains { $0.action == .giveUp })
        XCTAssertEqual(openings(log).last.map { $0 > 3_580 }, true)
        XCTAssertLessThanOrEqual(race.attempts.count, 3)
        XCTAssertFalse(race.endsWhenUnreachable)
    }

    func testAttemptsOfTheSlowPhasesAlsoGetTheirTenSeconds() {
        var pace = StreamRetryPace()
        pace.attempted(at: 0)
        pace.attempted(at: 295)
        var race = SocketRace(.opening, now: 300, firstID: 0, retry: pace)
        let log = run(&race, from: 300, to: 340)
        XCTAssertEqual(openings(log), [300, 315, 330])
        XCTAssertTrue(log.contains { $0.at == 310 && $0.action == .drop([0]) })
    }

    func testSomethingBetterMakesAnAttemptAtOnce() {
        var pace = StreamRetryPace()
        pace.attempted(at: 0)
        pace.attempted(at: 400)
        var race = SocketRace(.opening, now: 401, firstID: 0, retry: pace)
        XCTAssertEqual(race.next(now: 401), .wait)
        XCTAssertGreaterThan(race.nextCheckAt(), 401)
        race.retryNow(now: 402)
        XCTAssertEqual(race.next(now: 402), .open(id: 0, dropping: []))
        XCTAssertEqual(openings(run(&race, from: 402, to: 406)), [403.5, 405], "and the fast phase again")
    }

    // MARK: - Beside a late socket

    func testAtMostTwoGoBesideALateSocketAndItGivesUpAfterSixSeconds() {
        var race = SocketRace(.beside, now: 0, firstID: 1)
        let log = run(&race, from: 0, to: 60)
        XCTAssertEqual(openings(log), [0, 1.5])
        XCTAssertEqual(log.first { $0.action == .probe }?.at, 1.5)
        XCTAssertEqual(log.last?.action, .giveUp)
        XCTAssertEqual(log.last?.at, 6)
    }

    func testOneThatOpenedHoldsTheNextBackAndIsGivenTime() {
        var race = SocketRace(.beside, now: 0, firstID: 1)
        XCTAssertEqual(race.next(now: 0), .open(id: 1, dropping: []))
        race.heard(1, now: 0.6, patience: 6)
        XCTAssertFalse(race.endsWhenUnreachable)
        let log = run(&race, from: 0.6, to: 60)
        XCTAssertEqual(openings(log), [6.6, 16.6, 26.6],
                       "it owes its answer for 6 s: another next to it, each with its 10 s to open")
        XCTAssertNil(log.first { $0.action == .probe }, "the server answers, nothing to ask")
        XCTAssertEqual(log.last?.action, .giveUp)
        XCTAssertEqual(log.last?.at, 30.6, "a large frame may take its time on a slow line")
    }

    func testANetworkChangeOpensOneMoreAtOnce() {
        var race = SocketRace(.beside, now: 0, firstID: 1)
        _ = run(&race, from: 0, to: 2)
        XCTAssertEqual(race.attempts.map(\.id), [1, 2])
        race.retryNow(now: 5)
        XCTAssertEqual(race.next(now: 5), .open(id: 3, dropping: [2]))
        let log = run(&race, from: 5, to: 60)
        XCTAssertEqual(log.last?.at, 11, "with its whole time again")
    }
}
