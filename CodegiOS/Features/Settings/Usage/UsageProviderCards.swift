import SwiftUI

// The provider cards (desktop: `plan-usage-page.tsx`, `plan-usage-resets.tsx`,
// `plan-usage-antigravity.tsx`, `plan-usage-mistral.tsx`): an agent's own
// reading with its windows and balances, Codex's resets, Grok's ask, Google
// Antigravity's quota, Mistral's month, and the agents that report nothing.

/// What a card asks the screen to show over it.
enum UsageSheet: Identifiable {
    case reserve(PoolAccount)
    case rename(String)
    case signIn(PoolSignInFlow.Mode)
    case reorder([String])
    case mistral(MistralPlanRead)

    var id: String {
        switch self {
        case .reserve(let account): "reserve-\(account.name)"
        case .rename(let name): "rename-\(name)"
        case .signIn(.add): "sign-in"
        case .signIn(.reconnect(let name)): "sign-in-\(name)"
        case .reorder: "reorder"
        case .mistral: "mistral"
        }
    }
}

/// A step that asks first: it can't be undone.
enum UsageConfirm: Identifiable {
    case poolReset(account: PoolAccount, grant: PoolResetGrant, renewsSoon: Bool)
    case codexReset(PlanUsageLogic.LimitResetGroup, available: Int)
    case remove(String)

    var id: String {
        switch self {
        case .poolReset(let account, let grant, _): "pool-reset-\(account.name)-\(grant.id)"
        case .codexReset(let group, _): "codex-reset-\(group.key)"
        case .remove(let name): "remove-\(name)"
        }
    }
}

/// How a card reaches the screen's sheets and confirmations.
struct UsageActions {
    var present: (UsageSheet) -> Void = { _ in }
    var confirm: (UsageConfirm) -> Void = { _ in }
}

// MARK: - A provider's own reading

/// Plan, status and stale badges for a reading.
struct UsageSnapshotBadges: View {
    let snapshot: PlanUsageSnapshot?
    let now: TimeInterval

    var body: some View {
        if let snapshot {
            let stale = PlanUsageLogic.isStale(snapshot, now: now)
            if let plan = snapshot.planLabel, !plan.isEmpty {
                UsageBadge(verbatim: plan)
            }
            if !stale {
                switch snapshot.status {
                case "limited": UsageBadge("Limit reached", tone: .danger)
                case "warning": UsageBadge("Nearing limit", tone: .warning)
                case "overage": UsageBadge("Using extra usage", tone: .warning)
                default: EmptyView()
                }
            }
            if stale { UsageBadge("Stale") }
        }
    }
}

/// A reading's time and source, its windows and its balances.
struct UsageSnapshotBody: View {
    let snapshot: PlanUsageSnapshot
    let now: TimeInterval

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            UsageObservedLine(snapshot: snapshot, now: now)
            ForEach(snapshot.windows) { window in
                UsageWindowRow(window: window, now: now, snapshot: snapshot)
            }
            UsageBalanceList(balances: snapshot.balances ?? [])
        }
    }
}

extension PlanUsageSnapshot {
    var hasData: Bool { !windows.isEmpty || !(balances ?? []).isEmpty }
}

/// Claude Code's own reading, where no account pool stands in for it.
struct ClaudeUsageCard: View {
    let report: PlanUsageReport?
    let now: TimeInterval

    var body: some View {
        let snapshot = report?.snapshot("claude_code").flatMap { $0.hasData ? $0 : nil }
        UsageCard(agent: .claudeCode, title: AgentType.claudeCode.displayName) {
            UsageSnapshotBadges(snapshot: snapshot, now: now)
        } content: {
            if let pool = PlanUsageLogic.unansweredPool(report) {
                UsageNoteBox {
                    Text("An account pool is set up but isn’t answering (\(PoolText.error(pool))). Showing the agent’s own reading.")
                }
            }
            if let snapshot {
                UsageSnapshotBody(snapshot: snapshot, now: now)
            } else {
                UsageEmptyState(
                    title: String(localized: "No reading yet"),
                    hint: String(localized: "Claude Code reports its limits while it works. They appear here after your next Claude Code turn in codeg."))
            }
            ClaudeResetsElsewhere()
        }
    }
}

