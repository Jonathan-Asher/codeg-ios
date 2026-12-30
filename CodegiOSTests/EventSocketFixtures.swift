import Foundation
import XCTest
@testable import Codeg

// What the event stream's tests run it on: sockets driven by hand and time
// that moves only when the test says.

/// Stands in for `URLSessionWebSocketTask`: frames and pongs by hand.
final class FakeEventSocket: EventSocket, @unchecked Sendable {
    typealias Receiver = @Sendable (Result<URLSessionWebSocketTask.Message, Error>) -> Void

    private let lock = NSLock()
    private var receiver: Receiver?
    private var pongs: [@Sendable (Error?) -> Void] = []
    private var pings = 0
    private var cancelled = false
    private var texts: [String] = []

    var pingCount: Int { lock.withLock { pings } }
    var isCancelled: Bool { lock.withLock { cancelled } }
    /// What the app sent, decoded.
    var sent: [[String: Any]] {
        lock.withLock { texts }.compactMap {
            try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any]
        }
    }
    var attaches: [[String: Any]] { sent.filter { $0["action"] as? String == "attach" } }

    func resume() {}
    func send(text: String) { lock.withLock { texts.append(text) } }

    func receive(_ completion: @escaping Receiver) {
        lock.withLock { receiver = completion }
    }

    func sendPing(_ pongReceived: @escaping @Sendable (Error?) -> Void) {
        lock.withLock {
            pongs.append(pongReceived)
            pings += 1
        }
    }

    /// As the real one does: what is still awaited fails.
    func cancel() {
        let first = lock.withLock { () -> Bool in
            defer { cancelled = true }
            return !cancelled
        }
        guard first else { return }
        answerPings(error: URLError(.cancelled))
        fail(URLError(.cancelled))
    }

    /// The server sends a frame.
    func deliver(_ text: String) { complete(.success(.string(text))) }
    func deliver(binary data: Data) { complete(.success(.data(data))) }

    /// The connection is lost.
    func fail(_ error: Error = URLError(.networkConnectionLost)) { complete(.failure(error)) }

    private func complete(_ result: Result<URLSessionWebSocketTask.Message, Error>) {
        let next = lock.withLock { () -> Receiver? in
            defer { receiver = nil }
            return receiver
        }
        next?(result)
    }

    /// The pings so far get their pongs (`error` nil) or fail.
    func answerPings(error: Error? = nil) {
        let waiting = lock.withLock { () -> [@Sendable (Error?) -> Void] in
            defer { pongs = [] }
            return pongs
        }
        waiting.forEach { $0(error) }
    }
}

/// Every socket a stream opened, in order.
final class FakeEventSockets: @unchecked Sendable {
    private let lock = NSLock()
    private var made: [FakeEventSocket] = []

    var all: [FakeEventSocket] { lock.withLock { made } }
    var count: Int { all.count }
    /// The ones not closed.
    var open: [FakeEventSocket] { all.filter { !$0.isCancelled } }
    subscript(_ index: Int) -> FakeEventSocket { all[index] }

    func make() -> FakeEventSocket {
        let socket = FakeEventSocket()
        lock.withLock { made.append(socket) }
        return socket
    }
}

/// Time that moves only when the test says.
final class ManualLivenessClock: LivenessClock, @unchecked Sendable {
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
            let timer = Timer(at: current + delay, work: work)
            timers.append(timer)
            return timer
        }
    }

    /// Move time on, running each timer that falls due, in order.
    func advance(by seconds: TimeInterval) {
        let target = now + seconds
        while let due = lock.withLock({ () -> Timer? in
            timers.removeAll { $0.isCancelled }
            guard let soonest = timers.filter({ $0.at <= target }).min(by: { $0.at < $1.at }) else { return nil }
            timers.removeAll { $0 === soonest }
            current = max(current, soonest.at)
            return soonest
        }) {
            due.work()
        }
        lock.withLock { current = target }
    }
}

/// What a stream handed on, read as it comes.
final class StreamLog: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [EventStream.Frame] = []

    init(_ stream: EventStream) {
        Task { [weak self] in
            for await frame in stream.frames { self?.add(frame) }
        }
    }

    private func add(_ frame: EventStream.Frame) { lock.withLock { entries.append(frame) } }

    var frames: [EventStream.Frame] { lock.withLock { entries } }
    var count: Int { frames.count }
    var readyCount: Int { frames.filter { if case .ready = $0 { return true } else { return false } }.count }

    var closedReason: String? {
        for case .closed(let reason) in frames { return reason ?? "closed" }
        return nil
    }

    /// The events handed on, alone or in a replay, by number.
    var eventNumbers: [UInt64] {
        frames.flatMap { frame -> [UInt64] in
            switch frame {
            case .event(let envelope): return [envelope.seq]
            case .replay(let events, _): return events.map(\.seq)
            default: return []
            }
        }
    }

    /// In short, for comparing: "ready", "snapshot", "replay(2)", "event", …
    var kinds: [String] {
        frames.map { frame in
            switch frame {
            case .ready: return "ready"
            case .snapshotHead: return "head"
            case .snapshot: return "snapshot"
            case .replay(let events, _): return "replay(\(events.count))"
            case .event: return "event"
            case .detached: return "detached"
            case .pong: return "pong"
            case .closed: return "closed"
            case .frameCut: return "cut"
            }
        }
    }
}

/// The server's frames, as text.
enum ServerFrame {
    static let ready = #"{"channel": "__ready__", "payload": {"instance": "a1", "seq": 12, "resumed": false}}"#
    /// An older server's.
    static let bareReady = #"{"channel": "__ready__", "payload": null}"#

    static func event(_ seq: UInt64, _ text: String = "x") -> String {
        #"{"type": "event", "subscription_id": "s", "envelope": \#(envelope(seq, text))}"#
    }

    static func envelope(_ seq: UInt64, _ text: String = "x") -> String {
        #"{"seq": \#(seq), "connection_id": "conn-1", "type": "content_delta", "text": \#(Fixtures.quoted(text))}"#
    }

    static func replay(_ seqs: [UInt64], upTo: UInt64) -> String {
        replay(seqs.map { envelope($0) }, upTo: upTo)
    }

    static func replay(_ envelopes: [String], upTo: UInt64) -> String {
        #"{"type": "replay", "subscription_id": "s", "connection_id": "conn-1", "events": [\#(envelopes.joined(separator: ", "))], "high_water_seq": \#(upTo)}"#
    }

    static func snapshot(_ seq: UInt64, head: Bool = false, liveText: String? = nil) -> String {
        let live = liveText.map {
            #", "live_message": {"id": "m", "role": "assistant", "content": [{"kind": "text", "text": \#(Fixtures.quoted($0))}]}"#
        } ?? ""
        return #"{"type": "\#(head ? "snapshot_head" : "snapshot")", "subscription_id": "s", "connection_id": "conn-1", "event_seq": \#(seq), "snapshot": {"connection_id": "conn-1", "status": "prompting", "event_seq": \#(seq)\#(live)}}"#
    }
}

/// Poll `condition` until it holds or `timeout` passes.
func holds(within timeout: TimeInterval = 5, _ condition: () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return condition()
}
