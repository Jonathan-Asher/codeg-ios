import SwiftUI

/// A project/workspace on a codeg server (Rust `FolderDetail`). The iOS app
/// treats folders as a filter dimension under a server. A session connects in
/// its own `working_dir`, and in its folder's `path` where the server sends
/// none (``ConversationSummary/workingDirectory(folderPath:)``).
struct FolderDetail: Codable, Identifiable, Hashable, Sendable {
    let id: Int
    let name: String
    let path: String
    let gitBranch: String?
    let defaultAgentType: AgentType?
    let lastOpenedAt: Date
    let sortOrder: Int
    let color: String
    /// Root folder this one was created under (worktree folders only); `nil` for
    /// a top-level folder. Drives the sidebar worktree-child hide and the branch
    /// switcher's root resolution. Decoded from `parent_id`; absent on older
    /// servers → `nil`.
    var parentId: Int?
    /// Server `kind`. `chat` scratch folders are hidden from the folder lists;
    /// `regular` is a user folder. Absent / unknown on older servers → `.regular`.
    var kind: FolderKind
    /// The desktop sidebar's folder group this folder sits in (`group_id`), or
    /// `nil`. The app shows no groups; it only needs this to tell whether the
    /// folder is archived through an archived group. Absent on older servers.
    var groupId: Int?
    /// This folder's own archive flag (`archived`). `nil` when the server
    /// predates archiving: nothing is archived then, and the app offers no
    /// Archive action — it behaves exactly as before. See ``FolderArchive``.
    var archived: Bool?

    private enum CodingKeys: String, CodingKey {
        case id, name, path, gitBranch, defaultAgentType, lastOpenedAt, sortOrder, color, parentId, kind
        case groupId, archived
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        path = try c.decode(String.self, forKey: .path)
        gitBranch = try c.decodeIfPresent(String.self, forKey: .gitBranch)
        defaultAgentType = try c.decodeIfPresent(AgentType.self, forKey: .defaultAgentType)
        lastOpenedAt = try c.decode(Date.self, forKey: .lastOpenedAt)
        sortOrder = try c.decode(Int.self, forKey: .sortOrder)
        color = try c.decode(String.self, forKey: .color)
        parentId = try c.decodeIfPresent(Int.self, forKey: .parentId)
        // Tolerate an absent key (older server) and an unknown value (lenient
        // `FolderKind` decode) — neither should fail the whole folder.
        kind = (try? c.decodeIfPresent(FolderKind.self, forKey: .kind)) ?? .regular
        groupId = try? c.decodeIfPresent(Int.self, forKey: .groupId)
        archived = try? c.decodeIfPresent(Bool.self, forKey: .archived)
    }

    /// Memberwise initializer (preserved for the few call sites that build a
    /// `FolderDetail` directly, e.g. previews/tests).
    init(
        id: Int, name: String, path: String, gitBranch: String?,
        defaultAgentType: AgentType?, lastOpenedAt: Date, sortOrder: Int,
        color: String, parentId: Int? = nil, kind: FolderKind = .regular,
        groupId: Int? = nil, archived: Bool? = nil
    ) {
        self.id = id
        self.name = name
        self.path = path
        self.gitBranch = gitBranch
        self.defaultAgentType = defaultAgentType
        self.lastOpenedAt = lastOpenedAt
        self.sortOrder = sortOrder
        self.color = color
        self.parentId = parentId
        self.kind = kind
        self.groupId = groupId
        self.archived = archived
    }

    /// True when this folder is a git worktree created under another folder.
    var isWorktree: Bool { parentId != nil }
}

/// A desktop sidebar folder group (Rust `FolderGroupDetail`, from
/// `list_folder_groups`). The app draws no groups; it reads them only so a
/// folder in an archived group counts as archived, as on the desktop.
struct FolderGroupDetail: Codable, Identifiable, Hashable, Sendable {
    let id: Int
    let name: String
    let color: String
    let sortOrder: Int
    /// `nil` when the server predates archiving.
    var archived: Bool?

