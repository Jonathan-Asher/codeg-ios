import Foundation
import Observation

/// A short message after an action, as the desktop's toasts say it.
struct UsageNotice: Equatable, Identifiable {
    enum Tone: Equatable { case success, info, warning, error }

    let id = UUID()
    let tone: Tone
    let text: String
    var detail: String?
}

/// What Settings › Usage & Subscriptions shows for one server and what its
/// buttons do: the plan readings (`get_plan_usage`), the asked providers
/// (`get_provider_usage`), Codex's resets (`get_limit_resets`) and whether the
/// server can manage its account pool (`usage_pool_manage_info`), each loaded
/// on its own so a slow one (asking Grok, Codex's app-server) doesn't hold
/// the rest back. A failed change says the server's words, as the desktop
/// does.
@MainActor
@Observable
final class UsageModel {
    /// An order just asked for, shown until the next reading of the pool.
    struct PendingOrder: Equatable {
        let checkedAt: TimeInterval
        let names: [String]
    }

    enum ContinueState: Equatable { case idle, running, done, failed }

    private(set) var report: PlanUsageReport?
    private(set) var reportError: String?
    private(set) var loadingReport = true
    private(set) var providers: ProviderUsageReport?
    private(set) var providersError: String?
    private(set) var loadingProviders = true
    private(set) var resets: LimitResetsReport?
    private(set) var loadingResets = true
    private(set) var manage: PoolManageInfo?
    private(set) var refreshing = false
    private(set) var pendingOrder: PendingOrder?
    /// Accounts with a change on its way.
    private(set) var busyAccounts: Set<String> = []
    private(set) var restarting = false
    /// The Codex reset row being used (its group key).
    private(set) var usingCodexReset: String?
    /// What the last Codex reset came to, under its card.
    private(set) var codexResetMessage: UsageNotice?
    /// Codex sessions paused at their limit that can continue after a reset.
    private(set) var pausedAfterReset: [Int] = []
    private(set) var continueState: ContinueState = .idle
    var notice: UsageNotice?

    @ObservationIgnored let transport: (any UsageTransport)?
    /// The screen's clock; tests fix it to the fixtures' time.
    @ObservationIgnored var clock: () -> Date = { Date() }

    init(transport: (any UsageTransport)?) {
        self.transport = transport
    }

    var now: TimeInterval { clock().timeIntervalSince1970 }

    var pool: PlanUsagePool? { PlanUsageLogic.activePool(report) }

    /// The pool's account changes can be made from here.
    var canManagePool: Bool { manage?.available == true && pool != nil }

    var grokSnapshot: PlanUsageSnapshot? {
        report?.snapshot("grok") ?? providers?.grok?.snapshot
    }

    // MARK: - Loading

    /// Read everything; `force` asks past the server's caches (Codex's logs,
    /// Grok's two-minute answer, the reset listing), as the desktop's Refresh.
    func load(force: Bool = false) async {
        guard transport != nil else {
            let message = String(localized: "No server selected.")
            reportError = message
            loadingReport = false
            loadingProviders = false
            loadingResets = false
            return
        }
        if force { refreshing = true }
        async let readReport: Void = loadReport(force: force)
        async let readProviders: Void = loadProviders(force: force)
        async let readResets: Void = loadResets(force: force)
        async let readManage: Void = loadManage()
        _ = await (readReport, readProviders, readResets, readManage)
        refreshing = false
    }

    func loadReport(force: Bool = false) async {
        guard let transport else { return }
        do {
            report = try await transport.planUsage(force: force)
            reportError = nil
        } catch {
            reportError = Self.describe(error)
        }
        loadingReport = false
    }

    func loadProviders(force: Bool = false) async {
        guard let transport else { return }
        do {
            providers = try await transport.providerUsage(force: force)
            providersError = nil
        } catch {
            providersError = Self.describe(error)
        }
        loadingProviders = false
    }

    func loadResets(force: Bool = false) async {
        guard let transport else { return }
        if let fresh = try? await transport.limitResets(force: force) { resets = fresh }
        loadingResets = false
    }

    func loadManage() async {
        guard let transport else { return }
        if let info = try? await transport.poolManageInfo() { manage = info }
    }

    /// The pool and its management state again, after a change.
    private func afterPoolChange() async {
        async let readReport: Void = loadReport(force: true)
        async let readManage: Void = loadManage()
        _ = await (readReport, readManage)
    }

    // MARK: - Order

