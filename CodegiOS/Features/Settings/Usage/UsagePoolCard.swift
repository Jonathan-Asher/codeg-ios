import SwiftUI

// The Claude account pool (maxpool) on the server: every account with its
// windows, which one serves, why any is held back, and — where the server can
// run maxpool — the controls the desktop has for each (desktop:
// `plan-usage-pool.tsx`, `plan-usage-pool-manage.tsx`,
// `plan-usage-pool-resets.tsx`, `plan-usage-pool-sources.tsx`).

/// Words for the pool's states, as the desktop says them.
enum PoolText {
    static func error(_ pool: PlanUsagePool) -> String {
        switch pool.error {
        case "timeout": String(localized: "timed out")
        case "unauthorized": String(localized: "key refused")
        case "http_status": String(localized: "HTTP \(pool.errorStatus.map(String.init) ?? "?")")
        case "invalid_response": String(localized: "unexpected answer")
        case "config_unreadable": String(localized: "config unreadable")
        default: String(localized: "not reachable")
        }
    }

    static func stateName(_ state: String) -> String? {
        switch state {
        case "exhausted": String(localized: "Exhausted")
        case "reserved": String(localized: "Reserve reached")
        case "at_threshold": String(localized: "Over threshold")
        case "cooling_down": String(localized: "Cooling down")
        case "failing": String(localized: "Failing")
        case "disabled": String(localized: "Paused")
        default: nil
        }
    }

    static func stateTone(_ state: String) -> UsageBadge.Tone {
        switch state {
        case "disabled": .neutral
        case "failing", "exhausted": .danger
        default: .warning
        }
    }

    static func stateHint(_ state: String, pool: PlanUsagePool, account: PoolAccount, locale: Locale) -> String? {
        switch state {
        case "exhausted":
            return String(localized: "At its limit. The pool sends requests to other accounts until it resets.")
        case "reserved":
            let percent = UsageFormat.percent(Int((account.reserve?.percent ?? 0).rounded()), locale: locale)
            return String(localized: "Its \(percent) reserve is reached. New requests go to the next account until the window resets.")
        case "at_threshold":
            let percent = UsageFormat.percent(Int(pool.switchThreshold.rounded()), locale: locale)
            return String(localized: "Past the pool’s \(percent) switch threshold. New requests go to other accounts until the window resets.")
        case "cooling_down":
            return String(localized: "Benched for a short while after an error or a rate limit.")
        case "failing":
            return String(localized: "In an error state the pool won’t route to, such as a sign-in that can no longer be refreshed. Check maxpool.")
        case "disabled":
            return String(localized: "Paused. The pool skips it until it is resumed.")
        default:
            return nil
        }
    }

    static func reserve(_ reserve: PoolReserve?, locale: Locale) -> String {
        guard let reserve else { return String(localized: "No reserve") }
        let percent = UsageFormat.percent(Int(reserve.percent.rounded()), locale: locale)
        return reserve.isDynamic ? String(localized: "Reserve \(percent), released near the reset")
            : String(localized: "Reserve \(percent)")
    }

    /// "2 Fable resets · each refills only your Fable weekly limit".
    static func group(_ group: PlanUsageLogic.ResetGroup) -> String {
        let n = String(group.count)
        let one = group.count == 1
        switch group.kind {
        case "session":
            return one ? String(localized: "1 5-hour reset · refills your 5-hour limit")
                : String(localized: "\(n) 5-hour resets · each refills your 5-hour limit")
        case "weekly":
            return one ? String(localized: "1 weekly reset · refills your weekly limit")
                : String(localized: "\(n) weekly resets · each refills your weekly limit")
        case "model_weekly":
            let model = group.model ?? ""
            return one ? String(localized: "1 \(model) reset · refills only your \(model) weekly limit")
                : String(localized: "\(n) \(model) resets · each refills only your \(model) weekly limit")
        case "full":
            return one ? String(localized: "1 full reset · refills your 5-hour and weekly limits")
                : String(localized: "\(n) full resets · each refills your 5-hour and weekly limits")
        default:
            return one ? String(localized: "1 reset · what it refills isn’t known")
                : String(localized: "\(n) resets · what they refill isn’t known")
        }
    }