    private enum CodingKeys: String, CodingKey {
        case id, name, color, sortOrder, archived
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        color = (try? c.decodeIfPresent(String.self, forKey: .color)) ?? "inherit"
        sortOrder = (try? c.decodeIfPresent(Int.self, forKey: .sortOrder)) ?? 0
        archived = try? c.decodeIfPresent(Bool.self, forKey: .archived)
    }

    init(id: Int, name: String, color: String = "inherit", sortOrder: Int = 0, archived: Bool? = nil) {
        self.id = id
        self.name = name
        self.color = color
        self.sortOrder = sortOrder
        self.archived = archived
    }
}

/// Folder classification (Rust `FolderKind`). `chat` folders back chat-mode
/// scratch dirs and are hidden from folder lists; `regular` is a user folder.
/// `.other` is the escape hatch for an unknown wire value.
enum FolderKind: String, Codable, Hashable, Sendable {
    case regular
    case chat
    case other = ""

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = FolderKind(rawValue: raw) ?? .other
    }
}

/// Lifecycle status of a conversation row. Stored as a free-form string on the
/// wire; modeled as an enum with an `.other` escape hatch.
enum ConversationStatus: String, Codable, Hashable, Sendable {
    case inProgress = "in_progress"
    case pendingReview = "pending_review"
    case completed = "completed"
    case cancelled = "cancelled"
    case other = ""

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = ConversationStatus(rawValue: raw) ?? .other
    }

    var label: LocalizedStringKey {
        switch self {
        case .inProgress: return "Running"
        case .pendingReview: return "Review"
        case .completed: return "Done"
        case .cancelled: return "Cancelled"
        case .other: return "—"
        }
    }

    var tint: Color {
        switch self {
        case .inProgress: return Color(red: 0.42, green: 0.78, blue: 0.95)
        case .pendingReview: return Theme.warning
        case .completed: return Color(red: 0.52, green: 0.82, blue: 0.56)
        case .cancelled: return Color.secondary
        case .other: return Color.secondary
        }
    }

    var isLive: Bool { self == .inProgress }

    /// The real statuses a user can assign from the actions menu (excludes the
    /// `.other` decode escape hatch), in the order the web client lists them.
    static let selectable: [ConversationStatus] = [.inProgress, .pendingReview, .completed, .cancelled]
}

/// Posted (no payload) whenever a conversation is mutated from the detail
/// screen — renamed, pinned, status-changed, or deleted. The session list is a
/// separate view model with no `onAppear` reload, so it observes this to refetch
/// instead of showing a stale title/status or a still-tappable deleted row.
extension Notification.Name {
    static let conversationsDidChange = Notification.Name("codeg.conversationsDidChange")
    /// Posted (no payload) when the folder set changes outside the normal poll —
    /// e.g. a worktree folder was just registered from the branch switcher. Folder-
    /// backed lists (Folders tab, Chats grouping) observe it to refetch promptly
    /// instead of waiting for the 25s pulse.
    static let foldersDidChange = Notification.Name("codeg.foldersDidChange")
}

/// A conversation/session persisted on a server (Rust `DbConversationSummary`).
struct ConversationSummary: Codable, Identifiable, Hashable, Sendable {
    let id: Int
    let folderId: Int
    /// `var` so the detail screen can optimistically reflect a rename before the
    /// server confirms (mirrors `pinnedAt`).
    var title: String?
    let agentType: AgentType
    /// `var` so a status change applies optimistically from the actions menu.
    var status: ConversationStatus
    let model: String?
    let gitBranch: String?
    let externalId: String?
    let messageCount: Int
    let createdAt: Date
    let updatedAt: Date
    /// When the user pinned this conversation (server `pinned_at`), or `nil` when
    /// not pinned. Servers that predate pinning (no field) decode to `nil`. A
    /// `var` so the list can optimistically flip it on a pin/unpin before the
    /// server confirms. Note: pinning does NOT bump `updatedAt` server-side — the
    /// "Pinned" group sorts by this timestamp instead.
    var pinnedAt: Date? = nil
    /// When the user archived this one session (server `archived_at`), or nil.
    /// Archived sessions leave the normal lists for a folded "Archived" row;
    /// search and links still open them. A `var` so an archive shows at once.
    var archivedAt: Date? = nil
    /// Whether the server sent `archived_at` at all (it always does, even as
    /// null, once it can archive a single session): an older server leaves
    /// this false, and the phone offers no Archive Session.
    var archiveReported: Bool = false

