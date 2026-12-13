import Foundation

// MARK: - Pages

/// Which page of the Sessions pager: one space of one server, or (for a
/// server without spaces) its whole list.
struct SpacePageKey: Hashable, Codable, Sendable {
    let server: UUID
    /// Nil: the server's list as before spaces (a server that predates them,
    /// or one whose spaces aren't known yet).
    let space: Int?

    init(server: UUID, space: Int?) {
        self.server = server
        self.space = space
    }
}

/// One page of the pager, as plain data.
struct SpacePage: Identifiable, Hashable, Sendable {
    let server: ServerProfile
    /// Nil for a server's whole list (``SpacePageKey/space``).
    let space: SpaceInfo?

    var key: SpacePageKey { SpacePageKey(server: server.id, space: space?.id) }
    var id: SpacePageKey { key }
    var isList: Bool { space == nil }
    var isDefault: Bool { space?.isDefault ?? false }

    /// The page's title: the space's name, or the server's for its list.
    var title: String { space?.name ?? server.name }
    /// The space's stored color text.
    var colorText: String? { space?.color }
    var color: SpaceColor? { SpaceColors.parse(space?.color) }
}

/// Where a server's spaces stand, as the pager reads them.
struct ServerSpacesInfo: Equatable, Sendable {
    /// True once the server listed its spaces, false when it has none (an
    /// older server), nil while unknown.
    var supported: Bool?
    /// In the server's order.
    var spaces: [SpaceInfo] = []
}

enum SpacePaging {
    /// Every page, in order: the servers as the app lists them, each
    /// server's spaces in its own order (`sortOrder`). A server without
    /// spaces, or whose spaces aren't known yet, has one page: its list.
    static func pages(servers: [ServerProfile], info: (UUID) -> ServerSpacesInfo?) -> [SpacePage] {
        servers.flatMap { server -> [SpacePage] in
            let state = info(server.id)
            guard state?.supported == true, let spaces = state?.spaces, !spaces.isEmpty else {
                return [SpacePage(server: server, space: nil)]
            }
            return SpaceInfo.sorted(spaces).map { SpacePage(server: server, space: $0) }
        }
    }

    /// The page to show for `key` among `pages`: the page itself; for a page
    /// that's gone, the same server's Default space (its list became spaces,
    /// or the space was deleted), else its first page; else the first page.
    static func resolve(_ key: SpacePageKey?, in pages: [SpacePage]) -> SpacePageKey? {
        guard let key else { return pages.first?.key }
        if pages.contains(where: { $0.key == key }) { return key }
        let same = pages.filter { $0.server.id == key.server }
        if let fallback = same.first(where: \.isDefault) ?? same.first { return fallback.key }
        return pages.first?.key
    }

    /// The page a server shows when the pager comes to it from elsewhere
    /// (a notification, the server switcher): the one it showed last, else
    /// its Default space, else its first page.
    static func landing(server: UUID, remembered: SpacePageKey?, in pages: [SpacePage]) -> SpacePageKey? {
        if let remembered, remembered.server == server, pages.contains(where: { $0.key == remembered }) {
            return remembered
        }
        let same = pages.filter { $0.server.id == server }
        return (same.first(where: \.isDefault) ?? same.first)?.key
    }
}

// MARK: - The swipe

/// The pager's swipe, as codeg's desktop sidebar swipe decides it
/// (`src/lib/space-swipe/gesture.ts`): the page follows the finger 1:1, and
/// the lift goes on to the next page once the finger went 35% of the width
/// or flicked, and back otherwise. Past the first or last page the scroll
/// view's own rubber band applies and it always springs back.
///
/// Travel is positive toward the next page (the finger going left). Times
/// are milliseconds. Pure: the pager's scroll target behavior feeds it.
enum SpaceSwipe {
    /// Share of the width past which a lift goes on to the next page.
    static let commitFraction = 0.35
    /// A lift at least this fast (pt/ms) toward a page goes on to it…
    static let flickVelocity = 0.5
    /// …once the finger moved at least this share of the width.
    static let flickMinFraction = 0.04
    /// The samples that make the velocity at the lift: its last this many ms.
    static let velocityWindowMs = 90.0
    /// A finger that rested this long before lifting carries no velocity.
    static let restBeforeLiftMs = 60.0

    struct Sample: Equatable, Sendable {
        /// Milliseconds on any one clock.
        let at: Double
        /// The content offset, in points.
        let offset: Double
    }

    /// Velocity at `at`, pt/ms toward the next page, from the recent samples.
    static func velocity(_ samples: [Sample], at: Double) -> Double {
        guard let last = samples.last else { return 0 }
        if at - last.at > restBeforeLiftMs { return 0 }
        let recent = samples.filter { $0.at >= last.at - velocityWindowMs }
        guard recent.count >= 2, let first = recent.first else { return 0 }
        let span = last.at - first.at
        guard span > 0 else { return 0 }
        return (last.offset - first.offset) / span
    }

    /// The page a lift settles on.
    /// - Parameters:
    ///   - start: the page the drag began on.
    ///   - offset: the content offset at the lift (page `i` starts at `i * width`).
    ///   - velocity: pt/ms toward the next page at the lift.
    static func target(start: Int, offset: Double, width: Double, velocity: Double, count: Int) -> Int {
        guard count > 0 else { return 0 }
        let width = max(1, width)
        let position = offset / width
        let raw = position - Double(start)
        let direction: Int
        if raw > 0 { direction = 1 } else if raw < 0 { direction = -1 } else if velocity > 0 { direction = 1 }
        else if velocity < 0 { direction = -1 } else { return clamp(start, count) }
        // The page the finger is leaving in that direction (the start page,
        // unless it was dragged past a whole page).
        let from = direction > 0 ? Int(position.rounded(.down)) : Int(position.rounded(.up))
        let to = from + direction
        guard to >= 0, to < count else { return clamp(from, count) }
        let fraction = abs(position - Double(from))
        let toward = velocity * Double(direction)
        let far = fraction >= commitFraction
        // Far enough, unless flicked back; or not far but flicked on.
        let commit = far ? toward > -flickVelocity : (toward >= flickVelocity && abs(raw) >= flickMinFraction)
        return clamp(commit ? to : from, count)
    }

    private static func clamp(_ index: Int, _ count: Int) -> Int { min(max(0, index), count - 1) }
}
