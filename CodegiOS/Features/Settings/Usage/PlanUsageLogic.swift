import Foundation

/// How the Usage screen reads a report, ported from codeg desktop's
/// `src/lib/plan-usage.ts`, `src/lib/limit-resets.ts` and
/// `src/lib/antigravity-quota.ts`, so the phone draws the same states from the
/// same numbers. Every function takes `now` (epoch seconds).
enum PlanUsageLogic {
    /// A reading older than this is stale.
    static let staleAfter: TimeInterval = 60 * 60
    /// Pool numbers this old are no longer being refreshed.
    static let poolStaleAfter: TimeInterval = 10 * 60
    /// Google's "running low" mark for an Antigravity window.
    static let antigravityLowPercent: Double = 20
    static let antigravityAskIntervalMinutes = 10

    // MARK: - Windows

    enum Level: Equatable { case normal, high, critical }

    /// Whole-number used / left percentages that add up to 100: "100% used"
    /// only once full, "0% used" only while nothing is used.
    static func splitPercent(_ usedPercent: Double) -> (used: Int, left: Int) {
        let raw = usedPercent.isFinite ? min(100, max(0, usedPercent)) : 0
        var used = Int(raw.rounded())
        if raw > 0 && used == 0 { used = 1 }
        if raw < 100 && used == 100 { used = 99 }
        return (used, 100 - used)
    }

    static func usageLevel(_ usedPercent: Double) -> Level {
        if usedPercent >= 90 { return .critical }
        if usedPercent >= 75 { return .high }
        return .normal
    }

    /// Amber from the pool's switch threshold, red once the window is full.
    static func poolUsageLevel(_ usedPercent: Double, threshold: Double) -> Level {
        if usedPercent >= 100 { return .critical }
        if usedPercent >= threshold { return .high }
        return .normal
    }

    /// The window rolled over after its reading was taken.
    static func hasReset(_ window: PlanUsageWindow, now: TimeInterval) -> Bool {
        guard let at = window.resetsAt else { return false }
        return at <= now
    }

    static func isStale(_ snapshot: PlanUsageSnapshot, now: TimeInterval) -> Bool {
        now - snapshot.observedAt > staleAfter
    }

    /// When the window was reported, if more than a minute before its
    /// snapshot.
    static func windowLagSince(_ window: PlanUsageWindow, snapshot: PlanUsageSnapshot) -> TimeInterval? {
        guard let at = window.observedAt else { return nil }
        return snapshot.observedAt - at > 60 ? at : nil
    }

    /// A window's name, as the desktop's `windowName`.
    enum WindowName: Equatable {
        case session5h
        case sessionSpan(String)
        case weekly
        case weeklyModel(String)
        case weeklyWithExtra
        case extraUsage
        case monthly
        case daily
        case creditPeriod
        case other(String)
    }

    static func windowName(_ window: PlanUsageWindow) -> WindowName {
        switch window.kind {
        case "session":
            return window.windowMinutes == 300 ? .session5h : .sessionSpan(window.label)
        case "weekly":
            return .weekly
        case "weekly_model":
            return .weeklyModel(window.label)
        default:
            switch window.id {
            case "overage": return .extraUsage
            case "monthly": return .monthly
            case "daily": return .daily
            case "period": return .creditPeriod
            case "seven_day_overage_included": return .weeklyWithExtra
            default: return .other(window.label)
            }
        }
    }

    // MARK: - Balances

    enum BalanceLine: Equatable {
        case paygOff
        case paygUsed(used: Double, limit: Double)
        case paygLeft(Double)
        case prepaidNone
        case prepaidLeft(Double)
        case creditsUnlimited
        case creditsLeft(Double)
    }

    static func balanceLine(_ balance: PlanUsageBalance) -> BalanceLine? {
        switch balance.id {
        case "pay_as_you_go":
            if let limit = balance.limit, limit <= 0 { return .paygOff }
            if let limit = balance.limit, let used = balance.used { return .paygUsed(used: used, limit: limit) }
            if let remaining = balance.remaining { return .paygLeft(remaining) }
            return nil
        case "prepaid":
            guard let remaining = balance.remaining else { return nil }
            return remaining > 0 ? .prepaidLeft(remaining) : .prepaidNone
        case "credits":
            if balance.unlimited == true { return .creditsUnlimited }
            guard let remaining = balance.remaining else { return nil }
            return .creditsLeft(remaining)
        default:
            return nil
        }
    }

    // MARK: - The account pool