    // MARK: Fork fields (codeg `fork/solution-plan`)

    /// Where the latest turn stands (`turn_state`): running, interrupted, or
    /// nil for no turn. See `turnStateReported` for an older server.
    var turnState: ConversationTurnState? = nil
    /// Whether the server sent `turn_state` at all (even as null). A server
    /// that predates it leaves this false, and activity falls back to `status`.
    var turnStateReported: Bool = false
    /// The user marked this conversation critical (alerts when it sits idle).
    var critical: Bool = false
    /// Whether the server sent `critical` at all: it always does once it has
    /// critical sessions, so an older server leaves this false and the phone
    /// offers no Mark as Critical.
    var criticalReported: Bool = false
    /// A critical session also alerts when a working turn goes silent
    /// (`critical_stall`, on unless turned off).
    var criticalStall: Bool = true
    /// The delegating session of a sub-session (`parent_id`), nil otherwise.
    var parentId: Int? = nil
    /// The usage-limit pause, when the last turn stopped on the account's limit.
    var limitPause: LimitPause? = nil
    /// Whether the session continues by itself once the limit resets.
    var limitAutoContinue: Bool = true
    /// What stopped the last turn on a usage limit (`limit_reason`): the
    /// account's own limit, or the account pool with no account free. Kept
    /// once a pause ends without continuing; nil from an older server.
    var limitReason: LimitReason? = nil
    /// The mode / model / effort this conversation's session last ran with.
    /// The decoder converts dictionary keys from snake_case too, which would
    /// mangle config ids like `reasoning_effort`, so this is filled from the raw
    /// JSON afterwards (`ConversationSelectorState.patch`), never here.
    var selectorState: ConversationSelectorState? = nil
    /// What the session is doing in the background, from its live connection
    /// as of the list fetch (see ``ConversationBackground``). Nil when nothing,
    /// and always from a server that predates the field.
    var background: ConversationBackground? = nil
    /// When the user last opened this conversation on any client (fork
    /// `mark_conversations_viewed`). Nil when never, or from a server that
    /// predates it.
    var lastViewedAt: Date? = nil
    /// Talk is on for this conversation (`talk_mode`): the person talks with
    /// it by voice, from a phone. The desktop shows a Talk badge.
    var talkMode: Bool = false
    /// Whether the server sent `talk_mode` at all: a server that predates
    /// Talk leaves this false.
    var talkModeReported: Bool = false
    /// Where an agent session of this conversation runs (`working_dir`): its
    /// folder's path, or the folder it ran in when it was moved to another
    /// project without its files. Every connect uses it
    /// (``workingDirectory(folderPath:)``). Nil from a server that predates
    /// it.
    var workingDir: String? = nil
    /// What kind of row this is (`kind`): a `regular` session, or one of
    /// codeg's chat, loop or delegation rows. Nil from a server that
    /// predates it.
    var kind: ConversationKind? = nil