    /// What a pool grant refills, for its confirmation.
    static func refills(_ kind: String) -> String {
        switch kind {
        case "session": String(localized: "5-hour limit")
        case "weekly": String(localized: "weekly limit")
        case "full": String(localized: "5-hour and weekly limits")
        default: String(localized: "limits it covers")
        }
    }

    /// The confirmation's words for using `grant` on `account`.
    static func confirmMessage(account: PoolAccount, grant: PoolResetGrant, renewsSoon: Bool,
                               pool: PlanUsagePool?, now: TimeInterval, locale: Locale) -> String {
        var parts: [String] = []
        if grant.kind == "model_weekly" {
            let model = grant.model ?? ""
            parts.append(String(localized: "Use 1 \(model) reset on \(account.name)? It refills only the weekly limit for \(model) models, not your general weekly limit, and can’t be undone."))
        } else {
            parts.append(String(localized: "Use 1 reset on \(account.name)? It refills the \(refills(grant.kind)) now and can’t be undone."))
        }
        if case .givesBackOnly(let model) = PlanUsageLogic.grantFit(account, grant, now: now) {
            parts.append(String(localized: "This account is at its general weekly limit: this reset frees up only what \(model) models used of it this week."))
        }
        if renewsSoon {
            var text: String
            if let at = PlanUsageLogic.renewsAt(account, now: now) {
                text = String(localized: "Its limit renews by itself at \(UsageFormat.holdEnd(at, locale: locale, now: now)) (in \(UsageFormat.duration(at - now, locale: locale))) anyway, so a reset now is mostly wasted.")
            } else {
                text = String(localized: "Its limit renews by itself soon anyway, so a reset now is mostly wasted.")
            }
            if let guardSecs = pool?.resetClaimGuardSecs, guardSecs > 0 {
                let hours = max(1, Int((guardSecs / 3600).rounded()))
                let span = hours == 1 ? String(localized: "1 hour") : String(localized: "\(String(hours)) hours")
                text += " " + String(localized: "The pool holds resets back within \(span) of an account’s own renewal; this one goes ahead only because you ask.")
            }
            parts.append(text)
        }
        if let label = grant.label, !label.isEmpty { parts.append(label) }
        return parts.joined(separator: "\n\n")
    }
}

struct PoolUsageCard: View {
    let model: UsageModel
    let pool: PlanUsagePool
    let now: TimeInterval
    let actions: UsageActions
    @Environment(\.locale) private var locale

    var body: some View {
        let order = model.orderedAccounts(pool)
        let managed = model.canManagePool
        let inOrder = order.accounts.filter { !$0.isProvider }.count
        UsageCard(agent: .claudeCode, title: AgentType.claudeCode.displayName) {
            UsageBadge("Account pool")
            if PlanUsageLogic.isPoolStale(pool, now: now) { UsageBadge("Stale") }
        } trailing: {
            if managed { poolMenu(order: order, inOrder: inOrder) }
        } content: {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: summary)
                if let routing = routing(ordered: order.ordered) { Text(verbatim: routing) }
            }
            .font(.caption)
            .foregroundStyle(Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            notices
            VStack(spacing: 10) {
                ForEach(Array(order.accounts.enumerated()), id: \.element.name) { index, account in
                    PoolAccountRow(model: model, pool: pool, account: account, index: index,
                                   position: order.ordered && !account.isProvider ? index + 1 : nil,
                                   inOrder: inOrder, ordered: order.ordered, managed: managed,
                                   now: now, actions: actions)
                }
            }
            .opacity(PlanUsageLogic.isPoolStale(pool, now: now) ? 0.7 : 1)
            if managed {
                Button {
                    actions.present(.signIn(.add))
                } label: {
                    Label("Add Account", systemImage: "person.badge.plus")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(Theme.accent)
            }
            liveReading
            if pool.resetsSupported != true { ClaudeResetsElsewhere() }
        }
    }