/// Claude's own resets are used in its apps.
struct ClaudeResetsElsewhere: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            Text("Claude offers its usage-limit resets in Claude Code’s terminal app and on claude.ai.")
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if let url = URL(string: "https://claude.ai/settings/usage") {
                Link(destination: url) {
                    Label("Open claude.ai usage", systemImage: "arrow.up.right.square")
                        .font(.caption.weight(.semibold))
                }
                .tint(Theme.accent)
            }
            Text("Or run /limit-reset in Claude Code.")
                .font(.caption2)
                .foregroundStyle(Theme.textTertiary)
        }
    }
}

// MARK: - Codex

struct CodexUsageCard: View {
    let model: UsageModel
    let now: TimeInterval
    let actions: UsageActions

    var body: some View {
        let snapshot = model.report?.snapshot("codex").flatMap { $0.hasData ? $0 : nil }
        UsageCard(agent: .codex, title: AgentType.codex.displayName) {
            UsageSnapshotBadges(snapshot: snapshot, now: now)
        } content: {
            if let snapshot {
                UsageSnapshotBody(snapshot: snapshot, now: now)
            } else if model.report?.codexRolloutsFound == true {
                UsageEmptyState(
                    title: String(localized: "No limits in recent Codex sessions"),
                    hint: String(localized: "Codex records plan limits only when signed in with ChatGPT; sessions that use an API key don’t report them."))
            } else {
                let dir = model.report?.codexSessionsDir ?? "~/.codex/sessions"
                UsageEmptyState(
                    title: String(localized: "No Codex sessions found"),
                    hint: String(localized: "Looked in \(dir). Limits appear here after you use Codex."))
            }
            CodexResetsSection(model: model, now: now, actions: actions)
        }
    }
}

/// Codex's usage-limit resets: how many and until when, a row per kind with
/// its own Use Reset (which asks first), and what the last one came to.
struct CodexResetsSection: View {
    let model: UsageModel
    let now: TimeInterval
    let actions: UsageActions
    @Environment(\.locale) private var locale