    /// The pool when it has accounts to show; a configured pool that never
    /// answered has none, and the agent's own reading stands in for it.
    static func activePool(_ report: PlanUsageReport?) -> PlanUsagePool? {
        guard let pool = report?.pool, !pool.accounts.isEmpty else { return nil }
        return pool
    }

    /// A configured pool that never answered.
    static func unansweredPool(_ report: PlanUsageReport?) -> PlanUsagePool? {
        guard let pool = report?.pool, pool.accounts.isEmpty, pool.error != nil else { return nil }
        return pool
    }

    static func isPoolStale(_ pool: PlanUsagePool, now: TimeInterval) -> Bool {
        pool.stale || now - pool.checkedAt > poolStaleAfter
    }

    private static let heldStates: Set<String> = ["exhausted", "reserved", "at_threshold", "cooling_down"]

    /// The account's state now: a hold that has run out counts as over.
    static func accountState(_ account: PoolAccount, now: TimeInterval) -> String {
        if heldStates.contains(account.state), let until = account.blockedUntil, until <= now {
            return "available"
        }
        return account.state
    }

    /// A failing usage check worth a word, and how old the numbers are
    /// (`age` nil when there is no reading at all).
    static func probeWarning(_ account: PoolAccount, now: TimeInterval) -> (age: TimeInterval?, status: Int?)? {
        guard (account.probeFailures ?? 0) > 0 else { return nil }
        guard let at = account.observedAt, at > 0 else { return (nil, account.probeErrorStatus) }
        let age = max(0, now - at)
        return age > poolStaleAfter ? (age, account.probeErrorStatus) : nil
    }

    /// The accounts in the order new requests take them, and whether the pool
    /// has an order at all. API providers follow the Claude accounts.
    static func poolOrder(_ pool: PlanUsagePool) -> (accounts: [PoolAccount], ordered: Bool) {
        let claude = pool.accounts.filter { !$0.isProvider }
        let providers = pool.accounts.filter(\.isProvider)
        if claude.contains(where: { $0.priority != nil }) {
            let sorted = claude.enumerated().sorted { x, y in
                let rx = x.element.priority ?? .infinity
                let ry = y.element.priority ?? .infinity
                if rx != ry { return rx < ry }
                return x.offset < y.offset
            }.map(\.element)
            return (sorted + providers, true)
        }
        if let preferred = claude.first(where: \.preferred) {
            return ([preferred] + claude.filter { $0.name != preferred.name } + providers, true)
        }
        return (claude + providers, false)
    }

    /// `list` with the item at `from` moved to `to`.
    static func move<T>(_ list: [T], from: Int, to: Int) -> [T] {
        var next = list
        guard next.indices.contains(from) else { return list }
        let item = next.remove(at: from)
        next.insert(item, at: max(0, min(to, next.count)))
        return next
    }

    /// The account the pool serves from now.
    static func servingAccount(_ pool: PlanUsagePool) -> PoolAccount? {
        pool.accounts.first(where: \.serving) ?? pool.accounts.first(where: \.enabled)
    }

    /// The next reset of any enabled account's window still ahead.
    static func nextReset(_ pool: PlanUsagePool, now: TimeInterval) -> TimeInterval? {
        var next: TimeInterval?
        for account in pool.accounts where account.enabled {
            for window in account.windows {
                if let at = window.resetsAt, at > now, next.map({ at < $0 }) ?? true { next = at }
            }
        }
        return next
    }

    /// Every enabled account is held back; `resumesAt` is when the first
    /// frees up.
    static func exhaustion(_ pool: PlanUsagePool, now: TimeInterval) -> (exhausted: Bool, resumesAt: TimeInterval?) {
        guard pool.exhausted else { return (false, nil) }
        if let at = pool.resumesAt, at <= now { return (false, nil) }
        return (true, pool.resumesAt)
    }

    /// A pool window's use split by where it came from.
    enum WindowSplit: Equatable {
        case split(used: Int, pool: Int, elsewhere: Int, low: Int, high: Int, evidence: Int,
                   quality: String, partial: Bool)
        case learning(used: Int, evidence: Int)
    }