    /// What the lists order by: the later of the last activity and the last
    /// time the user opened the session, as the desktop's Recent section does.
    var recency: Date {
        guard let lastViewedAt, lastViewedAt > updatedAt else { return updatedAt }
        return lastViewedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, folderId, title, agentType, status, model, gitBranch, externalId
        case messageCount, createdAt, updatedAt, pinnedAt, archivedAt, lastViewedAt
        case turnState, critical, criticalStall, parentId, limitPause, limitAutoContinue, limitReason
        case background, talkMode
        case workingDir, kind
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        folderId = try c.decode(Int.self, forKey: .folderId)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        agentType = try c.decode(AgentType.self, forKey: .agentType)
        status = try c.decode(ConversationStatus.self, forKey: .status)
        model = try c.decodeIfPresent(String.self, forKey: .model)
        gitBranch = try c.decodeIfPresent(String.self, forKey: .gitBranch)
        externalId = try c.decodeIfPresent(String.self, forKey: .externalId)
        messageCount = try c.decode(Int.self, forKey: .messageCount)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
        pinnedAt = try c.decodeIfPresent(Date.self, forKey: .pinnedAt)
        archiveReported = c.contains(.archivedAt)
        archivedAt = (try? c.decodeIfPresent(Date.self, forKey: .archivedAt)) ?? nil
        // The fork fields are all lenient: an unknown value or shape must never
        // fail the whole conversation list.
        turnStateReported = c.contains(.turnState)
        turnState = (try? c.decodeIfPresent(ConversationTurnState.self, forKey: .turnState)) ?? nil
        criticalReported = c.contains(.critical)
        critical = (try? c.decodeIfPresent(Bool.self, forKey: .critical)) ?? false
        criticalStall = (try? c.decodeIfPresent(Bool.self, forKey: .criticalStall)) ?? true
        parentId = (try? c.decodeIfPresent(Int.self, forKey: .parentId)) ?? nil
        limitPause = (try? c.decodeIfPresent(LimitPause.self, forKey: .limitPause)) ?? nil
        limitAutoContinue = (try? c.decodeIfPresent(Bool.self, forKey: .limitAutoContinue)) ?? true
        limitReason = (try? c.decodeIfPresent(LimitReason.self, forKey: .limitReason)) ?? nil
        background = (try? c.decodeIfPresent(ConversationBackground.self, forKey: .background)) ?? nil
        lastViewedAt = (try? c.decodeIfPresent(Date.self, forKey: .lastViewedAt)) ?? nil
        talkModeReported = c.contains(.talkMode)
        talkMode = Self.talkMode(c)
        workingDir = (try? c.decodeIfPresent(String.self, forKey: .workingDir)) ?? nil
        kind = (try? c.decodeIfPresent(ConversationKind.self, forKey: .kind)) ?? nil
    }

    /// `talk_mode` as a flag, or as the stored state (`on`, `ending`): only
    /// `on` is Talk on.
    private static func talkMode(_ c: KeyedDecodingContainer<CodingKeys>) -> Bool {
        if let flag = (try? c.decodeIfPresent(Bool.self, forKey: .talkMode)) ?? nil { return flag }
        if let state = (try? c.decodeIfPresent(String.self, forKey: .talkMode)) ?? nil { return state == "on" }
        return false
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(folderId, forKey: .folderId)
        try c.encodeIfPresent(title, forKey: .title)
        try c.encode(agentType, forKey: .agentType)
        try c.encode(status.rawValue, forKey: .status)
        try c.encodeIfPresent(model, forKey: .model)
        try c.encodeIfPresent(gitBranch, forKey: .gitBranch)
        try c.encodeIfPresent(externalId, forKey: .externalId)
        try c.encode(messageCount, forKey: .messageCount)
        try c.encode(createdAt, forKey: .createdAt)
        try c.encode(updatedAt, forKey: .updatedAt)
        try c.encodeIfPresent(pinnedAt, forKey: .pinnedAt)
        if let archivedAt {
            try c.encode(archivedAt, forKey: .archivedAt)
        } else if archiveReported {
            // Keep "the server can archive sessions" in the saved copy.
            try c.encodeNil(forKey: .archivedAt)
        }
        if let turnState {
            try c.encode(turnState, forKey: .turnState)
        } else if turnStateReported {
            // Keep "the server sent turn_state: null" apart from "no field".
            try c.encodeNil(forKey: .turnState)
        }
        if criticalReported {
            try c.encode(critical, forKey: .critical)
            try c.encode(criticalStall, forKey: .criticalStall)
        }
        try c.encodeIfPresent(parentId, forKey: .parentId)
        try c.encodeIfPresent(limitPause, forKey: .limitPause)
        try c.encode(limitAutoContinue, forKey: .limitAutoContinue)
        try c.encodeIfPresent(limitReason, forKey: .limitReason)
        try c.encodeIfPresent(background, forKey: .background)
        try c.encodeIfPresent(lastViewedAt, forKey: .lastViewedAt)
        if talkModeReported { try c.encode(talkMode, forKey: .talkMode) }
        try c.encodeIfPresent(workingDir, forKey: .workingDir)
        try c.encodeIfPresent(kind, forKey: .kind)
    }

