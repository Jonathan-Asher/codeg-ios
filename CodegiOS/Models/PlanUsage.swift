import Foundation

// Subscription usage as codeg's desktop Usage page reads it
// (`commands/plan_usage.rs`, `commands/usage_pool*.rs`,
// `commands/limit_resets.rs`). Times are epoch seconds. Fields an older
// server leaves out are optional, and every enum-like value stays a string so
// a word this app doesn't know yet still decodes.

// MARK: - Windows and snapshots

/// One limit window: Claude's `five_hour` / `seven_day` / `seven_day_<model>`,
/// Codex's `primary` / `secondary`, Grok's credit periods.
struct PlanUsageWindow: Decodable, Equatable, Sendable, Identifiable {
    let id: String
    /// `session`, `weekly`, `weekly_model` or `other`.
    let kind: String
    /// Short, language-neutral label from the server: `5h`, `7d`, `Fable`.
    let label: String
    /// 0–100.
    let usedPercent: Double
    let resetsAt: TimeInterval?
    let windowMinutes: Int?
    let observedAt: TimeInterval?

    init(id: String, kind: String, label: String, usedPercent: Double, resetsAt: TimeInterval?,
         windowMinutes: Int?, observedAt: TimeInterval?) {
        self.id = id
        self.kind = kind
        self.label = label
        self.usedPercent = usedPercent
        self.resetsAt = resetsAt
        self.windowMinutes = windowMinutes
        self.observedAt = observedAt
    }
}

/// Money or credits beside a provider's windows: Grok's pay-as-you-go
/// (`pay_as_you_go`) and prepaid credits (`prepaid`), Codex's purchased
/// credits (`credits`).
struct PlanUsageBalance: Decodable, Equatable, Sendable, Identifiable {
    let id: String
    /// `usd` or `credits`.
    let unit: String
    let remaining: Double?
    let used: Double?
    let limit: Double?
    let unlimited: Bool?
}

/// An agent's own reading of its plan limits.
struct PlanUsageSnapshot: Decodable, Equatable, Sendable {
    /// `claude_code`, `codex` or `grok`.
    let agent: String
    let windows: [PlanUsageWindow]
    let planLabel: String?
    /// `ok`, `warning`, `limited` or `overage`, when the source says.
    let status: String?
    let observedAt: TimeInterval
    /// `live`, `transcript`, `saved` or `asked`.
    let source: String
    let balances: [PlanUsageBalance]?
}

// MARK: - The account pool

/// An account's reserve: the pool stops sending it new requests at
/// `100 - percent` used of either window.
struct PoolReserve: Decodable, Equatable, Sendable {
    let percent: Double
    /// `fixed` or `dynamic`.
    let mode: String

    var isDynamic: Bool { mode == "dynamic" }
}

/// One reset grant of a pool account.
struct PoolResetGrant: Decodable, Equatable, Sendable, Identifiable {
    let id: String
    let label: String?
    /// `session`, `weekly`, `model_weekly`, `full` or `other`.
    let kind: String
    /// The model family whose own weekly limit a `model_weekly` grant refills.
    let model: String?
    /// The account's windows it refills; empty when that isn't known.
    let refills: [String]
    let count: Int
    let expiresAt: TimeInterval?
    let usableNow: Bool
    let requiresLimit: Bool
    let givesBackWeekly: Bool?
}

/// A pool account's resets, as the pool last listed them.
struct PoolResets: Decodable, Equatable, Sendable {
    let available: Int
    let grants: [PoolResetGrant]
    let nextGrantId: String?
    let cooldownUntil: TimeInterval?
    let eligible: Bool?
    let autoRedeem: Bool?
    let checkedAt: TimeInterval?
    let limitsReached: [String]?
    let atWall: Bool?
    let wall: [String]?
    let weeklyUtilization: Double?
    let weeklyRenewsAt: TimeInterval?
    let renewsSoon: Bool?
    let recommended: Bool?
    let recommendedGrantId: String?
    /// The pool's reason, in English.
    let advice: String?
}

/// The pool's estimate of where one window's use came from.
struct PoolWindowSources: Decodable, Equatable, Sendable {
    /// `estimated` or `learning`.
    let state: String
    let usedPercent: Double?
    let poolPercent: Double?
    let elsewherePercent: Double?
    let elsewhereLow: Double?
    let elsewhereHigh: Double?
    let evidencePercent: Double?
    /// `high`, `medium` or `low`.
    let confidence: String?
    let partial: Bool?
    let noPoolUse: Bool?
    let periodStart: TimeInterval?
}