    var body: some View {
        if let resets = model.resets?.provider("codex") {
            if resets.error?.code != "not_installed" {
                listing(resets)
            }
        } else if model.loadingResets {
            VStack(alignment: .leading, spacing: 6) {
                Divider()
                Text("Checking for resets…")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
    }

    @ViewBuilder
    private func listing(_ resets: ProviderLimitResets) -> some View {
        let groups = PlanUsageLogic.groupLimitResets(resets.items)
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            HStack(alignment: .firstTextBaseline) {
                Text("Usage-limit resets")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 8)
                if resets.error == nil {
                    Text(verbatim: summary(resets))
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.trailing)
                }
            }
            if let account = resets.account {
                Text("For \(account)")
                    .font(.caption2)
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            if let error = resets.error {
                Text(verbatim: UsageErrorText.text(forKey: "resets.error.\(Self.errorKey(error.code))", params: [:])
                     ?? String(localized: "Couldn’t check for resets."))
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(groups) { group in
                row(group, available: resets.available)
            }
            if let message = model.codexResetMessage {
                UsageNoteBox(tone: message.tone) { Text(verbatim: message.text) }
            }
            if !model.pausedAfterReset.isEmpty {
                pausedRow
            }
        }
    }

    private func summary(_ resets: ProviderLimitResets) -> String {
        guard resets.available > 0 else { return String(localized: "None available") }
        let count = UsageText.resetsAvailable(resets.available)
        guard let soonest = PlanUsageLogic.soonestExpiry(resets) else { return count }
        return String(localized: "\(count) · first expires \(UsageFormat.date(soonest, locale: locale, now: now))")
    }

    private func row(_ group: PlanUsageLogic.LimitResetGroup, available: Int) -> some View {
        let using = model.usingCodexReset == group.key
        return HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(verbatim: group.label ?? Self.kindName(group.kind))
                        .font(.subheadline)
                        .foregroundStyle(Theme.textPrimary)
                    if group.count > 1 {
                        Text(verbatim: "×\(group.count)")
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                Text(verbatim: group.expiresAt.map {
                    String(localized: "Expires \(UsageFormat.date($0, locale: locale, now: now))")
                } ?? String(localized: "Doesn’t expire"))
                    .font(.caption2)
                    .foregroundStyle(Theme.textTertiary)
                if let description = group.description, !description.isEmpty {
                    Text(verbatim: description)
                        .font(.caption2)
                        .foregroundStyle(Theme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            Button {
                actions.confirm(.codexReset(group, available: available))
            } label: {
                if using {
                    Label("Using…", systemImage: "hourglass")
                } else {
                    Label("Use Reset", systemImage: "arrow.counterclockwise")
                }
            }
            .font(.caption.weight(.semibold))
            .buttonStyle(.bordered)
            .tint(Theme.accent)
            .disabled(model.usingCodexReset != nil)
        }
    }

    private var pausedRow: some View {
        let count = model.pausedAfterReset.count
        return VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: count == 1 ? String(localized: "1 session paused at the limit can continue now.")
                 : String(localized: "\(String(count)) sessions paused at the limit can continue now."))
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
            switch model.continueState {
            case .idle, .running:
                Button("Continue Now") { Task { await model.continuePaused() } }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                    .tint(Theme.accent)
                    .disabled(model.continueState == .running)
            case .done:
                Text(verbatim: count == 1 ? String(localized: "Continuing 1 session.")
                     : String(localized: "Continuing \(String(count)) sessions."))
                    .font(.caption)
                    .foregroundStyle(DiffPalette.addText)
            case .failed:
                Text("Not every paused session could continue. Use Continue now on the session.")
                    .font(.caption)
                    .foregroundStyle(Theme.danger)
            }
        }
    }

    static func errorKey(_ code: String) -> String {
        switch code {
        case "not_installed": "notInstalled"
        case "not_logged_in": "notLoggedIn"
        case "not_eligible": "notEligible"
        case "unsupported_version": "unsupportedVersion"
        case "network": "network"
        case "busy": "busy"
        default: "failed"
        }
    }

    static func kindName(_ kind: String) -> String {
        switch kind {
        case "session": String(localized: "Session reset")
        case "weekly": String(localized: "Weekly reset")
        case "full": String(localized: "Full reset")
        default: String(localized: "Limit reset")
        }
    }

    /// What a Codex reset refills, for its confirmation.
    static func refills(_ kind: String) -> String {
        switch kind {
        case "session": String(localized: "your 5-hour session limit")
        case "weekly": String(localized: "your weekly limit")
        case "full": String(localized: "all your usage limits")
        default: String(localized: "your usage limits")
        }
    }
}

// MARK: - Grok

struct GrokUsageCard: View {
    let snapshot: PlanUsageSnapshot?
    let read: GrokUsageRead?
    let now: TimeInterval
    @Environment(\.locale) private var locale

    var body: some View {
        let data = snapshot.flatMap { $0.hasData ? $0 : nil }
        UsageCard(agent: .grok, title: AgentType.grok.displayName) {
            UsageSnapshotBadges(snapshot: data, now: now)
        } content: {
            if let read, read.state != "ok", data != nil {
                UsageNoteBox(tone: .warning) {
                    Text("\(Self.copy(read).title) \(UsageFormat.duration(max(0, now - read.checkedAt), locale: locale)) ago. Showing its last answer.")
                }
            }
            if let data {
                UsageSnapshotBody(snapshot: data, now: now)
            } else {
                let copy = Self.copy(read)
                UsageEmptyState(title: copy.title, hint: copy.hint)
            }
        }
    }