    /// Non-empty, trimmed user-provided title, or `nil` for an unnamed session.
    /// Render this verbatim (user data, never localized) and fall back to a
    /// localized "Untitled session" only when it is `nil`.
    var trimmedTitle: String? {
        guard let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return title
    }

    /// Plain-text title for search/filtering (NOT for localized display — use
    /// `trimmedTitle` + a literal fallback at the render site for that).
    var displayTitle: String { trimmedTitle ?? "Untitled session" }

    var isPinned: Bool { pinnedAt != nil }

    /// Archived on its own (``archivedAt``); not about its folder's archive.
    var isArchived: Bool { archivedAt != nil }

    /// The folder to connect an agent session of this conversation in: the
    /// server's `working_dir`, else `folderPath`, its folder's path (a server
    /// that predates `working_dir`). A session moved to another project
    /// without its files keeps running in the folder it ran in, which only
    /// `working_dir` knows.
    func workingDirectory(folderPath: String?) -> String? {
        if let workingDir, !workingDir.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return workingDir
        }
        return folderPath
    }
}

/// Rust `ConversationKind`: a `regular` session, a chat-mode session
/// (`chat`), a `loop` row or a delegation sub-session (`delegate`). `.other`
/// is the escape hatch for an unknown wire value.
enum ConversationKind: String, Codable, Hashable, Sendable {
    case regular
    case chat
    case loop
    case delegate
    case other = ""

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = ConversationKind(rawValue: raw) ?? .other
    }
}

/// Rust `ConversationTurnState`.
enum ConversationTurnState: String, Codable, Hashable, Sendable {
    case running
    case interrupted
}

/// Rust `ConversationLimitResume`: waiting for the reset (`scheduled`), the
/// continuation being sent (`claimed`), or its turn running (`continuing`).
enum LimitResumeState: String, Codable, Hashable, Sendable {
    case scheduled
    case claimed
    case continuing
    case other = ""

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = LimitResumeState(rawValue: raw) ?? .other
    }
}

/// Rust `ConversationLimitReason`: what stopped a turn on a usage limit.
enum LimitReason: String, Codable, Hashable, Sendable {
    /// The account's own usage limit ("You've hit your weekly limit").
    case usageLimit = "usage_limit"
    /// The local account pool (maxpool) had no account that could take the
    /// request: every one is at its limit.
    case poolCapacity = "pool_capacity"
}

/// A conversation paused by the account's usage limit (Rust `LimitPause`).
struct LimitPause: Codable, Hashable, Sendable {
    let resetsAt: Date
    let state: LimitResumeState
    let attempts: Int
    /// Why it waits, from the conversation's `limit_reason` (not part of
    /// the pause on the wire): an older server's pause reads as the
    /// account's own limit.
    var reason: LimitReason = .usageLimit

    private enum CodingKeys: String, CodingKey {
        case resetsAt, state, attempts
    }

    init(resetsAt: Date, state: LimitResumeState, attempts: Int = 0, reason: LimitReason = .usageLimit) {
        self.resetsAt = resetsAt
        self.state = state
        self.attempts = attempts
        self.reason = reason
    }

    /// Waiting on the account pool rather than on the account's own limit.
    var isPool: Bool { reason == .poolCapacity }