    static func windowSplit(_ window: PlanUsageWindow, _ sources: PoolWindowSources?,
                            now: TimeInterval) -> WindowSplit? {
        guard let sources, !hasReset(window, now: now) else { return nil }
        let used = splitPercent(window.usedPercent).used
        guard used > 0 else { return nil }
        func whole(_ value: Double?, _ fallback: Int) -> Int {
            guard let value, value.isFinite else { return fallback }
            return min(used, max(0, Int(value.rounded())))
        }
        let evidence = whole(sources.evidencePercent, 0)
        if sources.state == "learning" { return .learning(used: used, evidence: evidence) }
        guard let raw = sources.elsewherePercent, raw.isFinite else { return nil }
        let elsewhere = max(whole(raw, 0), evidence)
        let low = min(whole(sources.elsewhereLow, elsewhere), elsewhere)
        let high = max(whole(sources.elsewhereHigh, elsewhere), elsewhere)
        let partial = sources.partial == true
        let quality: String
        if sources.noPoolUse == true && !partial {
            quality = "exact"
        } else if partial || (sources.confidence != "high" && sources.confidence != "medium") {
            quality = "rough"
        } else {
            quality = "estimate"
        }
        return .split(used: used, pool: used - elsewhere, elsewhere: elsewhere, low: low, high: high,
                      evidence: evidence, quality: quality, partial: partial)
    }

    // MARK: - A pool account's resets

    private static let heldByLimit: Set<String> = ["exhausted", "reserved", "at_threshold", "cooling_down"]
    private static let recheckStates: Set<String> = ["cooling_down", "reserved", "at_threshold"]
    private static let generalWindows: Set<String> = ["five_hour", "seven_day"]

    static func offersRecheck(_ pool: PlanUsagePool, state: String) -> Bool {
        pool.resetsSupported == true && recheckStates.contains(state)
    }

    /// The windows the account is at its limit in now.
    static func limitsReached(_ account: PoolAccount, now: TimeInterval) -> [String] {
        (account.resets?.limitsReached ?? []).filter { id in
            guard let at = account.windows.first(where: { $0.id == id })?.resetsAt else { return true }
            return at > now
        }
    }

    private static func grantUsable(_ pool: PlanUsagePool, _ account: PoolAccount, _ grant: PoolResetGrant,
                                    now: TimeInterval, atLimit: Bool) -> Bool {
        guard pool.resetsSupported == true, let resets = account.resets, account.enabled else { return false }
        if account.isProvider || resets.eligible == false { return false }
        if let cooldown = resets.cooldownUntil, cooldown > now { return false }
        return grant.usableNow
            && grant.count > 0
            && !grant.refills.isEmpty
            && (grant.expiresAt.map { $0 > now } ?? true)
            && (!grant.requiresLimit || atLimit)
    }

    /// The grant a "Use Reset" takes on a pool account, from `grants` (all of
    /// the account's by default).
    static func resetToUse(_ pool: PlanUsagePool, _ account: PoolAccount, state: String, now: TimeInterval,
                           grants: [PoolResetGrant]? = nil) -> PoolResetGrant? {
        guard let resets = account.resets else { return nil }
        let atLimit = heldByLimit.contains(state)
        let usable = (grants ?? resets.grants).filter {
            grantUsable(pool, account, $0, now: now, atLimit: atLimit)
        }
        return usable.first { $0.id == resets.nextGrantId } ?? usable.first
    }

    enum GrantFit: Equatable {
        case fits
        case unknown
        /// It refills only one model's weekly limit while the account is at a
        /// limit every request meets: `weekly` or `session`.
        case wontHelp(model: String, limit: String)
        case givesBackOnly(model: String)
    }

    static func grantFit(_ account: PoolAccount, _ grant: PoolResetGrant, now: TimeInterval) -> GrantFit {
        if grant.refills.isEmpty { return .unknown }
        if grant.kind != "model_weekly" { return .fits }
        let general = limitsReached(account, now: now).filter { generalWindows.contains($0) }
        if general.isEmpty { return .fits }
        let model = grant.model ?? ""
        let modelUsed = grant.refills.contains { id in
            (account.windows.first { $0.id == id }?.usedPercent ?? 0) > 0
        }
        if grant.givesBackWeekly == true && modelUsed && general == ["seven_day"] {
            return .givesBackOnly(model: model)
        }
        return .wontHelp(model: model, limit: general.contains("seven_day") ? "weekly" : "session")
    }

    struct ResetGroup: Equatable, Identifiable {
        let key: String
        let kind: String
        let model: String?
        var count: Int
        var expiresAt: TimeInterval?
        var grants: [PoolResetGrant]

        var id: String { key }
    }