    static func copy(_ read: GrokUsageRead?) -> (title: String, hint: String) {
        switch read?.state {
        case nil:
            return (String(localized: "Asking Grok…"), String(localized: "Grok is started for a moment to read its plan’s usage."))
        case "not_signed_in":
            return (String(localized: "Grok isn’t signed in"),
                    String(localized: "Sign in to Grok on this machine (run grok login), then refresh."))
        case "team_managed":
            return (String(localized: "Managed by your team"),
                    String(localized: "Your team meters Grok’s use, so Grok shows no plan usage here."))
        case "unsupported":
            return (String(localized: "This Grok can’t report usage"),
                    String(localized: "This Grok version has no billing read. Update Grok, then refresh."))
        case "not_installed":
            return (String(localized: "Grok isn’t installed"), String(localized: "Install Grok in Settings, Agents."))
        default:
            let hint = read?.message.flatMap { $0.isEmpty ? nil : $0 }.map { String(localized: "Grok said: \($0)") }
                ?? String(localized: "Try Refresh in a moment.")
            return (String(localized: "Couldn’t ask Grok"), hint)
        }
    }
}

// MARK: - Google Antigravity

struct AntigravityUsageCard: View {
    let read: AntigravityQuotaRead
    let now: TimeInterval
    @Environment(\.locale) private var locale

    var body: some View {
        let groups = read.state == "ok" ? read.groups : []
        let low = groups.contains { $0.buckets.contains(where: PlanUsageLogic.isLow) }
        UsageCard(agent: .antigravity, title: AgentType.antigravity.displayName) {
            if low { UsageBadge("Running low", tone: .warning) }
        } content: {
            VStack(alignment: .leading, spacing: 2) {
                let age = max(0, now - read.checkedAt)
                Text(verbatim: (age < 60 ? String(localized: "Checked just now")
                                : String(localized: "Checked \(UsageFormat.duration(age, locale: locale)) ago"))
                     + " · "
                     + String(localized: "From the Antigravity CLI itself, asked at most every \(String(PlanUsageLogic.antigravityAskIntervalMinutes)) minutes"))
                if let command = read.command {
                    Text(verbatim: command).font(.mono(11))
                }
            }
            .font(.caption)
            .foregroundStyle(Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            if groups.isEmpty {
                let copy = Self.copy(read)
                UsageEmptyState(title: copy.title, hint: copy.hint, raw: read.rawLines ?? [])
            } else {
                ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
                    groupBlock(group)
                }
            }
        }
    }

    private func groupBlock(_ group: AntigravityQuotaGroup) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: group.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                if let models = group.models, !models.isEmpty {
                    Text(verbatim: models.joined(separator: ", "))
                        .font(.caption2)
                        .foregroundStyle(Theme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            ForEach(Array(group.buckets.enumerated()), id: \.offset) { _, bucket in
                bucketRow(bucket)
            }
        }
    }

    @ViewBuilder
    private func bucketRow(_ bucket: AntigravityQuotaBucket) -> some View {
        let name = Self.windowName(bucket)
        if bucket.disabled == true || bucket.remainingPercent == nil {
            HStack {
                Text(verbatim: name)
                Spacer()
                Text("Disabled")
            }
            .font(.caption)
            .foregroundStyle(Theme.textTertiary)
        } else {
            let window = PlanUsageLogic.bucketWindow(bucket, observedAt: read.checkedAt)
            let left = Int((bucket.remainingPercent ?? 100).rounded())
            let low = PlanUsageLogic.isLow(bucket)
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: name)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Theme.textPrimary)
                    Spacer(minLength: 8)
                    Text(verbatim: UsageText.left(left, locale: locale))
                        .font(.mono(12, weight: low ? .semibold : .regular))
                        .foregroundStyle(low ? Theme.warning : Theme.textPrimary)
                }
                UsageBar(used: window.usedPercent, level: low ? (left <= 5 ? .critical : .high) : .normal,
                         faded: PlanUsageLogic.hasReset(window, now: now))
                if !(window.resetsAt == nil && left >= 100) {
                    Text(verbatim: UsageText.reset(window, now: now, locale: locale, absolute: true))
                        .font(.caption2)
                        .foregroundStyle(Theme.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
        }
    }