    private var summary: String {
        var parts = [UsageText.accounts(pool.accounts.count)]
        if let serving = PlanUsageLogic.servingAccount(pool), serving.serving {
            parts.append(String(localized: "\(serving.name) serving"))
        } else {
            parts.append(String(localized: "no account serving"))
        }
        if let next = PlanUsageLogic.nextReset(pool, now: now) {
            parts.append(String(localized: "next reset in \(UsageFormat.duration(next - now, locale: locale))"))
        }
        return parts.joined(separator: " · ")
    }

    private func routing(ordered: Bool) -> String? {
        if ordered {
            return String(localized: "Order: new requests go to the first account that can take them, from the top")
        }
        guard let mode = pool.routingMode else { return nil }
        if mode == "automatic" {
            return String(localized: "Routing: automatic — new requests are spread across the accounts")
        }
        return String(localized: "Routing: \(mode)")
    }

    private func poolMenu(order: (accounts: [PoolAccount], ordered: Bool), inOrder: Int) -> some View {
        Menu {
            Button {
                actions.present(.signIn(.add))
            } label: {
                Label("Add Account", systemImage: "person.badge.plus")
            }
            if inOrder > 1 {
                Button {
                    actions.present(.reorder(model.orderNames()))
                } label: {
                    Label("Reorder Accounts…", systemImage: "arrow.up.arrow.down")
                }
            }
            if order.ordered {
                Button {
                    Task {
                        if pool.accounts.contains(where: { $0.priority != nil }) {
                            await model.useAutomaticRouting()
                        } else {
                            await model.setPreferred(nil)
                        }
                    }
                } label: {
                    Label("Use Automatic Routing", systemImage: "shuffle")
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.title3)
                .foregroundStyle(Theme.accent)
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text("Account pool actions"))
    }

    @ViewBuilder
    private var notices: some View {
        let managed = model.canManagePool
        let picks = managed ? PlanUsageLogic.resetRecommendations(pool, now: now) : []
        let exhaustion = PlanUsageLogic.exhaustion(pool, now: now)
        if !picks.isEmpty {
            UsageNoteBox(tone: .success) {
                ForEach(picks) { pick in
                    HStack(alignment: .center, spacing: 8) {
                        Label {
                            Text("Reset available: \(pick.account.name) is at its limit")
                        } icon: {
                            Image(systemName: "arrow.counterclockwise")
                        }
                        Spacer(minLength: 6)
                        Button("Use Reset") {
                            actions.confirm(.poolReset(account: pick.account, grant: pick.grant, renewsSoon: false))
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                        .tint(DiffPalette.addText)
                        .disabled(model.busyAccounts.contains(pick.account.name))
                    }
                }
            }
        }
        if exhaustion.exhausted {
            UsageNoteBox(tone: .error) {
                if let at = exhaustion.resumesAt {
                    Text("Every account is at its limit. The first frees up in \(UsageFormat.duration(at - now, locale: locale)).")
                } else {
                    Text("Every account is at its limit.")
                }
            }
        }
        if pool.stale {
            UsageNoteBox {
                Text("The pool isn’t answering (\(PoolText.error(pool))). Showing its reading from \(UsageFormat.duration(max(0, now - (pool.observedAt ?? pool.checkedAt)), locale: locale)) ago.")
            }
        }
        if managed, let reload = model.manage?.reload, reload != "idle" {
            UsageNoteBox(tone: .warning) {
                if reload == "waiting" {
                    Text("An account change applies when the pool restarts, once no request is running.")
                    Button {
                        Task { await model.restartNow() }
                    } label: {
                        if model.restarting {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("Restart Now")
                        }
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                    .tint(Theme.warning)
                    .disabled(model.restarting)
                } else {
                    Text("An account change applies the next time maxpool restarts. codeg cannot restart this pool.")
                }
            }
        }
    }

    /// The agent's own reading describes whichever account served last, so
    /// it is folded away.
    @ViewBuilder
    private var liveReading: some View {
        if let snapshot = model.report?.snapshot("claude_code"), snapshot.hasData {
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 12) {
                    Text("It describes whichever pool account served the last turn, so it can disagree with the accounts above.")
                        .font(.caption2)
                        .foregroundStyle(Theme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                    UsageSnapshotBody(snapshot: snapshot, now: now)
                }
                .padding(.top, 8)
            } label: {
                Text("Last reading the agent reported")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Theme.textSecondary)
            }
            .tint(Theme.textSecondary)
        }
    }
}

/// One account of the pool.
struct PoolAccountRow: View {
    let model: UsageModel
    let pool: PlanUsagePool
    let account: PoolAccount
    let index: Int
    /// Its place in the pool's order, when the pool has one.
    let position: Int?
    /// How many Claude accounts the order has.
    let inOrder: Int
    let ordered: Bool
    let managed: Bool
    let now: TimeInterval
    let actions: UsageActions
    @Environment(\.locale) private var locale