    /// A pool account's grants by what they refill.
    static func resetGroups(_ account: PoolAccount) -> [ResetGroup] {
        var groups: [ResetGroup] = []
        for grant in account.resets?.grants ?? [] where grant.count > 0 {
            let model = grant.kind == "model_weekly" ? grant.model : nil
            let key = "\(grant.kind)|\(model ?? "")"
            if let index = groups.firstIndex(where: { $0.key == key }) {
                groups[index].count += grant.count
                groups[index].grants.append(grant)
                if let at = grant.expiresAt, groups[index].expiresAt.map({ at < $0 }) ?? true {
                    groups[index].expiresAt = at
                }
            } else {
                groups.append(ResetGroup(key: key, kind: grant.kind, model: model, count: grant.count,
                                         expiresAt: grant.expiresAt, grants: [grant]))
            }
        }
        return groups
    }

    /// The grant the pool would use on an account now, for "Reset available".
    static func recommendedGrant(_ pool: PlanUsagePool, _ account: PoolAccount,
                                 now: TimeInterval) -> PoolResetGrant? {
        guard let resets = account.resets, resets.recommended == true, resets.renewsSoon != true else { return nil }
        let usable = resets.grants.filter { grant in
            if !grantUsable(pool, account, grant, now: now, atLimit: true) { return false }
            if case .wontHelp = grantFit(account, grant, now: now) { return false }
            return true
        }
        if let id = resets.recommendedGrantId { return usable.first { $0.id == id } }
        return usable.first { $0.id == resets.nextGrantId } ?? usable.first
    }

    struct ResetPick: Equatable, Identifiable {
        let account: PoolAccount
        let grant: PoolResetGrant

        var id: String { account.name }
    }

    /// Each account the pool would use a reset on now, with the grant.
    static func resetRecommendations(_ pool: PlanUsagePool?, now: TimeInterval) -> [ResetPick] {
        guard let pool, !pool.stale, pool.resetsSupported == true else { return [] }
        var picks: [ResetPick] = []
        for account in pool.accounts where !account.isProvider && account.enabled {
            if let grant = recommendedGrant(pool, account, now: now) {
                picks.append(ResetPick(account: account, grant: grant))
            }
        }
        return picks
    }

    static func renewsSoon(_ account: PoolAccount) -> Bool {
        account.resets?.renewsSoon == true
    }

    private static func wallWindowID(_ wall: String) -> String {
        switch wall {
        case "general": return "seven_day"
        case "session": return "five_hour"
        default: return "seven_day_\(wall)"
        }
    }

    /// When the limits an account is at renew by themselves.
    static func renewsAt(_ account: PoolAccount, now: TimeInterval) -> TimeInterval? {
        guard let resets = account.resets else { return nil }
        let ids = (resets.wall?.isEmpty == false) ? resets.wall!.map(wallWindowID) : limitsReached(account, now: now)
        var latest: TimeInterval?
        for id in ids {
            let fromReading = account.windows.first { $0.id == id }?.resetsAt
            let at = id == "seven_day" ? (resets.weeklyRenewsAt ?? fromReading) : fromReading
            if let at, at > now, latest.map({ at > $0 }) ?? true { latest = at }
        }
        return latest
    }

    // MARK: - Codex resets

    struct LimitResetGroup: Equatable, Identifiable {
        let key: String
        let kind: String
        let label: String?
        let description: String?
        var count: Int
        var expiresAt: TimeInterval?
        /// What a tap uses: the one that expires first.
        var resetID: String?

        var id: String { key }
    }

    static func groupLimitResets(_ items: [LimitResetItem]) -> [LimitResetGroup] {
        var groups: [LimitResetGroup] = []
        for item in items where item.count > 0 {
            let key = "\(item.kind)|\(item.label ?? "")"
            if let index = groups.firstIndex(where: { $0.key == key }) {
                groups[index].count += item.count
                if let at = item.expiresAt, groups[index].expiresAt.map({ at < $0 }) ?? true {
                    groups[index].expiresAt = at
                    groups[index].resetID = item.id
                }
            } else {
                groups.append(LimitResetGroup(key: key, kind: item.kind, label: item.label,
                                              description: item.description, count: item.count,
                                              expiresAt: item.expiresAt, resetID: item.id))
            }
        }
        return groups
    }

    static func soonestExpiry(_ resets: ProviderLimitResets?) -> TimeInterval? {
        var soonest: TimeInterval?
        for item in resets?.items ?? [] where item.count > 0 {
            if let at = item.expiresAt, soonest.map({ at < $0 }) ?? true { soonest = at }
        }
        return soonest
    }

