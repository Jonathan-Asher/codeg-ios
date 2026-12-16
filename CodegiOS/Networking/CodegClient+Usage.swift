import Foundation

// Settings › Usage & Subscriptions over the commands codeg's desktop Usage
// page uses (`src/lib/api.ts`): the plan readings, the asked providers, Codex's
// usage-limit resets, Mistral's plan settings and the account pool's
// management (maxpool, on the server). Refusals keep codeg's i18n key, so the
// screen can say what the desktop says.

/// A usage route's refusal: codeg's `AppCommandError` body.
struct UsageServerError: LocalizedError, Equatable, Sendable {
    let status: Int
    let code: String?
    /// codeg's English message.
    let message: String
    /// e.g. `pool.resets.error.cooldown`.
    let i18nKey: String?
    let params: [String: String]

    var isEndpointMissing: Bool {
        status == 501 || code == "not_implemented" || code == "unknown_command" || (status == 404 && code == nil)
    }

    var errorDescription: String? {
        UsageErrorText.text(forKey: i18nKey, params: params) ?? message
    }

    /// The error a refusal (`status` outside 2xx) stands for.
    static func refusal(status: Int, body: Data) -> Error {
        if status == 401 { return APIError.unauthorized }
        let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        var params: [String: String] = [:]
        if let raw = object["i18n_params"] as? [String: Any] {
            for (key, value) in raw { params[key] = "\(value)" }
        }
        let message = (object["message"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? HTTPURLResponse.localizedString(forStatusCode: status)
        return UsageServerError(status: status, code: object["code"] as? String, message: message,
                                i18nKey: object["i18n_key"] as? String, params: params)
    }
}

/// What the desktop says for the i18n keys a usage refusal carries.
enum UsageErrorText {
    static func text(forKey key: String?, params: [String: String], locale: Locale = .current,
                     now: TimeInterval = Date().timeIntervalSince1970) -> String? {
        guard let key else { return nil }
        if params["reason"] == "claude_app" {
            return String(localized: "Claude offers its usage-limit resets in Claude Code’s terminal app and on claude.ai.")
        }
        switch key {
        case "pool.resets.error.recentlyUsed": return String(localized: "A reset was just used on this account.")
        case "pool.resets.error.inProgress": return String(localized: "A reset is already being used on this account.")
        case "pool.resets.error.cooldown": return String(localized: "Another reset can’t be used on this account yet.")
        case "pool.resets.error.noUsableReset": return String(localized: "This account has no reset it can use right now.")
        case "pool.resets.error.notEligible": return String(localized: "This account isn’t offered resets.")
        case "pool.resets.error.disabled":
            return String(localized: "This account is paused in the pool, so its resets aren’t used.")
        case "pool.resets.error.needsLogin": return String(localized: "This account needs to sign in again first.")
        case "pool.resets.error.noAccount": return String(localized: "The pool has no account by that name.")
        case "pool.resets.error.tooSoon":
            return String(localized: "This account was just checked. Try again in a few seconds.")
        case "pool.resets.error.renewsSoon":
            if let raw = params["renews_at"], let at = Double(raw), at > now {
                let time = UsageFormat.holdEnd(at, locale: locale, now: now)
                return String(localized: "This account’s limit renews by itself at \(time), so the pool held the reset back.")
            }
            return String(localized: "This account’s limit renews by itself soon, so the pool held the reset back.")
        case "pool.resets.error.failed": return String(localized: "That didn’t work. Try again in a moment.")
        case "pool.resets.error.unsupported":
            return String(localized: "This account pool can’t use resets from codeg. Update maxpool.")
        case "pool.resets.error.unreachable": return String(localized: "The account pool isn’t answering.")
        case "resets.error.notInstalled": return String(localized: "Not installed on this machine.")
        case "resets.error.notLoggedIn":
            return String(localized: "Not signed in on this machine, so its resets can’t be read.")
        case "resets.error.notEligible": return String(localized: "This account isn’t offered usage-limit resets here.")
        case "resets.error.unsupportedVersion":
            return String(localized: "This version can’t use resets. Update the agent.")
        case "resets.error.network": return String(localized: "Couldn’t reach the provider. Try again in a moment.")
        case "resets.error.busy": return String(localized: "A reset is already being used for this account.")
        case "resets.error.failed": return String(localized: "Couldn’t check for resets.")
        default: return nil
        }
    }
}

/// The server commands the Usage screen uses. `CodegClient` is the real one;
/// tests use a mock server behind it.
protocol UsageTransport: Sendable {
    func planUsage(force: Bool) async throws -> PlanUsageReport
    func providerUsage(force: Bool) async throws -> ProviderUsageReport
    func limitResets(force: Bool) async throws -> LimitResetsReport
    func useLimitReset(provider: String, id: String?) async throws -> UseLimitResetResult
    func continueLimitNow(conversationId: Int) async throws -> Bool
    func setMistralPlan(credits: Double, billingDay: Int) async throws -> MistralPlanRead
    func poolManageInfo() async throws -> PoolManageInfo
    func poolSetEnabled(name: String, enabled: Bool) async throws -> PoolChange
    func poolSetPreferred(name: String?) async throws -> PoolChange
    func poolSetOrder(names: [String]?) async throws -> PoolChange
    func poolSetReserve(name: String, percent: Int?, mode: String) async throws -> PoolChange
    func poolRename(name: String, newName: String) async throws -> PoolChange
    func poolRemove(name: String) async throws -> PoolChange
    func poolRestartNow() async throws -> PoolManageInfo
    func poolRecheck(name: String) async throws -> PoolRecheckResult
    func poolRedeemReset(name: String, grantId: String?, force: Bool) async throws -> PoolRedeemResult
    func poolLoginStart(name: String?, reconnect: String?) async throws -> PoolSignInStart
    func poolLoginFinish(handle: String, pasted: String) async throws -> PoolSignInOutcome
    /// `waiting`, `succeeded`, `failed` or `expired`.
    func poolLoginState(handle: String) async throws -> String
    func poolLoginCancel(handle: String) async throws
}

extension CodegClient: UsageTransport {
    /// For the routes that start a CLI on the server or wait on the pool:
    /// asking Grok, Codex's app-server, a reset, a sign-in, a restart.
    static let usageSlowSession: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 160
        cfg.timeoutIntervalForResource = 200
        cfg.waitsForConnectivity = false
        return URLSession(configuration: cfg)
    }()

    func planUsage(force: Bool) async throws -> PlanUsageReport {
        try await usageCall("get_plan_usage", UsageForceBody(force: force))
    }

    func providerUsage(force: Bool) async throws -> ProviderUsageReport {
        try await usageCall("get_provider_usage", UsageForceBody(force: force), session: Self.usageSlowSession)
    }

    func limitResets(force: Bool) async throws -> LimitResetsReport {
        try await usageCall("get_limit_resets", UsageForceBody(force: force), session: Self.usageSlowSession)
    }

    func useLimitReset(provider: String, id: String?) async throws -> UseLimitResetResult {
        try await usageCall("use_limit_reset", UsageUseResetBody(provider: provider, id: id, conversationId: nil),
                            session: Self.usageSlowSession)
    }

    func setMistralPlan(credits: Double, billingDay: Int) async throws -> MistralPlanRead {
        try await usageCall("set_mistral_plan_settings",
                            MistralPlanSettingsBody(settings: .init(monthlyCreditsUsd: credits, billingDay: billingDay)))
    }

    func poolManageInfo() async throws -> PoolManageInfo {
        try await usageCall("usage_pool_manage_info", EmptyBody())
    }

    func poolSetEnabled(name: String, enabled: Bool) async throws -> PoolChange {
        try await usageCall("usage_pool_set_enabled", PoolSetEnabledBody(name: name, enabled: enabled))
    }

    func poolSetPreferred(name: String?) async throws -> PoolChange {
        try await usageCall("usage_pool_set_preferred", PoolOptionalNameBody(name: name))
    }

    func poolSetOrder(names: [String]?) async throws -> PoolChange {
        try await usageCall("usage_pool_set_order", PoolSetOrderBody(names: names))
    }

    func poolSetReserve(name: String, percent: Int?, mode: String) async throws -> PoolChange {
        try await usageCall("usage_pool_set_reserve", PoolSetReserveBody(name: name, percent: percent, mode: mode))
    }

    func poolRename(name: String, newName: String) async throws -> PoolChange {
        try await usageCall("usage_pool_rename", PoolRenameBody(name: name, newName: newName))
    }

    func poolRemove(name: String) async throws -> PoolChange {
        try await usageCall("usage_pool_remove", PoolNameBody(name: name))
    }

    func poolRestartNow() async throws -> PoolManageInfo {
        try await usageCall("usage_pool_restart_now", EmptyBody(), session: Self.usageSlowSession)
    }

    func poolRecheck(name: String) async throws -> PoolRecheckResult {
        try await usageCall("usage_pool_recheck", PoolNameBody(name: name), session: Self.usageSlowSession)
    }

    func poolRedeemReset(name: String, grantId: String?, force: Bool) async throws -> PoolRedeemResult {
        try await usageCall("usage_pool_redeem_reset",
                            PoolRedeemBody(name: name, grantId: grantId, conversationId: nil, force: force),
                            session: Self.usageSlowSession)
    }

    func poolLoginStart(name: String?, reconnect: String?) async throws -> PoolSignInStart {
        try await usageCall("usage_pool_login_start", PoolLoginStartBody(name: name, reconnect: reconnect),
                            session: Self.usageSlowSession)
    }

    func poolLoginFinish(handle: String, pasted: String) async throws -> PoolSignInOutcome {
        try await usageCall("usage_pool_login_finish", PoolLoginFinishBody(handle: handle, pasted: pasted),
                            session: Self.usageSlowSession)
    }

    func poolLoginState(handle: String) async throws -> String {
        try await usageCall("usage_pool_login_state", PoolLoginHandleBody(handle: handle))
    }

    func poolLoginCancel(handle: String) async throws {
        _ = try await usageSend("usage_pool_login_cancel", PoolLoginHandleBody(handle: handle))
    }

    // MARK: - Plumbing

    private func usageCall<Req: Encodable, Res: Decodable>(_ path: String, _ body: Req,
                                                           session: URLSession? = nil) async throws -> Res {
        let data = try await usageSend(path, body, session: session)
        do { return try CodegJSON.decoder.decode(Res.self, from: data) }
        catch { throw APIError.decoding(String(describing: error)) }
    }

    /// One call, its refusal read whole (a 409 here is codeg's "already
    /// exists", not a running turn).
    private func usageSend<Req: Encodable>(_ path: String, _ body: Req, session: URLSession? = nil) async throws -> Data {
        let encoded: Data
        do { encoded = try CodegJSON.encoder.encode(body) }
        catch { throw APIError.decoding(String(describing: error)) }
        let (status, data) = try await exchange(path, rawBody: encoded, session: session)
        guard (200..<300).contains(status) else { throw UsageServerError.refusal(status: status, body: data) }
        return data
    }
}
