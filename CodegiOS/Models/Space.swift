import Foundation

// MARK: - Spaces (codeg fork.278, `commands/spaces.rs`)

/// One space on a codeg server: a named, optionally colored set of open tabs
/// (`list_spaces`, `spaces://changed`). Every server has a Default space;
/// its set is the one older clients know as `list_opened_tabs`.
struct SpaceInfo: Codable, Hashable, Identifiable, Sendable {
    let id: Int
    var name: String
    /// The stored color text (``SpaceColor``), or nil for the app's look.
    var color: String?
    /// An emoji or a short string, or nil.
    var icon: String?
    var sortOrder: Int
    var isDefault: Bool
    /// The space's tab-set clock (for Default, `opened_tabs_version`).
    var tabsVersion: Int

    init(id: Int, name: String, color: String? = nil, icon: String? = nil, sortOrder: Int,
         isDefault: Bool = false, tabsVersion: Int = 0) {
        self.id = id
        self.name = name
        self.color = color
        self.icon = icon
        self.sortOrder = sortOrder
        self.isDefault = isDefault
        self.tabsVersion = tabsVersion
    }

    /// The icon as shown: trimmed, nil when empty.
    var trimmedIcon: String? {
        let trimmed = icon?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    /// The server's order: `sortOrder`, then id (the desktop's `sortSpaces`).
    static func sorted(_ spaces: [SpaceInfo]) -> [SpaceInfo] {
        spaces.sorted { $0.sortOrder != $1.sortOrder ? $0.sortOrder < $1.sortOrder : $0.id < $1.id }
    }
}

/// One persisted tab of a space (`OpenedTab`, snake_case on the wire in both
/// directions). A tab without a conversation (a file, settings…) is kept as
/// it is, but no page shows it.
struct OpenedTab: Codable, Hashable, Sendable {
    var id: Int
    var folderId: Int
    var conversationId: Int?
    var agentType: AgentType
    var position: Int
    var isActive: Bool
    /// Kept open: not the preview tab the next opened session replaces.
    var isPinned: Bool
    /// The tab strip's "Pin tab": shown first. False from a server that
    /// predates it.
    var isAnchored: Bool

    init(id: Int = 0, folderId: Int, conversationId: Int?, agentType: AgentType, position: Int,
         isActive: Bool = false, isPinned: Bool = true, isAnchored: Bool = false) {
        self.id = id
        self.folderId = folderId
        self.conversationId = conversationId
        self.agentType = agentType
        self.position = position
        self.isActive = isActive
        self.isPinned = isPinned
        self.isAnchored = isAnchored
    }

    /// Read after the decoder's snake_case conversion (`folder_id` → `folderId`).
    private enum CodingKeys: String, CodingKey {
        case id, folderId, conversationId, agentType, position, isActive, isPinned, isAnchored
    }

    /// Written as the server reads them: the request encoder converts no keys.
    private enum WireKeys: String, CodingKey {
        case id, folder_id, conversation_id, agent_type, position, is_active, is_pinned, is_anchored
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(Int.self, forKey: .id) ?? 0
        folderId = try c.decode(Int.self, forKey: .folderId)
        conversationId = try c.decodeIfPresent(Int.self, forKey: .conversationId)
        agentType = try c.decode(AgentType.self, forKey: .agentType)
        position = try c.decodeIfPresent(Int.self, forKey: .position) ?? 0
        isActive = try c.decodeIfPresent(Bool.self, forKey: .isActive) ?? false
        isPinned = try c.decodeIfPresent(Bool.self, forKey: .isPinned) ?? true
        isAnchored = try c.decodeIfPresent(Bool.self, forKey: .isAnchored) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: WireKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(folderId, forKey: .folder_id)
        try c.encode(conversationId, forKey: .conversation_id)
        try c.encode(agentType, forKey: .agent_type)
        try c.encode(position, forKey: .position)
        try c.encode(isActive, forKey: .is_active)
        try c.encode(isPinned, forKey: .is_pinned)
        try c.encode(isAnchored, forKey: .is_anchored)
    }

