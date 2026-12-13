import Foundation

/// Changes the phone makes to a space's tabs, as the desktop's own windows
/// would: removing a session's tab (`save_space_tabs`, compare-and-set on the
/// space's version, read again and retried when another client saved first)
/// and adding one (`append_space_tabs`, which skips a session the space has
/// already). Moving is the two: added to the target first, then removed from
/// the source, so a failure in between leaves the session in both spaces,
/// never in neither.
enum SpaceTabEdits {
    /// The `origin` the phone's saves carry, so the desktop knows they aren't
    /// its own.
    static let origin = "ios"
    /// How many times a save is tried before giving up on a space another
    /// client keeps changing.
    static let attempts = 5

    // MARK: - Pure

    /// `tabs` without the tab on `conversationID`, positions renumbered in
    /// strip order; when the removed tab was the one in front, the tab after
    /// it (or before it, at the end) takes its place, as closing a tab does.
    /// Nil when no tab shows the session.
    static func removing(_ conversationID: Int, from tabs: [OpenedTab]) -> [OpenedTab]? {
        let ordered = SpaceTabsSnapshot(version: 0, tabs: tabs).ordered
        guard let index = ordered.firstIndex(where: { $0.conversationId == conversationID }) else { return nil }
        let wasActive = ordered[index].isActive
        var kept = ordered.filter { $0.conversationId != conversationID }
        if wasActive, !kept.isEmpty, !kept.contains(where: \.isActive) {
            kept[min(index, kept.count - 1)].isActive = true
        }
        for i in kept.indices { kept[i].position = i }
        return kept
    }

    /// A new tab on `conversation`: kept open (not a preview), not in front,
    /// at the end (the server places it), pinned when `anchored`.
    static func tab(for conversation: ConversationSummary, anchored: Bool = false) -> OpenedTab {
        OpenedTab(folderId: conversation.folderId, conversationId: conversation.id,
                  agentType: conversation.agentType, position: 0, isActive: false, isPinned: true,
                  isAnchored: anchored)
    }

    /// A new tab on a session just made (its folder and agent).
    static func tab(conversationID: Int, folderID: Int, agent: AgentType) -> OpenedTab {
        OpenedTab(folderId: folderID, conversationId: conversationID, agentType: agent, position: 0,
                  isActive: false, isPinned: true, isAnchored: false)
    }

    // MARK: - Against the server

    /// The space changed too often to save (another client kept saving).
    struct Conflict: LocalizedError, Equatable {
        var errorDescription: String? {
            String(localized: "The space kept changing on the computer. Try again in a moment.")
        }
    }

    /// Remove the tab on `conversationID` from space `spaceID`, starting from
    /// `known` (the set as last seen) when given. Returns the set after it.
    @discardableResult
    static func remove(_ conversationID: Int, from spaceID: Int, known: SpaceTabsSnapshot?,
                       client: CodegClient) async throws -> SpaceTabsSnapshot {
        var current: SpaceTabsSnapshot
        if let known { current = known } else { current = try await client.listSpaceTabs(spaceId: spaceID) }
        for _ in 0..<attempts {
            guard let next = removing(conversationID, from: current.tabs) else { return current }
            let outcome = try await client.saveSpaceTabs(spaceId: spaceID, tabs: next,
                                                         expectedVersion: current.version)
            current = SpaceTabsSnapshot(version: outcome.version, tabs: outcome.tabs)
            if outcome.accepted { return current }
        }
        throw Conflict()
    }

    /// Add a tab on `conversation` to space `spaceID`. Returns the set after it.
    @discardableResult
    static func add(_ conversation: ConversationSummary, to spaceID: Int, anchored: Bool = false,
                    client: CodegClient) async throws -> SpaceTabsSnapshot {
        try await client.appendSpaceTabs(spaceId: spaceID, tabs: [tab(for: conversation, anchored: anchored)])
    }

    /// Move `conversation`'s tab from `source` to `target`: added there first
    /// (keeping "Pin tab"), then removed here.
    static func move(_ conversation: ConversationSummary, from source: Int, to target: Int,
                     known: SpaceTabsSnapshot?, client: CodegClient)
        async throws -> (source: SpaceTabsSnapshot, target: SpaceTabsSnapshot) {
        let anchored = known?.tabs.first { $0.conversationId == conversation.id }?.isAnchored ?? false
        let added = try await add(conversation, to: target, anchored: anchored, client: client)
        let removed = try await remove(conversation.id, from: source, known: known, client: client)
        return (removed, added)
    }
}