    // MARK: - Antigravity and Mistral

    /// An epoch-like placeholder (before 2020) is no reset time.
    static func realResetTime(_ at: TimeInterval?) -> TimeInterval? {
        guard let at, at.isFinite else { return nil }
        return at < 1_577_836_800 ? nil : at
    }

    static func isLow(_ bucket: AntigravityQuotaBucket) -> Bool {
        bucket.disabled != true && (bucket.remainingPercent.map { $0 <= antigravityLowPercent } ?? false)
    }

    /// A bucket as a window the shared bar draws.
    static func bucketWindow(_ bucket: AntigravityQuotaBucket, observedAt: TimeInterval) -> PlanUsageWindow {
        let left = bucket.remainingPercent ?? 100
        let kind: String
        let minutes: Int?
        switch bucket.kind {
        case "five_hour": kind = "session"; minutes = 300
        case "weekly": kind = "weekly"; minutes = 10_080
        default: kind = "other"; minutes = nil
        }
        return PlanUsageWindow(id: bucket.id, kind: kind, label: bucket.label ?? bucket.window,
                               usedPercent: min(100, max(0, 100 - left)),
                               resetsAt: realResetTime(bucket.resetsAt), windowMinutes: minutes,
                               observedAt: observedAt)
    }

    /// The Antigravity card shows once the CLI is here, or while Antigravity
    /// is on in codeg or was used lately.
    static func showsAntigravity(_ report: ProviderUsageReport?) -> Bool {
        guard let report, let read = report.antigravity else { return false }
        if read.state != "not_installed" { return true }
        return read.agentEnabled == true || (report.unreported ?? []).contains { $0.agentType == "antigravity" }
    }

    /// The Mistral card shows when Pi used Mistral this month or the month
    /// before, or the plan was set up.
    static func showsMistral(_ report: ProviderUsageReport?) -> Bool {
        guard let read = report?.mistral else { return false }
        return read.configured || read.calls > 0 || read.previousPeriodCalls > 0
    }

    /// The Mistral Vibe card shows once `vibe-acp` is installed on the server.
    static func showsMistralVibe(_ report: ProviderUsageReport?) -> Bool {
        guard let read = report?.mistralVibe else { return false }
        return read.state != "not_installed"
    }

    /// Amber from this share of the month's Vibe allowance used.
    static let vibeWarnPercent: Double = 80

    /// Red once the allowance is used up and pay-as-you-go is off (Vibe
    /// pauses), amber from 80%.
    static func vibeLevel(_ allowance: MistralVibeAllowance) -> Level {
        let used = allowance.usedPercent ?? 0
        if used >= 100 && allowance.paygEnabled != true { return .critical }
        if used >= vibeWarnPercent { return .high }
        return .normal
    }

    /// The plan's name as Mistral gives it ("Pro"), else its raw name.
    static func vibePlanLabel(_ allowance: MistralVibeAllowance?) -> String? {
        for value in [allowance?.planTitle, allowance?.planName] {
            if let text = value?.trimmingCharacters(in: .whitespaces), !text.isEmpty { return text }
        }
        return nil
    }

    /// Grok gets a card once it has a reading, or once the ask said
    /// something other than "not installed".
    static func showsGrok(_ snapshot: PlanUsageSnapshot?, _ read: GrokUsageRead?) -> Bool {
        if snapshot != nil { return true }
        guard let read else { return false }
        return read.state != "not_installed"
    }

    /// Mistral settings the server accepts: credits 0–100,000, day 1–31.
    static func validMistral(credits: String, day: String) -> (credits: Double, day: Int)? {
        let trimmed = credits.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard !trimmed.isEmpty, let value = Double(trimmed), value.isFinite, value >= 0, value <= 100_000,
              let dayValue = Int(day.trimmingCharacters(in: .whitespaces)), (1...31).contains(dayValue)
        else { return nil }
        return (value, dayValue)
    }

    /// A reserve the pool takes: a whole percent from 1 to 99.
    static func validReserve(_ text: String) -> Int? {
        guard let value = Int(text.trimmingCharacters(in: .whitespaces)), (1...99).contains(value) else { return nil }
        return value
    }