    /// Waiting for the reset: the continuation has not run yet (`scheduled`)
    /// or is being sent (`claimed`). A `continuing` pause reads as working.
    var isWaiting: Bool { state == .scheduled || state == .claimed }
}

/// The selector values one conversation's session runs with (Rust
/// `ConversationSelectorState`, camelCase on the wire): the ACP mode and the
/// config option values by option id (`model`, `effort`, `fast`, …).
struct ConversationSelectorState: Codable, Hashable, Sendable {
    var modeId: String?
    var configValues: [String: String]

    init(modeId: String? = nil, configValues: [String: String] = [:]) {
        self.modeId = modeId
        self.configValues = configValues
    }

    var isEmpty: Bool { (modeId ?? "").isEmpty && configValues.isEmpty }

    /// Read from a `JSONSerialization` object, which keeps keys verbatim.
    init?(raw: Any?) {
        guard let dict = raw as? [String: Any] else { return nil }
        modeId = dict["modeId"] as? String
        var values: [String: String] = [:]
        if let config = dict["configValues"] as? [String: Any] {
            for (key, value) in config {
                switch value {
                case let s as String: values[key] = s
                case let n as NSNumber:
                    values[key] = CFGetTypeID(n) == CFBooleanGetTypeID()
                        ? (n.boolValue ? "true" : "false") : n.stringValue
                default: break
                }
            }
        }
        configValues = values
        if isEmpty { return nil }
    }

    /// `selector_state` per conversation id, read from a raw response body: a
    /// summary list, a single summary, or a detail with a `summary`.
    static func index(from data: Data) -> [Int: ConversationSelectorState] {
        guard let root = try? JSONSerialization.jsonObject(with: data) else { return [:] }
        var out: [Int: ConversationSelectorState] = [:]
        func visit(_ object: Any) {
            guard let dict = object as? [String: Any] else { return }
            if let summary = dict["summary"] { visit(summary) }
            guard let id = (dict["id"] as? NSNumber)?.intValue,
                  let state = ConversationSelectorState(raw: dict["selector_state"]) else { return }
            out[id] = state
        }
        if let list = root as? [Any] { list.forEach(visit) } else { visit(root) }
        return out
    }

    /// Fill `selectorState` on summaries decoded from `data`.
    static func patch(_ summaries: [ConversationSummary], from data: Data) -> [ConversationSummary] {
        let states = index(from: data)
        guard !states.isEmpty else { return summaries }
        return summaries.map { summary in
            var s = summary
            s.selectorState = states[summary.id]
            return s
        }
    }

    /// Display rows: the effort-like and model values first, then the mode,
    /// then anything else, as (label, value).
    var displayItems: [(label: String, value: String)] {
        var items: [(String, String)] = []
        let preferred = ["model", "effort", "reasoning_effort", "thought_level", "fast"]
        for key in preferred {
            if let v = configValues[key], !v.isEmpty { items.append((Self.label(for: key), v)) }
        }
        if let mode = modeId, !mode.isEmpty { items.append(("Mode", mode)) }
        for key in configValues.keys.sorted() where !preferred.contains(key) {
            if let v = configValues[key], !v.isEmpty { items.append((Self.label(for: key), v)) }
        }
        return items
    }

    static func label(for key: String) -> String {
        switch key {
        case "model": return "Model"
        case "effort", "reasoning_effort", "thought_level": return "Effort"
        case "fast": return "Fast"
        default:
            let words = key.replacingOccurrences(of: "_", with: " ")
                .replacingOccurrences(of: "-", with: " ")
            return words.prefix(1).uppercased() + words.dropFirst()
        }
    }
}

/// Aggregate token/timing stats for a session (Rust `SessionStats`).
struct SessionStats: Codable, Hashable, Sendable {
    let totalUsage: TurnUsage?
    let totalTokens: Int?
    let totalDurationMs: Int
    let contextWindowUsedTokens: Int?
    let contextWindowMaxTokens: Int?
    let contextWindowUsagePercent: Double?
}