    /// The pool's accounts in the order new requests take them, with an
    /// order just asked for shown at once.
    func orderedAccounts(_ pool: PlanUsagePool) -> (accounts: [PoolAccount], ordered: Bool) {
        let base = PlanUsageLogic.poolOrder(pool)
        guard let pending = pendingOrder, pending.checkedAt == pool.checkedAt else { return base }
        let byName = Dictionary(base.accounts.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        let claude = pending.names.compactMap { byName[$0] }
        return (claude + base.accounts.filter(\.isProvider), true)
    }

    /// The Claude accounts' names in their order now.
    func orderNames() -> [String] {
        guard let pool else { return [] }
        return orderedAccounts(pool).accounts.filter { !$0.isProvider }.map(\.name)
    }

    /// Move the Claude account at `from` to `to` in the order.
    func move(from: Int, to: Int) async {
        let names = orderNames()
        guard from != to, names.indices.contains(from), names.indices.contains(to) else { return }
        await setOrder(PlanUsageLogic.move(names, from: from, to: to))
    }

    /// Store `names` (every Claude account, first to last) as the order.
    func setOrder(_ names: [String]) async {
        guard let transport, let pool else { return }
        pendingOrder = PendingOrder(checkedAt: pool.checkedAt, names: names)
        let saved = await runChange(done: String(localized: "Order saved")) {
            try await transport.poolSetOrder(names: names)
        }
        if !saved { pendingOrder = nil }
    }

    /// Drop the order for automatic balancing.
    func useAutomaticRouting() async {
        guard let transport else { return }
        pendingOrder = nil
        await runChange(done: String(localized: "New requests are now spread across the accounts")) {
            try await transport.poolSetOrder(names: nil)
        }
    }

    /// Have the pool prefer `name` while it has headroom (a pool without an
    /// order), or none.
    func setPreferred(_ name: String?) async {
        guard let transport else { return }
        let done = name.map { String(localized: "\($0) is now preferred") }
            ?? String(localized: "New requests are now spread across the accounts")
        await runChange(account: name, done: done) { try await transport.poolSetPreferred(name: name) }
    }

    // MARK: - Account changes

    func setEnabled(_ name: String, _ enabled: Bool) async {
        guard let transport else { return }
        let done = enabled ? String(localized: "\(name) is resumed") : String(localized: "\(name) is paused")
        await runChange(account: name, done: done) { try await transport.poolSetEnabled(name: name, enabled: enabled) }
    }

    /// Keep `percent` of each window in reserve (`nil`: none).
    @discardableResult
    func setReserve(_ name: String, percent: Int?, dynamic: Bool) async -> Bool {
        guard let transport else { return false }
        let done = percent.map { String(localized: "\(name) keeps \(UsageFormat.percent($0, locale: .current)) in reserve") }
            ?? String(localized: "\(name) has no reserve")
        return await runChange(account: name, done: done) {
            try await transport.poolSetReserve(name: name, percent: percent, mode: dynamic ? "dynamic" : "fixed")
        }
    }

    @discardableResult
    func rename(_ name: String, to newName: String) async -> Bool {
        guard let transport else { return false }
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        if let problem = PlanUsageLogic.renameProblem(trimmed) {
            notice = UsageNotice(tone: .error, text: problem)
            return false
        }
        return await runChange(account: name, done: String(localized: "Renamed to \(trimmed)")) {
            try await transport.poolRename(name: name, newName: trimmed)
        }
    }

    @discardableResult
    func remove(_ name: String) async -> Bool {
        guard let transport else { return false }
        return await runChange(account: name, done: String(localized: "\(name) removed")) {
            try await transport.poolRemove(name: name)
        }
    }

    /// Restart the pool's server now to apply a waiting change.
    func restartNow() async {
        guard let transport else { return }
        restarting = true
        do {
            manage = try await transport.poolRestartNow()
        } catch {
            notice = UsageNotice(tone: .error, text: Self.failed(error))
        }
        restarting = false
        await afterPoolChange()
    }

    /// A sign-in finished: say so and read the pool again.
    func signedIn(reconnected name: String?) async {
        let text = name.map { String(localized: "\($0) is signed in again") } ?? String(localized: "Account added")
        notice = UsageNotice(tone: .success, text: text,
                             detail: String(localized: "The pool picks it up within 15 seconds."))
        await afterPoolChange()
    }

    // MARK: - A pool account's resets

    /// "Recheck now": the pool reads the account's usage again. Never uses a
    /// reset.
    func recheck(_ name: String) async {
        guard let transport else { return }
        busyAccounts.insert(name)
        do {
            let result = try await transport.poolRecheck(name: name)
            if result.lifted {
                notice = UsageNotice(tone: .success, text: String(localized: "\(name) is usable again."))
            } else if result.read {
                notice = UsageNotice(tone: .info, text: String(localized: "Read \(name) again: nothing to lift yet."))
            } else {
                notice = UsageNotice(tone: .warning,
                                     text: String(localized: "The pool couldn’t read \(name)’s usage just now."))
            }
        } catch {
            notice = UsageNotice(tone: .error, text: Self.describe(error))
        }
        busyAccounts.remove(name)
        await afterPoolChange()
    }

    /// Use `grant` on the pool account `name`; `force` goes ahead though its
    /// limit renews by itself soon (only after the confirmation said so).
    func redeem(_ name: String, grant: PoolResetGrant, force: Bool) async {
        guard let transport else { return }
        busyAccounts.insert(name)
        do {
            let result = try await transport.poolRedeemReset(name: name, grantId: grant.id, force: force)
            notice = Self.poolOutcome(result)
        } catch {
            notice = UsageNotice(tone: .error, text: Self.describe(error))
        }
        busyAccounts.remove(name)
        await afterPoolChange()
    }

    static func poolOutcome(_ result: PoolRedeemResult) -> UsageNotice {
        let name = result.account
        switch result.outcome {
        case "reset":
            return UsageNotice(tone: .success, text: String(localized: "Reset used on \(name): its limits are refilled."))
        case "already_used":
            return UsageNotice(tone: .info,
                               text: String(localized: "That reset on \(name) was already used. Nothing changed just now."))
        default:
            return UsageNotice(tone: .warning,
                               text: String(localized: "Couldn’t confirm the reset on \(name) went through. Recheck it before trying again."))
        }
    }

    // MARK: - Codex resets

    /// Use the Codex reset `group` stands for (the one that expires first).
    func useCodexReset(_ group: PlanUsageLogic.LimitResetGroup) async {
        guard let transport else { return }
        usingCodexReset = group.key
        codexResetMessage = nil
        pausedAfterReset = []
        continueState = .idle
        do {
            let result = try await transport.useLimitReset(provider: "codex", id: group.resetID)
            if let fresh = result.resets {
                let others = resets?.providers.filter { $0.provider != fresh.provider } ?? []
                resets = LimitResetsReport(providers: others + [fresh])
            }
            codexResetMessage = Self.codexOutcome(result)
            if result.outcome == "reset" { pausedAfterReset = result.pausedConversations ?? [] }
        } catch {
            codexResetMessage = UsageNotice(tone: .error, text: Self.describe(error))
        }
        usingCodexReset = nil
        await loadReport(force: true)
    }

    static func codexOutcome(_ result: UseLimitResetResult) -> UsageNotice {
        switch result.outcome {
        case "reset":
            var text = String(localized: "Reset used: your limits are refilled.")
            if let left = result.resets?.available {
                text += " " + (left == 0 ? String(localized: "No resets left.")
                               : left == 1 ? String(localized: "1 reset left.")
                               : String(localized: "\(String(left)) resets left."))
            }
            return UsageNotice(tone: .success, text: text)
        case "nothing_to_reset":
            return UsageNotice(tone: .info,
                               text: String(localized: "Nothing was used: this reset only works once you reach a limit."))
        case "no_reset":
            return UsageNotice(tone: .info,
                               text: String(localized: "Nothing was used: that reset isn’t available any more."))
        case "already_used":
            return UsageNotice(tone: .info, text: String(localized: "That reset was already used. Nothing changed just now."))
        default:
            return UsageNotice(tone: .warning,
                               text: String(localized: "Couldn’t confirm the reset went through. If you’re still at the limit in a minute, try again: it won’t use a second reset."))
        }
    }

    /// Continue the Codex sessions that were paused at the limit.
    func continuePaused() async {
        guard let transport, !pausedAfterReset.isEmpty else { return }
        continueState = .running
        var failed = false
        for id in pausedAfterReset {
            do { _ = try await transport.continueLimitNow(conversationId: id) } catch { failed = true }
        }
        continueState = failed ? .failed : .done
    }

    // MARK: - Mistral

    /// Save the plan's monthly credits and billing day; the month is counted
    /// again under them.
    func saveMistral(credits: Double, billingDay: Int) async throws {
        guard let transport else { return }
        let read = try await transport.setMistralPlan(credits: credits, billingDay: billingDay)
        let old = providers
        providers = ProviderUsageReport(grok: old?.grok, antigravity: old?.antigravity, mistral: read,
                                        mistralVibe: old?.mistralVibe, unreported: old?.unreported)
    }

    // MARK: - Plumbing

    /// Run one pool change: a notice saying how it applies and the pool read
    /// again, or the server's reason. Whether it went through.
    @discardableResult
    private func runChange(account: String? = nil, done: String,
                           _ action: () async throws -> PoolChange) async -> Bool {
        if let account { busyAccounts.insert(account) }
        defer { if let account { busyAccounts.remove(account) } }
        do {
            let change = try await action()
            notice = UsageNotice(tone: .success, text: done, detail: Self.appliedText(change.applied))
            await afterPoolChange()
            return true
        } catch {
            notice = UsageNotice(tone: .error, text: Self.failed(error))
            return false
        }
    }

    static func appliedText(_ applied: String) -> String {
        switch applied {
        case "live": return String(localized: "The pool picks it up within 15 seconds.")
        case "restarting": return String(localized: "The pool restarts to apply it once no request is running.")
        default: return String(localized: "It applies the next time maxpool restarts.")
        }
    }

    static func failed(_ error: Error) -> String {
        String(localized: "That didn’t work: \(describe(error))")
    }

    static func describe(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}

/// Adding an account to the pool, or signing one in again: maxpool's sign-in
/// runs on the server, and the phone opens its link in Safari and pastes back
/// the address the browser ended on. A sign-in the server's own browser
/// finished is noticed by asking now and then.
@MainActor
@Observable
final class PoolSignInFlow {
    enum Mode: Equatable {
        case add
        case reconnect(String)
    }

    enum Phase: Equatable {
        /// Adding: the name (optional) first.
        case naming
        case starting
        case waiting(PoolSignInStart)
        case finishing(PoolSignInStart)
        case done
        case failed(String)
    }

    let mode: Mode
    var name = ""
    var pasted = ""
    private(set) var phase: Phase
    /// Why the last paste didn't work, while the same sign-in still waits.
    private(set) var retryNote: String?

    @ObservationIgnored private let transport: any UsageTransport
    /// The sign-in this flow still owns, cancelled if it's left unfinished.
    @ObservationIgnored private(set) var handle: String?

    init(mode: Mode, transport: any UsageTransport) {
        self.mode = mode
        self.transport = transport
        phase = mode == .add ? .naming : .starting
    }

    var reconnectName: String? {
        if case .reconnect(let name) = mode { return name }
        return nil
    }

    func start() async {
        phase = .starting
        retryNote = nil
        pasted = ""
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let start = try await transport.poolLoginStart(name: reconnectName == nil && !trimmed.isEmpty ? trimmed : nil,
                                                           reconnect: reconnectName)
            handle = start.handle
            phase = .waiting(start)
        } catch {
            phase = .failed(UsageModel.describe(error))
        }
    }

    /// Hand the pasted address (or code) to the waiting sign-in. Whether the
    /// account is signed in now.
    @discardableResult
    func submit() async -> Bool {
        guard case .waiting(let start) = phase,
              !pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        phase = .finishing(start)
        retryNote = nil
        do {
            let outcome = try await transport.poolLoginFinish(handle: start.handle, pasted: pasted)
            if outcome.ok {
                handle = nil
                phase = .done
                return true
            }
            let text = Self.failureText(outcome.reason)
            if outcome.retry {
                retryNote = text
                phase = .waiting(start)
            } else {
                handle = nil
                phase = .failed(text)
            }
        } catch {
            handle = nil
            phase = .failed(UsageModel.describe(error))
        }
        return false
    }

    /// Ask whether the waiting sign-in finished by itself. Whether it did.
    @discardableResult
    func poll() async -> Bool {
        guard case .waiting(let start) = phase,
              let state = try? await transport.poolLoginState(handle: start.handle),
              case .waiting(let current) = phase, current == start, handle == start.handle
        else { return false }
        switch state {
        case "succeeded":
            handle = nil
            phase = .done
            return true
        case "failed":
            handle = nil
            phase = .failed(Self.failureText("rejected"))
        case "expired":
            handle = nil
            phase = .failed(Self.failureText("expired"))
        default:
            break
        }
        return false
    }

    /// Leave the sign-in: the server stops waiting for it.
    func cancel() async {
        guard let handle else { return }
        self.handle = nil
        try? await transport.poolLoginCancel(handle: handle)
    }

    static func failureText(_ reason: String?) -> String {
        switch reason {
        case "invalid_code":
            return String(localized: "That isn’t the code the page showed. Copy all of it and paste it again.")
        case "rejected": return String(localized: "The sign-in was refused. Start again and use a fresh code.")
        case "timeout": return String(localized: "The sign-in didn’t finish in time. Start again.")
        case "expired": return String(localized: "This sign-in is no longer waiting. Start again.")
        default: return String(localized: "The sign-in didn’t complete. Start again.")
        }
    }
}