    /// Whether this tab shows `conversationID` of `agent` (a tab's identity
    /// on every client includes its agent).
    func shows(_ conversationID: Int, agent: AgentType) -> Bool {
        conversationId == conversationID && agentType == agent
    }
}

/// A space's persisted tab set and its version (`list_space_tabs`,
/// `append_space_tabs`).
struct SpaceTabsSnapshot: Codable, Hashable, Sendable {
    var version: Int
    var tabs: [OpenedTab]

    init(version: Int, tabs: [OpenedTab]) {
        self.version = version
        self.tabs = tabs
    }

    private enum CodingKeys: String, CodingKey { case version, tabs, items }

    /// `tabs`, or `items` as `list_opened_tabs` names the list.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 0
        tabs = try c.decodeIfPresent([OpenedTab].self, forKey: .tabs)
            ?? c.decodeIfPresent([OpenedTab].self, forKey: .items) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(version, forKey: .version)
        try c.encode(tabs, forKey: .tabs)
    }

    /// The tabs in strip order (`position`, then id).
    var ordered: [OpenedTab] {
        tabs.sorted { $0.position != $1.position ? $0.position < $1.position : $0.id < $1.id }
    }
}

/// `save_space_tabs`'s answer: whether the compare-and-set took, the version
/// after it, and the set as the server holds it (the current truth when it
/// didn't take).
struct SaveTabsOutcome: Decodable, Sendable {
    let accepted: Bool
    let version: Int
    let tabs: [OpenedTab]
}

/// `delete_space`'s answer: how many of its tabs were closed with it.
struct DeleteSpaceResult: Decodable, Sendable {
    let closedTabs: Int
}

// MARK: - Change events

/// `spaces://changed`: the whole list after any create, edit, reorder or
/// delete.
struct SpacesChangedEvent: Decodable, Sendable {
    let spaces: [SpaceInfo]
}

/// `space-tabs://changed` (any space but Default) and `tabs://changed`
/// (Default, without `spaceId`): a space's whole new tab set.
struct SpaceTabsChangedEvent: Decodable, Sendable {
    let spaceId: Int?
    let version: Int
    let origin: String?
    let tabs: [OpenedTab]

    private enum CodingKeys: String, CodingKey { case spaceId, version, origin, tabs }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        spaceId = try c.decodeIfPresent(Int.self, forKey: .spaceId)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 0
        origin = try c.decodeIfPresent(String.self, forKey: .origin)
        tabs = try c.decodeIfPresent([OpenedTab].self, forKey: .tabs) ?? []
    }
}

// MARK: - Request bodies

struct ListSpaceTabsBody: Encodable, Sendable {
    let spaceId: Int
}

struct SaveSpaceTabsBody: Encodable, Sendable {
    let spaceId: Int
    let tabs: [OpenedTab]
    let expectedVersion: Int
    let origin: String
}

struct AppendSpaceTabsBody: Encodable, Sendable {
    let spaceId: Int
    let tabs: [OpenedTab]
}

struct CreateSpaceBody: Encodable, Sendable {
    let name: String
    let color: String?
    let icon: String?
}

/// Absent fields are left alone; `""` clears `color` or `icon`.
struct UpdateSpaceBody: Encodable, Sendable {
    let id: Int
    var name: String?
    var color: String?
    var icon: String?

    private enum CodingKeys: String, CodingKey { case id, name, color, icon }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(name, forKey: .name)
        try c.encodeIfPresent(color, forKey: .color)
        try c.encodeIfPresent(icon, forKey: .icon)
    }
}

struct ReorderSpacesBody: Encodable, Sendable {
    let orderedIds: [Int]
}

struct SpaceIDBody: Encodable, Sendable {
    let id: Int
}