/// Full session detail incl. message history (Rust `DbConversationDetail`).
///
/// Asked for with a window (`tailTurns` or `fromIndex`), a codeg server that
/// knows the turn-window protocol sends only `turns[turnsOffset...]`, with the
/// four window fields set; every other field still describes the whole
/// transcript. An older server ignores the window and sends everything, with
/// the window fields absent.
struct ConversationDetail: Decodable, Sendable {
    var summary: ConversationSummary
    var turns: [MessageTurn]
    var sessionStats: SessionStats?
    var inFlightUserTurnId: String?
    /// Global index of `turns[0]` (window responses only).
    var turnsOffset: Int? = nil
    /// Turns in the whole transcript (window responses only).
    var turnsTotal: Int? = nil
    /// Fingerprint of the turns before `turnsOffset`, 16 hex digits (window
    /// responses only). See `TranscriptFingerprint`.
    var prefixHash: String? = nil
    /// The agent no longer has this session's history (codeg fork.230,
    /// `history_unavailable`): it opens read-only. Nil on every readable
    /// session, and from a server that predates it.
    var historyUnavailable: HistoryUnavailable? = nil

    /// Whether the server answered with the turn-window protocol.
    var isWindowed: Bool { turnsOffset != nil && turnsTotal != nil && prefixHash != nil }
}

extension ConversationDetail {
    private enum CodingKeys: String, CodingKey {
        case summary, turns, sessionStats, inFlightUserTurnId, turnsOffset, turnsTotal, prefixHash
        case historyUnavailable
    }

    /// As the synthesized decoding, and `history_unavailable` leniently: an
    /// odd value never costs the session its transcript.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        summary = try c.decode(ConversationSummary.self, forKey: .summary)
        turns = try c.decode([MessageTurn].self, forKey: .turns)
        sessionStats = try c.decodeIfPresent(SessionStats.self, forKey: .sessionStats)
        inFlightUserTurnId = try c.decodeIfPresent(String.self, forKey: .inFlightUserTurnId)
        turnsOffset = try c.decodeIfPresent(Int.self, forKey: .turnsOffset)
        turnsTotal = try c.decodeIfPresent(Int.self, forKey: .turnsTotal)
        prefixHash = try c.decodeIfPresent(String.self, forKey: .prefixHash)
        historyUnavailable = (try? c.decodeIfPresent(HistoryUnavailable.self, forKey: .historyUnavailable)) ?? nil
    }
}

/// One page of older history (`get_folder_conversation_turns`):
/// `turns[turnsOffset ..< turnsOffset + turns.count]`, ending just before the
/// `beforeIndex` asked for.
struct ConversationTurnsPage: Decodable, Sendable {
    let turns: [MessageTurn]
    let turnsOffset: Int
    let turnsTotal: Int
    /// Fingerprint of the turns before `turnsOffset`: the window's new one
    /// once this page is in front of it.
    let prefixHash: String
    /// Fingerprint of the turns before `beforeIndex`. It must equal the
    /// window's current one, or the history before the window was rewritten
    /// in between and the page doesn't join it.
    let prefixHashBeforeIndex: String
}

/// Returned by `acp_find_connection_for_conversation` when a live ACP
/// connection already owns a conversation.
struct ConversationConnectionInfo: Codable, Sendable {
    let connectionId: String
    let eventSeq: UInt64
}

/// `health` endpoint response — used to validate a server profile, and to
/// learn who the server is and what it offers (each field absent from a
/// server that predates it).
struct HealthResponse: Codable, Sendable {
    let status: String
    let version: String
    /// The instance's stable id: what a `codeg://session/<id>?server=` link
    /// it writes names it by.
    var instanceId: String? = nil
    /// The name the instance gives itself (`CODEG_INSTANCE_NAME`, or the
    /// computer's name).
    var instanceName: String? = nil
    /// History reads take `imagePreviews` (its version), and the server
    /// serves the full pictures behind them.
    var imagePreviews: Int? = nil
}