struct PoolAccount: Decodable, Equatable, Sendable, Identifiable {
    let name: String
    let enabled: Bool
    /// `active`, `throttled`, `exhausted`, `error` or `unknown`.
    let status: String?
    /// `disabled`, `failing`, `exhausted`, `reserved`, `at_threshold`,
    /// `cooling_down` or `available`.
    let state: String
    let blockedUntil: TimeInterval?
    let serving: Bool
    let preferred: Bool
    let windows: [PlanUsageWindow]
    let probeFailures: Int?
    let probeErrorStatus: Int?
    let refreshFailed: Bool?
    let observedAt: TimeInterval?
    /// An API provider the pool also routes to, not a Claude subscription.
    let provider: Bool?
    /// Its place in the pool's order (lower serves first).
    let priority: Double?
    let reserve: PoolReserve?
    let resets: PoolResets?
    /// By window id. Looked up through ``sources(for:)``.
    let sources: [String: PoolWindowSources]?

    var id: String { name }
    var isProvider: Bool { provider == true }

    /// The pool's estimate for window `id`. The decoder may have turned a
    /// dictionary key like `seven_day` into `sevenDay`, so both are tried.
    func sources(for windowID: String) -> PoolWindowSources? {
        guard let sources else { return nil }
        return sources[windowID] ?? sources[PlanUsageWire.camelCased(windowID)]
    }
}

struct PlanUsagePool: Decodable, Equatable, Sendable {
    let kind: String?
    let agent: String
    let version: String?
    let accounts: [PoolAccount]
    let currentAccount: String?
    let preferredAccount: String?
    let routingMode: String?
    /// Percent of the 5-hour window at which the pool moves off an account.
    let switchThreshold: Double
    let exhausted: Bool
    let resumesAt: TimeInterval?
    let observedAt: TimeInterval?
    let checkedAt: TimeInterval
    /// The last ask failed (`error`); `accounts` is the reading before it.
    let stale: Bool
    /// `unreachable`, `timeout`, `unauthorized`, `http_status`,
    /// `invalid_response` or `config_unreadable`.
    let error: String?
    let errorStatus: Int?
    let resetsSupported: Bool?
    let resetClaimGuardSecs: Double?
}

/// `get_plan_usage`.
struct PlanUsageReport: Decodable, Equatable, Sendable {
    let snapshots: [PlanUsageSnapshot]
    let codexSessionsDir: String?
    let codexRolloutsFound: Bool?
    let pool: PlanUsagePool?

    func snapshot(_ agent: String) -> PlanUsageSnapshot? {
        snapshots.first { $0.agent == agent }
    }
}

// MARK: - Asked providers

/// How the newest ask of Grok went.
struct GrokUsageRead: Decodable, Equatable, Sendable {
    /// `ok`, `not_installed`, `not_signed_in`, `team_managed`,
    /// `unsupported` or `failed`.
    let state: String
    let message: String?
    let checkedAt: TimeInterval
    let snapshot: PlanUsageSnapshot?
}

struct AntigravityQuotaBucket: Decodable, Equatable, Sendable {
    let id: String
    /// `five_hour`, `weekly`, `daily`, `monthly` or `other`.
    let kind: String
    let window: String
    let label: String?
    /// 0–100; nil for a disabled bucket.
    let remainingPercent: Double?
    let resetsAt: TimeInterval?
    let disabled: Bool?
}

struct AntigravityQuotaGroup: Decodable, Equatable, Sendable {
    let name: String
    let description: String?
    let models: [String]?
    let buckets: [AntigravityQuotaBucket]
}

/// The newest ask of the Antigravity CLI (`agy usage`).
struct AntigravityQuotaRead: Decodable, Equatable, Sendable {
    /// `ok`, `not_installed`, `not_signed_in`, `api_key`, `unparsed` or
    /// `failed`.
    let state: String
    let message: String?
    let checkedAt: TimeInterval
    let groups: [AntigravityQuotaGroup]
    let rawLines: [String]?
    let command: String?
    let agentEnabled: Bool?
}

struct MistralPlanSettings: Decodable, Equatable, Sendable {
    let monthlyCreditsUsd: Double
    let billingDay: Int
}

struct MistralModelSpend: Decodable, Equatable, Sendable {
    let model: String
    let calls: Int?
    let inputTokens: Int
    let outputTokens: Int
    let cacheReadTokens: Int
    let cacheWriteTokens: Int
    let costUsd: Double?

    var tokens: Int { inputTokens + outputTokens + cacheReadTokens + cacheWriteTokens }
}

/// The billing month's Mistral spend through Pi, estimated from Pi's logs.
struct MistralPlanRead: Decodable, Equatable, Sendable {
    let settings: MistralPlanSettings
    let configured: Bool
    let periodStart: TimeInterval
    let resetsAt: TimeInterval
    let spentUsd: Double
    let usedPercent: Double?
    /// `ok`, `warning` (≥ 80% used) or `limited` (≥ 100%).
    let status: String
    let models: [MistralModelSpend]
    let unpricedTokens: Int
    let calls: Int
    let sessions: Int
    let lastUsedAt: TimeInterval?
    let previousPeriodCalls: Int
    let pricesAsOf: String
    let consoleUrl: String
    let checkedAt: TimeInterval?
}