    /// A name maxpool's CLI reads as one value: up to 64 characters, no
    /// control characters, not starting with a dash or only digits. nil when
    /// it can be sent, else why not.
    static func renameProblem(_ raw: String) -> String? {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return String(localized: "An account needs a name.") }
        if name.count > 64 { return String(localized: "An account name is at most 64 characters.") }
        if name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) {
            return String(localized: "An account name can’t contain line breaks.")
        }
        if name.hasPrefix("-") || name.allSatisfy(\.isASCIIDigit) {
            return String(localized: "An account name can’t start with a dash or be only digits.")
        }
        return nil
    }
}

private extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}

// MARK: - Formatting

/// Times, money and token counts as the Usage screen writes them, in the
/// screen's locale.
enum UsageFormat {
    /// A short span — `2d 4h`, `2h 14m`, `14m`, `<1m` — two units at most,
    /// never rounded up.
    static func duration(_ seconds: TimeInterval, locale: Locale) -> String {
        let total = max(0, Int(seconds.isFinite ? seconds : 0))
        let formatter = DateComponentsFormatter()
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        formatter.calendar = calendar
        formatter.unitsStyle = .abbreviated
        formatter.maximumUnitCount = 2
        if total < 60 {
            formatter.allowedUnits = [.minute]
            return "<" + (formatter.string(from: 60) ?? "1m")
        }
        let days = total / 86_400
        let floored: Int
        if days > 0 {
            formatter.allowedUnits = [.day, .hour]
            floored = total - total % 3_600
        } else {
            formatter.allowedUnits = [.hour, .minute]
            floored = total - total % 60
        }
        return formatter.string(from: TimeInterval(floored)) ?? "\(floored / 60)m"
    }

    /// `Fri, Sep 26, 6:00 PM`; the year only when it isn't this one.
    static func absolute(_ epoch: TimeInterval, locale: Locale, now: TimeInterval) -> String {
        let date = Date(timeIntervalSince1970: epoch)
        var style = Date.FormatStyle(locale: locale)
            .weekday(.abbreviated).month(.abbreviated).day().hour().minute()
        if !sameYear(epoch, now) { style = style.year() }
        return date.formatted(style)
    }

    /// When a hold ends: the time within 20 hours, else weekday and time.
    static func holdEnd(_ epoch: TimeInterval, locale: Locale, now: TimeInterval) -> String {
        let date = Date(timeIntervalSince1970: epoch)
        var style = Date.FormatStyle(locale: locale).hour().minute()
        if epoch - now >= 20 * 3600 { style = style.weekday(.abbreviated) }
        return date.formatted(style)
    }

    /// An expiry as a date: `Dec 10`, with the year when it isn't this one.
    static func date(_ epoch: TimeInterval, locale: Locale, now: TimeInterval) -> String {
        let date = Date(timeIntervalSince1970: epoch)
        var style = Date.FormatStyle(locale: locale).month(.abbreviated).day()
        if !sameYear(epoch, now) { style = style.year() }
        return date.formatted(style)
    }

    private static func sameYear(_ a: TimeInterval, _ b: TimeInterval) -> Bool {
        let calendar = Calendar(identifier: .gregorian)
        return calendar.component(.year, from: Date(timeIntervalSince1970: a))
            == calendar.component(.year, from: Date(timeIntervalSince1970: b))
    }

    static func usd(_ amount: Double, locale: Locale) -> String {
        (amount.isFinite ? amount : 0).formatted(
            .currency(code: "USD").precision(.fractionLength(2)).locale(locale))
    }

    /// A balance: dollars as money, credits as a plain number.
    static func balance(_ amount: Double, unit: String, locale: Locale) -> String {
        if unit == "usd" { return usd(amount, locale: locale) }
        return (amount.isFinite ? amount : 0).formatted(.number.precision(.fractionLength(0...2)).locale(locale))
    }

    /// `14.4M`, `512K`, `980`.
    static func tokens(_ count: Int) -> String {
        let value = Double(count)
        func short(_ scaled: Double, _ suffix: String) -> String {
            let text = scaled >= 100 ? String(format: "%.0f", scaled) : String(format: "%.1f", scaled)
            let trimmed = text.hasSuffix(".0") ? String(text.dropLast(2)) : text
            return trimmed + suffix
        }
        if value >= 1_000_000_000 { return short(value / 1_000_000_000, "B") }
        if value >= 1_000_000 { return short(value / 1_000_000, "M") }
        if value >= 1_000 { return short(value / 1_000, "K") }
        return String(count)
    }

    /// `26%`.
    static func percent(_ value: Int, locale: Locale) -> String {
        (Double(value) / 100).formatted(.percent.precision(.fractionLength(0)).locale(locale))
    }
}
