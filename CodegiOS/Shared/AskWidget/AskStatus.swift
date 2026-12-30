import Foundation

/// The state of the user's work in a few numbers, which the widget shows while
/// nothing waits. They come from a program the user named on the server
/// (`get_work_status`, codeg fork `work_status.rs`): neither the server nor the
/// widget knows what they are about.
struct AskStatus: Codable, Hashable, Sendable {
    struct Day: Codable, Hashable, Sendable {
        let date: String
        let count: Int
    }

    struct Subject: Codable, Hashable, Sendable {
        let name: String
        let moving: Int
        let stalled: Int
        let liveToday: Int

        var open: Int { moving + stalled }
    }

    let asOf: Date
    let moving: Int
    let stalled: Int
    let liveToday: Int
    /// What went live on each of the last days, oldest first.
    let livePerDay: [Day]
    let subjects: [Subject]

    /// Older than this, the widget says how old.
    static let isOldAfter: TimeInterval = 3 * 60 * 60
    static let maxRows = 8

    /// The large size's rows: where the most is happening first. What there is
    /// no row for goes into one named `others`, so the rows still add up.
    func rows(others: String) -> [Subject] {
        let sorted = subjects.filter { $0.open + $0.liveToday > 0 }.sorted {
            ($0.moving + $0.liveToday, $0.stalled) > ($1.moving + $1.liveToday, $1.stalled)
        }
        guard sorted.count > Self.maxRows else { return sorted }
        let rest = sorted[(Self.maxRows - 1)...]
        return sorted.prefix(Self.maxRows - 1) + [Subject(
            name: others, moving: rest.reduce(0) { $0 + $1.moving }, stalled: rest.reduce(0) { $0 + $1.stalled },
            liveToday: rest.reduce(0) { $0 + $1.liveToday })]
    }
}

/// The server's answer. No program is set on most servers.
struct AskStatusAnswer: Decodable, Sendable {
    let configured: Bool
    let status: AskStatus?
}