/// What Mistral Vibe's own account read reported (`acp/mistral_vibe.rs`).
struct MistralVibeAllowance: Decodable, Equatable, Sendable {
    /// `ready`, `missing_key`, `unauthorized` or `unavailable`.
    let accountStatus: String?
    /// `chat` (a Vibe plan), `api` (a key billed per use) or `mistral_code`.
    let planKind: String?
    let planName: String?
    let planTitle: String?
    /// 0–100 of the month's Vibe allowance (past 100 with pay-as-you-go);
    /// nil when Mistral reported no allowance.
    let usedPercent: Double?
    /// When the allowance resets (epoch seconds).
    let resetsAt: TimeInterval?
    /// Use past 100% is billed instead of paused.
    let paygEnabled: Bool?
}

/// The newest ask of Mistral Vibe (`vibe-acp`'s `_account/read`, through an
/// empty session: no prompt, nothing billed).
struct MistralVibeUsageRead: Decodable, Equatable, Sendable {
    /// `ok`, `not_installed`, `not_signed_in`, `team_managed`, `unsupported`
    /// or `failed`.
    let state: String
    /// Why there are no numbers, for a state other than `ok`.
    let message: String?
    let checkedAt: TimeInterval
    /// What Vibe reported, also for a plan without an allowance (so the card
    /// can say which plan it is).
    let allowance: MistralVibeAllowance?
}

/// An agent codeg ran lately whose plan limits nothing reports.
struct UnreportedAgentUsage: Decodable, Equatable, Sendable, Identifiable {
    let agentType: String
    let tokens7d: Int
    let tokens30d: Int
    let sessions30d: Int
    let lastUsedAt: TimeInterval?

    var id: String { agentType }

    init(agentType: String, tokens7d: Int, tokens30d: Int, sessions30d: Int, lastUsedAt: TimeInterval?) {
        self.agentType = agentType
        self.tokens7d = tokens7d
        self.tokens30d = tokens30d
        self.sessions30d = sessions30d
        self.lastUsedAt = lastUsedAt
    }

    /// `tokens_7d` and the like: how `.convertFromSnakeCase` spells a part
    /// that starts with a digit isn't settled, so keys are matched without
    /// regard to case.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: PlanUsageWire.AnyKey.self)
        func key(_ name: String) -> PlanUsageWire.AnyKey? {
            container.allKeys.first { $0.stringValue.lowercased() == name.lowercased() }
        }
        func int(_ name: String) throws -> Int {
            guard let key = key(name) else { return 0 }
            if let value = try? container.decode(Int.self, forKey: key) { return value }
            let value = try container.decode(Double.self, forKey: key)
            return Int(value)
        }
        guard let typeKey = key("agentType") else {
            throw DecodingError.keyNotFound(PlanUsageWire.AnyKey(stringValue: "agent_type"),
                                            .init(codingPath: decoder.codingPath, debugDescription: "agent_type"))
        }
        agentType = try container.decode(String.self, forKey: typeKey)
        tokens7d = try int("tokens7d")
        tokens30d = try int("tokens30d")
        sessions30d = try int("sessions30d")
        lastUsedAt = try key("lastUsedAt").flatMap { try container.decodeIfPresent(Double.self, forKey: $0) }
    }
}

/// `get_provider_usage`.
struct ProviderUsageReport: Decodable, Equatable, Sendable {
    let grok: GrokUsageRead?
    let antigravity: AntigravityQuotaRead?
    let mistral: MistralPlanRead?
    /// Since codeg 0.52.1-fork.282; nil from an older server.
    let mistralVibe: MistralVibeUsageRead?
    let unreported: [UnreportedAgentUsage]?
}

// MARK: - Usage-limit resets (Codex)

struct LimitResetItem: Decodable, Equatable, Sendable {
    let id: String?
    let kind: String
    let label: String?
    let description: String?
    let count: Int
    let expiresAt: TimeInterval?
}

struct LimitResetError: Decodable, Equatable, Sendable {
    /// `not_installed`, `not_logged_in`, `not_eligible`,
    /// `unsupported_version`, `network`, `busy` or `failed`.
    let code: String
    let message: String?
    let reason: String?
}

struct ProviderLimitResets: Decodable, Equatable, Sendable {
    let provider: String
    let available: Int
    let items: [LimitResetItem]
    let account: String?
    let error: LimitResetError?
    let fetchedAt: TimeInterval?
}

/// `get_limit_resets`.
struct LimitResetsReport: Decodable, Equatable, Sendable {
    let providers: [ProviderLimitResets]

    func provider(_ agent: String) -> ProviderLimitResets? {
        providers.first { $0.provider == agent }
    }
}

