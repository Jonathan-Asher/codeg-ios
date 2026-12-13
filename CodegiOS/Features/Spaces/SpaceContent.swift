import Foundation

/// What one space page lists, from the space's tabs and the server's
/// session list: its sessions in the desktop's tab order, the tabs pinned
/// with "Pin tab" first. Tabs that aren't sessions (a file, settings…) are
/// skipped; a tab on a session the list doesn't have (yet) is counted as
/// missing.
///
/// The desktop's own tab groups (named, colored, folded) live on the
/// computer that made them, not on the server: other clients see the tabs
/// in their order, with each group's tabs kept together. So the phone shows
/// the pinned tabs, then the rest in that order.
struct SpacePageContent: Equatable {
    /// Tabs pinned to the start of the strip ("Pin tab").
    var pinned: [ConversationSummary] = []
    /// The other tabs, in strip order.
    var tabs: [ConversationSummary] = []
    /// Tabs on a session the list doesn't hold (not loaded yet, or deleted).
    var missing = 0
    /// Tabs that aren't sessions.
    var skipped = 0

    var all: [ConversationSummary] { pinned + tabs }
    var isEmpty: Bool { pinned.isEmpty && tabs.isEmpty }

    static func make(tabs: [OpenedTab], conversations: [Int: ConversationSummary]) -> SpacePageContent {
        var content = SpacePageContent()
        var seen = Set<Int>()
        let ordered = SpaceTabsSnapshot(version: 0, tabs: tabs).ordered
        for tab in ordered {
            guard let id = tab.conversationId else {
                content.skipped += 1
                continue
            }
            guard seen.insert(id).inserted else { continue }
            guard let conversation = conversations[id] else {
                content.missing += 1
                continue
            }
            if tab.isAnchored {
                content.pinned.append(conversation)
            } else {
                content.tabs.append(conversation)
            }
        }
        return content
    }
}

/// The server-wide view of which sessions the spaces hold.
enum SpaceMembership {
    /// The sessions some space (Default included) has a tab on.
    static func sessionsInAnySpace(_ tabs: [Int: SpaceTabsSnapshot]) -> Set<Int> {
        Set(tabs.values.flatMap { $0.tabs.compactMap(\.conversationId) })
    }

    /// The spaces with a tab on `conversationID`, by id.
    static func spaces(holding conversationID: Int, in tabs: [Int: SpaceTabsSnapshot]) -> Set<Int> {
        Set(tabs.compactMap { id, snapshot in
            snapshot.tabs.contains { $0.conversationId == conversationID } ? id : nil
        })
    }

    /// The sessions a page shows: its tabs' sessions, and on the Default
    /// page also every session no space holds.
    static func sessionIDs(page space: SpaceInfo, tabs: [Int: SpaceTabsSnapshot],
                           allSessions: [Int]) -> Set<Int> {
        var ids = Set(tabs[space.id]?.tabs.compactMap(\.conversationId) ?? [])
        if space.isDefault {
            let held = sessionsInAnySpace(tabs)
            ids.formUnion(allSessions.filter { !held.contains($0) })
        }
        return ids
    }

    /// The space a session's waiting item shows on: every space holding the
    /// session; one no space holds (or the list doesn't know) shows on the
    /// Default page.
    static func shows(item root: Int, on space: SpaceInfo, tabs: [Int: SpaceTabsSnapshot]) -> Bool {
        if tabs[space.id]?.tabs.contains(where: { $0.conversationId == root }) == true { return true }
        return space.isDefault && !sessionsInAnySpace(tabs).contains(root)
    }
}

/// The marks a space carries in the dots and the space list: how many of
/// its sessions are working, and how many wait for the user.
struct SpaceBadges: Equatable, Sendable {
    var running = 0
    var waiting = 0

    var hasWaiting: Bool { waiting > 0 }

    /// Over `sessions`: running per ``SessionActivity`` (working), waiting
    /// per the attention snapshot ("Needs you") or a waiting item.
    static func of(_ sessions: [ConversationSummary], attention: (Int) -> String?,
                   waitingRoots: Set<Int> = []) -> SpaceBadges {
        var badges = SpaceBadges()
        for conversation in sessions {
            let activity = SessionActivity.of(conversation, attention: attention(conversation.id))
            if case .working = activity { badges.running += 1 }
            if case .needsYou = activity {
                badges.waiting += 1
            } else if waitingRoots.contains(conversation.id) {
                badges.waiting += 1
            }
        }
        return badges
    }
}