    var body: some View {
        let state = PlanUsageLogic.accountState(account, now: now)
        let busy = model.busyAccounts.contains(account.name)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 6) {
                if let position {
                    Text(verbatim: String(position))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Theme.textTertiary)
                        .accessibilityLabel(Text("Position \(String(position))"))
                }
                Text(verbatim: account.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(state == "disabled" ? Theme.textSecondary : Theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 6)
                if busy { ProgressView().controlSize(.small) }
                if managed { menu(state: state, busy: busy) }
            }
            statusLine(state: state, busy: busy)
            if managed && !account.isProvider {
                Button {
                    actions.present(.reserve(account))
                } label: {
                    Label(PoolText.reserve(account.reserve, locale: locale), systemImage: "shield")
                        .font(.caption2)
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .overlay(Capsule().strokeBorder(Theme.surfaceStroke, lineWidth: 0.75))
                }
                .buttonStyle(.plain)
                .accessibilityHint(Text("Set the reserve"))
                PoolAccountResets(model: model, pool: pool, account: account, state: state, now: now,
                                  actions: actions)
            } else if account.reserve != nil {
                Text(verbatim: PoolText.reserve(account.reserve, locale: locale))
                    .font(.caption2)
                    .foregroundStyle(Theme.textSecondary)
            }
            if account.refreshFailed == true {
                Text("Sign-in can no longer be refreshed")
                    .font(.caption2)
                    .foregroundStyle(Theme.danger)
            }
            if let warning = PlanUsageLogic.probeWarning(account, now: now) {
                Text(verbatim: probeText(warning))
                    .font(.caption2)
                    .foregroundStyle(Theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if account.windows.isEmpty {
                Text("No usage reading yet")
                    .font(.caption2)
                    .foregroundStyle(Theme.textTertiary)
            } else {
                VStack(spacing: 10) {
                    ForEach(account.windows) { window in
                        PoolWindowRow(window: window, threshold: pool.switchThreshold,
                                      reserveAt: reserveLine(for: window),
                                      sources: account.sources(for: window.id), now: now)
                    }
                }
                .opacity(state == "disabled" ? 0.6 : 1)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(account.serving ? Theme.accent.opacity(0.06) : Theme.surfaceNested,
                    in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                .strokeBorder(account.serving ? Theme.accent.opacity(0.45) : Theme.hairline, lineWidth: 1)
        )
    }

    /// Serving, the state it's held in and until when, and Recheck Now.
    @ViewBuilder
    private func statusLine(state: String, busy: Bool) -> some View {
        let held = PoolText.stateName(state)
        let until: TimeInterval? = {
            guard held != nil, state != "disabled", let at = account.blockedUntil, at > now else { return nil }
            return at
        }()
        let recheck = managed && PlanUsageLogic.offersRecheck(pool, state: state)
        if account.serving || held != nil || recheck {
            FlowLayout(spacing: 6, lineSpacing: 6) {
                if account.serving { UsageBadge("Serving", tone: .accent) }
                if let held {
                    UsageBadge(verbatim: held, tone: PoolText.stateTone(state))
                        .accessibilityHint(Text(verbatim: PoolText.stateHint(state, pool: pool, account: account,
                                                                             locale: locale) ?? ""))
                }
                if let until {
                    Text(verbatim: state == "exhausted"
                         ? String(localized: "At limit until \(UsageFormat.holdEnd(until, locale: locale, now: now))")
                         : String(localized: "Back in \(UsageFormat.duration(until - now, locale: locale))"))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(Theme.textSecondary)
                }
                if recheck {
                    Button {
                        Task { await model.recheck(account.name) }
                    } label: {
                        Label("Recheck Now", systemImage: "arrow.clockwise")
                            .font(.caption2.weight(.semibold))
                    }
                    .buttonStyle(.borderless)
                    .tint(Theme.accent)
                    .disabled(busy)
                }
            }
        }
    }

    private func menu(state: String, busy: Bool) -> some View {
        let canOrder = !account.isProvider && inOrder > 1
        return Menu {
            if canOrder {
                Section {
                    Button {
                        Task { await model.move(from: index, to: index - 1) }
                    } label: {
                        Label("Move Up", systemImage: "arrow.up")
                    }
                    .disabled(index == 0)
                    Button {
                        Task { await model.move(from: index, to: index + 1) }
                    } label: {
                        Label("Move Down", systemImage: "arrow.down")
                    }
                    .disabled(index >= inOrder - 1)
                    if index > 0 {
                        Button {
                            Task { await model.move(from: index, to: 0) }
                        } label: {
                            Label("Move to Top", systemImage: "arrow.up.to.line")
                        }
                    }
                }
            }
            Section {
                if !ordered && !account.isProvider && account.enabled && !account.preferred {
                    Button {
                        Task { await model.setPreferred(account.name) }
                    } label: {
                        Label("Make Preferred", systemImage: "star")
                    }
                }
                Button {
                    Task { await model.setEnabled(account.name, !account.enabled) }
                } label: {
                    if account.enabled {
                        Label("Pause", systemImage: "pause")
                    } else {
                        Label("Resume", systemImage: "play")
                    }
                }
                if PlanUsageLogic.offersRecheck(pool, state: state) {
                    Button {
                        Task { await model.recheck(account.name) }
                    } label: {
                        Label("Recheck Now", systemImage: "arrow.clockwise")
                    }
                }
                if !account.isProvider {
                    Button {
                        actions.present(.reserve(account))
                    } label: {
                        Label("Reserve…", systemImage: "shield")
                    }
                    Button {
                        actions.present(.signIn(.reconnect(account.name)))
                    } label: {
                        if account.refreshFailed == true {
                            Label("Reconnect", systemImage: "person.crop.circle.badge.exclamationmark")
                        } else {
                            Label("Sign In Again", systemImage: "person.crop.circle.badge.checkmark")
                        }
                    }
                }
                Button {
                    actions.present(.rename(account.name))
                } label: {
                    Label("Rename…", systemImage: "pencil")
                }
            }
            Section {
                Button(role: .destructive) {
                    actions.confirm(.remove(account.name))
                } label: {
                    Label("Remove…", systemImage: "trash")
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.body)
                .foregroundStyle(Theme.accent)
                .frame(width: 30, height: 28)
                .contentShape(Rectangle())
        }
        .disabled(busy)
        .accessibilityLabel(Text("Actions for \(account.name)"))
    }

    private func reserveLine(for window: PlanUsageWindow) -> Double? {
        guard let reserve = account.reserve, window.id == "five_hour" || window.id == "seven_day" else { return nil }
        return 100 - reserve.percent
    }

    private func probeText(_ warning: (age: TimeInterval?, status: Int?)) -> String {
        guard let age = warning.age else {
            return warning.status.map { String(localized: "Usage check failing (HTTP \(String($0))) — numbers may be out of date") }
                ?? String(localized: "Usage check failing — numbers may be out of date")
        }
        let duration = UsageFormat.duration(age, locale: locale)
        return warning.status.map {
            String(localized: "Usage last updated \(duration) ago — usage check failing (HTTP \(String($0)))")
        } ?? String(localized: "Usage last updated \(duration) ago — usage check failing")
    }
}

/// A pool account's resets on its row: a line per kind with its own Use
/// Reset, held back with the reason where it would gain nothing.
struct PoolAccountResets: View {
    let model: UsageModel
    let pool: PlanUsagePool
    let account: PoolAccount
    let state: String
    let now: TimeInterval
    let actions: UsageActions
    @Environment(\.locale) private var locale

    var body: some View {
        if pool.resetsSupported == true, let resets = account.resets, !account.isProvider, resets.available > 0 {
            let groups = PlanUsageLogic.resetGroups(account)
            if !groups.isEmpty {
                let renewsSoon = PlanUsageLogic.renewsSoon(account)
                VStack(alignment: .leading, spacing: 6) {
                    if renewsSoon {
                        Text(verbatim: renewsText)
                            .font(.caption2)
                            .foregroundStyle(Theme.warning)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(Array(groups.enumerated()), id: \.element.key) { index, group in
                        row(group, first: index == 0, resets: resets, renewsSoon: renewsSoon)
                    }
                }
            }
        }
    }

    private var renewsText: String {
        if let at = PlanUsageLogic.renewsAt(account, now: now) {
            return String(localized: "Its limit renews by itself in \(UsageFormat.duration(at - now, locale: locale)), so a reset now is mostly wasted.")
        }
        return String(localized: "Its limit renews by itself soon, so a reset now is mostly wasted.")
    }

    private func row(_ group: PlanUsageLogic.ResetGroup, first: Bool, resets: PoolResets,
                     renewsSoon: Bool) -> some View {
        let grant = PlanUsageLogic.resetToUse(pool, account, state: state, now: now, grants: group.grants)
        let fit = grant.map { PlanUsageLogic.grantFit(account, $0, now: now) }
        var wontHelp = false
        var parts = [PoolText.group(group)]
        if let at = group.expiresAt {
            parts.append(String(localized: "expires \(UsageFormat.date(at, locale: locale, now: now))"))
        }
        if grant == nil && group.kind != "other" {
            if let cooldown = resets.cooldownUntil, cooldown > now {
                parts.append(String(localized: "next one usable \(UsageFormat.date(cooldown, locale: locale, now: now))"))
            } else if group.grants.contains(where: { $0.usableNow && $0.requiresLimit }) {
                parts.append(String(localized: "Usable once you reach a limit"))
            } else {
                parts.append(String(localized: "Can’t be used right now"))
            }
        }
        switch fit {
        case .wontHelp(_, let limit):
            wontHelp = true
            parts.append(limit == "weekly"
                         ? String(localized: "won’t help now: the account is at its general weekly limit, which this doesn’t refill")
                         : String(localized: "won’t help now: the account is at its 5-hour limit, which this doesn’t refill"))
        case .givesBackOnly(let model):
            parts.append(String(localized: "at the general weekly limit it frees up only what \(model) used this week"))
        default:
            break
        }
        if first && resets.autoRedeem == true {
            parts.append(String(localized: "the pool uses one at its limit"))
        }
        let busy = model.busyAccounts.contains(account.name)
        let blocked = wontHelp
        let line = parts.joined(separator: " · ")
        return HStack(alignment: .center, spacing: 8) {
            Text(verbatim: line)
                .font(.caption2)
                .foregroundStyle(blocked ? Theme.warning : Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let grant {
                Button {
                    actions.confirm(.poolReset(account: account, grant: grant, renewsSoon: renewsSoon))
                } label: {
                    Label("Use Reset", systemImage: "arrow.counterclockwise")
                        .font(.caption2.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .tint(Theme.accent)
                .disabled(busy || blocked)
            }
        }
    }
}

/// One window of a pool account: amber from the pool's switch threshold, the
/// reserve's line, and where its use came from.
struct PoolWindowRow: View {
    let window: PlanUsageWindow
    let threshold: Double
    let reserveAt: Double?
    let sources: PoolWindowSources?
    let now: TimeInterval
    @Environment(\.locale) private var locale

    var body: some View {
        let split = PlanUsageLogic.splitPercent(window.usedPercent)
        let reset = PlanUsageLogic.hasReset(window, now: now)
        let level = reset ? PlanUsageLogic.Level.normal : PlanUsageLogic.poolUsageLevel(window.usedPercent,
                                                                                         threshold: threshold)
        let estimate = PlanUsageLogic.windowSplit(window, sources, now: now)
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: UsageText.windowTitle(window))
                    .font(.caption)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(verbatim: UsageText.used(split.used, locale: locale))
                    .font(.mono(12, weight: .medium))
                    .foregroundStyle(reset ? Theme.textTertiary : level.textTint)
            }
            UsageBar(used: Double(split.used), level: level, elsewhere: elsewhere(estimate),
                     reserveAt: reserveAt, faded: reset, height: 5)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: UsageText.left(split.left, locale: locale))
                Spacer(minLength: 8)
                Text(verbatim: UsageText.reset(window, now: now, locale: locale))
                    .multilineTextAlignment(.trailing)
            }
            .font(.caption2)
            .foregroundStyle(Theme.textSecondary)
            if let estimate {
                PoolSourcesLine(split: estimate)
            }
        }
    }

    private func elsewhere(_ estimate: PlanUsageLogic.WindowSplit?) -> (from: Double, to: Double)? {
        guard case .split(let used, let pool, let elsewhere, _, _, _, _, _)? = estimate, elsewhere > 0 else { return nil }
        return (Double(pool), Double(used))
    }
}

/// "18% from the pool · 8% elsewhere (estimate)", and what that means.
struct PoolSourcesLine: View {
    let split: PlanUsageLogic.WindowSplit
    @State private var showInfo = false
    @Environment(\.locale) private var locale

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(verbatim: text)
                .font(.caption2)
                .foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                showInfo = true
            } label: {
                Image(systemName: "info.circle")
                    .font(.caption2)
                    .foregroundStyle(Theme.textTertiary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Where this use came from"))
            .popover(isPresented: $showInfo) {
                info
                    .presentationCompactAdaptation(.popover)
            }
        }
    }

    private func pct(_ value: Int) -> String { UsageFormat.percent(value, locale: locale) }

    private var text: String {
        switch split {
        case .learning(_, let evidence):
            return evidence > 0
                ? String(localized: "From the pool vs. elsewhere: not enough data yet · at least \(pct(evidence)) elsewhere")
                : String(localized: "From the pool vs. elsewhere: not enough data yet")
        case .split(_, let pool, let elsewhere, _, _, _, let quality, _):
            let how: String
            switch quality {
            case "exact": how = String(localized: "no pool requests this period")
            case "rough": how = String(localized: "rough estimate")
            default: how = String(localized: "estimate")
            }
            return String(localized: "\(pct(pool)) from the pool · \(pct(elsewhere)) elsewhere (\(how))")
        }
    }

    private var notes: [String] {
        var lines: [String] = []
        switch split {
        case .learning(_, let evidence):
            lines.append(String(localized: "The pool needs a few more of its own requests on this account to learn what each percent costs."))
            if evidence > 0 { lines.append(evidenceText(evidence)) }
        case .split(_, _, _, let low, let high, let evidence, let quality, let partial):
            if quality == "exact" {
                lines.append(String(localized: "The pool sent nothing on this account this period, so all of it came from elsewhere."))
            } else if high > low {
                lines.append(String(localized: "Likely between \(pct(low)) and \(pct(high)) elsewhere."))
            }
            if evidence > 0 && quality != "exact" { lines.append(evidenceText(evidence)) }
            if partial {
                lines.append(String(localized: "The pool’s records start after this period began, so part of “elsewhere” may be the pool’s own earlier use."))
            }
        }
        return lines
    }

    private func evidenceText(_ evidence: Int) -> String {
        String(localized: "At least \(pct(evidence)) is certain: the meter rose while the pool sent nothing on this account.")
    }

    private var info: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text("Where this use came from").font(.subheadline.weight(.semibold))
                Text("From the pool: requests sent through this account pool.")
                Text("Elsewhere: any other use of this subscription — claude.ai on the web, the Claude desktop and mobile apps, Claude Code run outside the pool, or other people signed in to the account.")
                Text("The limit counts all of it. The pool estimates its own part from what its requests cost and what each percent of this account’s limit has cost before; the rest is elsewhere.")
                    .foregroundStyle(Theme.textSecondary)
                ForEach(notes, id: \.self) { line in
                    Text(verbatim: line)
                }
            }
            .font(.caption)
            .fixedSize(horizontal: false, vertical: true)
            .padding(14)
            .frame(width: 300, alignment: .leading)
        }
        .frame(maxHeight: 420)
    }
}
