import Foundation

/// What the widget keeps between two renders: the last list it read, which
/// question it shows, a first tap waiting for its second, and what happened to
/// the last answer. Every page is a function of this, the saved servers and
/// the time (``AskPage/make(_:servers:now:)``).
struct AskMemory: Codable, Equatable, Sendable {
    struct List: Codable, Equatable, Sendable {
        var serverID: UUID
        var items: [AskItem]
        var fetchedAt: Date
    }

    /// The last work status a server sent.
    struct Status: Codable, Equatable, Sendable {
        var serverID: UUID
        var value: AskStatus
    }

    /// The first tap: this option of this question, not sent yet.
    struct Choice: Codable, Equatable, Sendable {
        var serverID: UUID
        var requestID: String
        var optionID: String
        var at: Date
    }

    /// What to say about the last answer.
    enum Outcome: Codable, Equatable, Sendable {
        case answered(String)
        /// It was no longer waiting when the answer was about to go out.
        case handledElsewhere
        /// It is still waiting.
        case notSent(Reason)
        /// It went out, and the connection broke before the server said
        /// whether it took it.
        case unsure
    }

    /// ``AskFailure``, storable.
    enum Reason: String, Codable, Sendable {
        case unreachable, signedOut, tooOld, refused

        init(_ error: Error) {
            switch error as? AskFailure {
            case .signedOut: self = .signedOut
            case .tooOld: self = .tooOld
            case .refused: self = .refused
            case .unreachable, .none: self = .unreachable
            }
        }
    }

    struct Notice: Codable, Equatable, Sendable {
        var outcome: Outcome
        var at: Date
    }

    var list: List?
    /// Shown while nothing waits.
    var status: Status?
    /// The item to show, when it isn't the oldest: the arrow, or the one after
    /// an answered one.
    var shownID: String?
    var choice: Choice?
    var notice: Notice?
    /// Why the last read failed; nil after one that worked.
    var failure: Reason?
    /// Questions answered from here, by their ``AskItem/requestID``: a second
    /// tap on a button that is already done changes nothing.
    var answered: [String] = []
    /// Until then the next render uses ``list`` as it is. Set by a tap, so the
    /// page changes at once instead of after a request.
    var renderAsIsUntil: Date?

    /// "Send answer" does nothing sooner than this after the first tap. It
    /// comes up where the first option was, so an accidental double tap would
    /// otherwise send.
    static let choiceSettles: TimeInterval = 1
    /// A first tap goes back to the question after this long.
    static let choiceHolds: TimeInterval = 2 * 60
    /// "Answered: …" shows this long.
    static let noticeHolds: TimeInterval = 60
    /// A list older than this says how old it is.
    static let listIsOld: TimeInterval = 60 * 60
    static let keepAnswered = 12

    /// The items of `serverID`, or none when the list is another server's.
    func items(of serverID: UUID) -> [AskItem] {
        list?.serverID == serverID ? list?.items ?? [] : []
    }

    /// Where the shown item is in `items`.
    func shownIndex(in items: [AskItem]) -> Int? {
        guard !items.isEmpty else { return nil }
        return items.firstIndex { $0.id == shownID } ?? 0
    }

    /// A list the server sent. Questions answered from here are left out: a
    /// read that began before the answer can end after it.
    mutating func received(_ all: [AskItem], from serverID: UUID, at now: Date) {
        let items = all.filter { !answered.contains($0.requestID) }
        list = List(serverID: serverID, items: items, fetchedAt: now)
        failure = nil
        if !items.contains(where: { $0.id == shownID }) { shownID = nil }
        if let choice, !items.contains(where: { $0.requestID == choice.requestID }) { self.choice = nil }
    }

    /// Forget what belongs to a server that isn't the current one.
    mutating func keepOnly(_ serverID: UUID) {
        if status?.serverID != serverID { status = nil }
        guard list != nil, list?.serverID != serverID else { return }
        list = nil
        shownID = nil
        choice = nil
        notice = nil
        failure = nil
        renderAsIsUntil = nil
    }

    mutating func markAnswered(_ requestID: String) {
        answered.removeAll { $0 == requestID }
        answered.append(requestID)
        answered = Array(answered.suffix(Self.keepAnswered))
    }
}

/// Where ``AskMemory`` is kept. The widget and its buttons run in the
/// extension, so its own defaults are enough.
final class AskMemoryStore: @unchecked Sendable {
    private let defaults: UserDefaults
    private let key = "codeg.askWidget.memory.v1"
    private let lock = NSLock()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> AskMemory {
        lock.withLock { read() }
    }

    @discardableResult
    func update<T>(_ change: (inout AskMemory) -> T) -> T {
        lock.withLock {
            var memory = read()
            let result = change(&memory)
            if let data = try? JSONEncoder().encode(memory) { defaults.set(data, forKey: key) }
            return result
        }
    }

    private func read() -> AskMemory {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(AskMemory.self, from: $0) } ?? AskMemory()
    }
}