/// `use_limit_reset`.
struct UseLimitResetResult: Decodable, Equatable, Sendable {
    let provider: String
    /// `reset`, `nothing_to_reset`, `no_reset`, `already_used` or
    /// `unconfirmed`.
    let outcome: String
    let resets: ProviderLimitResets?
    let pausedConversations: [Int]?
    let continued: Int?
}

// MARK: - Managing the pool

/// `usage_pool_manage_info`.
struct PoolManageInfo: Decodable, Equatable, Sendable {
    /// A pool is configured on the server and maxpool can be run.
    let available: Bool
    /// `idle`, `waiting` or `needs_restart`.
    let reload: String
}

/// How an account change reaches the running pool.
struct PoolChange: Decodable, Equatable, Sendable {
    /// `live`, `restarting` or `needs_restart`.
    let applied: String
}

/// A started sign-in: the link to open and the handle to answer it with.
struct PoolSignInStart: Decodable, Equatable, Sendable {
    let handle: String
    let url: String
}

/// What a pasted sign-in code came to.
struct PoolSignInOutcome: Decodable, Equatable, Sendable {
    let ok: Bool
    /// `invalid_code`, `rejected`, `timeout`, `expired` or `failed`.
    let reason: String?
    /// The same sign-in still waits for another paste.
    let retry: Bool
}

struct PoolRedeemResult: Decodable, Equatable, Sendable {
    let account: String
    /// `reset`, `already_used` or `unconfirmed`.
    let outcome: String
    let continued: Int?
}

struct PoolRecheckResult: Decodable, Equatable, Sendable {
    let account: String
    let read: Bool
    let lifted: Bool
}

// MARK: - Request bodies

struct UsageForceBody: Encodable, Sendable {
    let force: Bool
}

struct UsageAskBody: Encodable, Sendable {
    let ask: Bool
}

struct UsageUseResetBody: Encodable, Sendable {
    let provider: String
    let id: String?
    let conversationId: Int?
}

struct PoolNameBody: Encodable, Sendable {
    let name: String
}

/// `usage_pool_set_preferred`: `nil` goes back to automatic balancing, and
/// is sent as an explicit `null`.
struct PoolOptionalNameBody: Encodable, Sendable {
    let name: String?

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
    }

    private enum CodingKeys: String, CodingKey { case name }
}

struct PoolRenameBody: Encodable, Sendable {
    let name: String
    let newName: String
}

struct PoolSetEnabledBody: Encodable, Sendable {
    let name: String
    let enabled: Bool
}

/// `usage_pool_set_order`: every Claude account first to last, or `nil`
/// (sent as `null`) to clear the order.
struct PoolSetOrderBody: Encodable, Sendable {
    let names: [String]?

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(names, forKey: .names)
    }

    private enum CodingKeys: String, CodingKey { case names }
}

/// `usage_pool_set_reserve`: `percent` nil (sent as `null`) removes it.
struct PoolSetReserveBody: Encodable, Sendable {
    let name: String
    let percent: Int?
    let mode: String

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        try container.encode(percent, forKey: .percent)
        try container.encode(mode, forKey: .mode)
    }

    private enum CodingKeys: String, CodingKey { case name, percent, mode }
}

struct PoolLoginStartBody: Encodable, Sendable {
    let name: String?
    let reconnect: String?

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        try container.encode(reconnect, forKey: .reconnect)
    }

    private enum CodingKeys: String, CodingKey { case name, reconnect }
}

struct PoolLoginFinishBody: Encodable, Sendable {
    let handle: String
    let pasted: String
}

struct PoolLoginHandleBody: Encodable, Sendable {
    let handle: String
}

struct PoolRedeemBody: Encodable, Sendable {
    let name: String
    let grantId: String?
    let conversationId: Int?
    let force: Bool
}

/// `set_mistral_plan_settings {settings}`: the server reads these keys in
/// snake_case.
struct MistralPlanSettingsBody: Encodable, Sendable {
    struct Settings: Encodable, Sendable {
        let monthlyCreditsUsd: Double
        let billingDay: Int

        private enum CodingKeys: String, CodingKey {
            case monthlyCreditsUsd = "monthly_credits_usd"
            case billingDay = "billing_day"
        }
    }

    let settings: Settings
}

enum PlanUsageWire {
    struct AnyKey: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { return nil }
    }

    /// `seven_day_fable` → `sevenDayFable`, as `.convertFromSnakeCase` reads
    /// a key.
    static func camelCased(_ key: String) -> String {
        let parts = key.split(separator: "_", omittingEmptySubsequences: true)
        guard let first = parts.first else { return key }
        return parts.dropFirst().reduce(String(first)) { result, part in
            result + part.prefix(1).uppercased() + part.dropFirst()
        }
    }
}