    static func windowName(_ bucket: AntigravityQuotaBucket) -> String {
        switch bucket.kind {
        case "five_hour": return String(localized: "5-hour limit")
        case "weekly": return String(localized: "Weekly limit")
        case "daily": return String(localized: "Daily limit")
        case "monthly": return String(localized: "Monthly limit")
        default:
            if let label = bucket.label, !label.isEmpty { return label }
            return bucket.window.isEmpty ? bucket.id : bucket.window
        }
    }

    static func copy(_ read: AntigravityQuotaRead) -> (title: String, hint: String) {
        switch read.state {
        case "not_installed":
            return (String(localized: "The Antigravity CLI isn’t installed"),
                    String(localized: "Install Google Antigravity in Settings, Agents. codeg reads its quota through the CLI’s own usage command."))
        case "not_signed_in":
            return (String(localized: "Antigravity isn’t signed in"),
                    String(localized: "Sign in to Google Antigravity in Settings, Agents, then refresh."))
        case "api_key":
            return (String(localized: "Signed in with an API key"),
                    String(localized: "An API key has no plan quota. See its usage in Google AI Studio."))
        case "unparsed":
            return (String(localized: "Couldn’t read Antigravity’s answer"),
                    String(localized: "This is what the CLI printed:"))
        case "ok":
            return (String(localized: "No quota reported"),
                    String(localized: "The CLI answered but listed no model groups for this account."))
        default:
            let hint = read.message.flatMap { $0.isEmpty ? nil : $0 }.map { String(localized: "The CLI said: \($0)") }
                ?? String(localized: "Try Refresh in a minute.")
            return (String(localized: "Couldn’t ask Antigravity"), hint)
        }
    }
}

// MARK: - Mistral

struct MistralUsageCard: View {
    let read: MistralPlanRead
    let now: TimeInterval
    let actions: UsageActions
    @Environment(\.locale) private var locale

    private var level: PlanUsageLogic.Level {
        switch read.status {
        case "limited": .critical
        case "warning": .high
        default: .normal
        }
    }

    var body: some View {
        UsageCard(agent: .pi, title: "Mistral") {
            UsageBadge("Vibe Pro")
            if read.status == "warning" {
                UsageBadge(verbatim: String(localized: "Over \(UsageFormat.percent(80, locale: locale)) used"), tone: .warning)
            }
            if read.status == "limited" { UsageBadge("Credits used up", tone: .danger) }
        } content: {
            Text("Estimated from Pi’s session logs: this billing month’s Mistral calls, at Mistral’s list prices")
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            month
            activity
            if !read.models.isEmpty { models }
            Text("An estimate: every Mistral call Pi made on this server, priced as of \(read.pricesAsOf). Calls made elsewhere aren’t seen, and whether a call draws on the plan’s credits depends on the key: a Vibe plan key does, a console pay-as-you-go key is billed apart.")
                .font(.caption2)
                .foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 14) {
                if let url = URL(string: read.consoleUrl) {
                    Link(destination: url) {
                        Label("Open Mistral’s usage page", systemImage: "arrow.up.right.square")
                    }
                    .tint(Theme.accent)
                }
                Spacer(minLength: 0)
                Button {
                    actions.present(.mistral(read))
                } label: {
                    Label("Plan Settings", systemImage: "slider.horizontal.3")
                }
                .tint(Theme.accent)
            }
            .font(.caption.weight(.semibold))
        }
    }

    private var month: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("This billing month")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 8)
                Text(verbatim: String(localized: "\(UsageFormat.usd(read.spentUsd, locale: locale)) of \(UsageFormat.usd(read.settings.monthlyCreditsUsd, locale: locale))"))
                    .font(.mono(13, weight: level == .normal ? .regular : .semibold))
                    .foregroundStyle(level.textTint)
            }
            if let used = read.usedPercent {
                UsageBar(used: used, level: level)
            }
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(verbatim: read.usedPercent.map {
                    UsageText.used(Int($0.rounded()), locale: locale)
                } ?? String(localized: "No monthly credits set"))
                Spacer(minLength: 8)
                Text(verbatim: String(localized: "Renews in \(UsageFormat.duration(max(0, read.resetsAt - now), locale: locale)) · \(UsageFormat.absolute(read.resetsAt, locale: locale, now: now))"))
                    .multilineTextAlignment(.trailing)
            }
            .font(.caption)
            .foregroundStyle(Theme.textSecondary)
            if read.status != "ok" {
                UsageNoteBox(tone: read.status == "limited" ? .error : .warning) {
                    if read.status == "limited" {
                        Text("This month’s included credits look used up. Further calls may be billed pay-as-you-go or refused, depending on your key.")
                    } else {
                        Text("Over \(UsageFormat.percent(80, locale: locale)) of this month’s included credits are used. Check Mistral’s usage page before long runs.")
                    }
                }
            }
        }
    }

    private var activity: some View {
        var text = read.calls > 0
            ? String(localized: "\(UsageText.calls(read.calls)) in \(UsageText.sessions(read.sessions)) this month")
            : String(localized: "No Mistral calls through Pi this month")
        if let last = read.lastUsedAt {
            text += " · " + String(localized: "last used \(UsageFormat.duration(max(0, now - last), locale: locale)) ago")
        }
        return Text(verbatim: text)
            .font(.caption)
            .foregroundStyle(Theme.textSecondary)
    }

    private var models: some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            ForEach(read.models, id: \.model) { row in
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: row.model)
                        .font(.mono(12))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 8)
                    Text(verbatim: String(localized: "\(UsageFormat.tokens(row.tokens)) tokens · \(row.costUsd.map { UsageFormat.usd($0, locale: locale) } ?? String(localized: "no price"))"))
                        .font(.mono(12))
                        .foregroundStyle(Theme.textPrimary)
                }
            }
            if read.unpricedTokens > 0 {
                Text("\(UsageFormat.tokens(read.unpricedTokens)) tokens of models without a known price aren’t in the total.")
                    .font(.caption2)
                    .foregroundStyle(Theme.textTertiary)
            }
        }
    }
}

// MARK: - Mistral Vibe

/// The month's Vibe allowance as Vibe itself reads it (`vibe-acp`'s
/// `_account/read`, the numbers of its `/usage` screen), asked through an empty
/// session: no prompt, nothing billed. Beside the Mistral card, whose figures
/// are the API credits Pi spends; this is the allowance codeg's Vibe sessions
/// draw on (desktop: `plan-usage-mistral-vibe.tsx`).
struct MistralVibeUsageCard: View {
    let read: MistralVibeUsageRead
    let now: TimeInterval
    @Environment(\.locale) private var locale

    var body: some View {
        let allowance = read.allowance
        let used = read.state == "ok" ? allowance?.usedPercent : nil
        let level: PlanUsageLogic.Level = (used != nil ? allowance.map(PlanUsageLogic.vibeLevel) : nil) ?? .normal
        UsageCard(agent: .mistralVibe, title: AgentType.mistralVibe.displayName) {
            if let plan = PlanUsageLogic.vibePlanLabel(allowance) { UsageBadge(verbatim: plan) }
            if allowance?.paygEnabled == true { UsageBadge("Pay-as-you-go on") }
            if level == .high {
                UsageBadge(verbatim: String(localized: "Over \(UsageFormat.percent(80, locale: locale)) used"), tone: .warning)
            }
            if level == .critical { UsageBadge("Allowance used up", tone: .danger) }
        } content: {
            Text("Asked of Vibe itself: the monthly Vibe allowance its /usage screen shows")
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if let used {
                month(used: used, resetsAt: allowance?.resetsAt, level: level)
            } else {
                let copy = Self.copy(read)
                UsageEmptyState(title: copy.title, hint: copy.hint)
            }
            Text("Separate from the Mistral card’s API credits: codeg’s Vibe sessions draw on this allowance. Reading it opens an empty Vibe session and sends no prompt.")
                .font(.caption2)
                .foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func month(used: Double, resetsAt: TimeInterval?, level: PlanUsageLogic.Level) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("This month’s Vibe allowance")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 8)
                Text(verbatim: UsageText.used(Int(used.rounded()), locale: locale))
                    .font(.mono(13, weight: level == .normal ? .regular : .semibold))
                    .foregroundStyle(level.textTint)
            }
            UsageBar(used: used, level: level)
            if let resetsAt {
                Text(verbatim: String(localized: "Resets in \(UsageFormat.duration(max(0, resetsAt - now), locale: locale))")
                     + " · " + UsageFormat.absolute(resetsAt, locale: locale, now: now))
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            if level != .normal {
                UsageNoteBox(tone: level == .critical ? .error : .warning) {
                    if level == .critical {
                        Text("This month’s Vibe allowance is used up: Vibe pauses until it resets.")
                    } else {
                        Text("Over \(UsageFormat.percent(80, locale: locale)) of this month’s Vibe allowance is used.")
                    }
                }
            }
        }
    }

    /// Why there are no numbers, in the server's words where it gave some.
    static func copy(_ read: MistralVibeUsageRead) -> (title: String, hint: String) {
        let said = read.message.flatMap { $0.isEmpty ? nil : $0 }
        switch read.state {
        case "not_signed_in":
            return (String(localized: "Vibe isn’t signed in"),
                    String(localized: "Run vibe --setup in a terminal on the machine codeg runs on, then refresh."))
        case "unsupported" where read.allowance?.planKind == "api":
            return (String(localized: "Signed in with an API key"),
                    String(localized: "Vibe is signed in with an API key billed per use, so there is no Vibe allowance. Sign in with your Mistral account (vibe --setup) to use it."))
        case "unsupported":
            return (String(localized: "No Vibe allowance to show"),
                    said ?? String(localized: "This Vibe can’t report its allowance. Update Vibe, then refresh."))
        case "team_managed":
            return (String(localized: "Managed by your team"),
                    said ?? String(localized: "Your admin can see the Team plan’s usage."))
        default:
            return (String(localized: "Couldn’t read the Vibe allowance"),
                    said ?? String(localized: "Try Refresh in a moment."))
        }
    }
}

// MARK: - Other subscriptions

/// The agents codeg ran lately whose limits nothing reports: an honest
/// "unknown", with what codeg itself counted.
struct OtherSubscriptionsCard: View {
    let rows: [UnreportedAgentUsage]
    let now: TimeInterval
    @Environment(\.locale) private var locale

    var body: some View {
        GlassCard(cornerRadius: Theme.Radius.lg, padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Other subscriptions")
                    .font(.headline)
                    .foregroundStyle(Theme.textPrimary)
                Text("Agents codeg ran in the last 30 days that don’t report their plan’s limits or balance to other apps. The usage shown is codeg’s own count from their session logs.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(rows) { row in
                    entry(row)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func entry(_ row: UnreportedAgentUsage) -> some View {
        let agent = AgentType.parse(row.agentType)
        var usage = String(localized: "\(UsageFormat.tokens(row.tokens7d)) tokens in 7 days · \(UsageFormat.tokens(row.tokens30d)) in 30 days · \(UsageText.sessions(row.sessions30d))")
        if let last = row.lastUsedAt {
            usage += " · " + String(localized: "last used \(UsageFormat.duration(max(0, now - last), locale: locale)) ago")
        }
        return VStack(alignment: .leading, spacing: 4) {
            Divider()
            HStack(spacing: 8) {
                UsageProviderIcon(agent: agent)
                Text(verbatim: agent.displayName)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.textPrimary)
                UsageBadge("Limits unknown")
            }
            Text(verbatim: usage)
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Text(verbatim: Self.reason(row.agentType))
                .font(.caption2)
                .foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    static func reason(_ wire: String) -> String {
        switch wire {
        case "pi":
            return String(localized: "Pi runs on provider API keys, and none of its providers report a balance through Pi. Check each provider’s own console.")
        case "gemini":
            return String(localized: "Gemini CLI shows its quota only on its own /stats screen and doesn’t report it to other apps.")
        case "open_code":
            return String(localized: "OpenCode doesn’t report its providers’ limits or balances to other apps.")
        default:
            return String(localized: "This agent doesn’t report its plan’s limits or balance to other apps.")
        }
    }
}
