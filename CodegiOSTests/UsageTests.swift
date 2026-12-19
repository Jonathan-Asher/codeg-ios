import XCTest
@testable import Codeg

/// A codeg server answering the Usage screen's reads with the box's real
/// answers (``UsageFixtures``).
@MainActor
enum UsageMock {
    static func server(plan: String = UsageFixtures.planUsage) -> MockCodegServer {
        let server = MockCodegServer()
        server.on("get_plan_usage") { _ in .body(plan) }
        server.on("get_provider_usage") { _ in .body(UsageFixtures.providerUsage) }
        server.on("get_limit_resets") { _ in .body(UsageFixtures.limitResets) }
        server.on("usage_pool_manage_info") { _ in .body(UsageFixtures.manageInfo) }
        return server
    }

    static func model(_ server: MockCodegServer) -> UsageModel {
        let model = UsageModel(transport: server.client)
        model.clock = { Date(timeIntervalSince1970: UsageFixtures.now + 60) }
        return model
    }

    static let change = #"{"applied":"live"}"#
}

private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
    try CodegJSON.decoder.decode(T.self, from: Data(json.utf8))
}

/// How the Usage screen reads a report: the desktop's rules
/// (`plan-usage.ts`, `limit-resets.ts`) on the box's real answers.
final class UsageLogicTests: XCTestCase {
    private let now = UsageFixtures.now + 60

    private func pool() throws -> PlanUsagePool {
        try XCTUnwrap(try decode(PlanUsageReport.self, UsageFixtures.planUsage).pool)
    }

    private func account(_ name: String) throws -> PoolAccount {
        try XCTUnwrap(try pool().accounts.first { $0.name == name })
    }

    func testDecodesTheBoxAnswers() throws {
        let report = try decode(PlanUsageReport.self, UsageFixtures.planUsage)
        XCTAssertEqual(report.snapshots.map(\.agent), ["claude_code", "codex", "grok"])
        XCTAssertEqual(report.snapshot("codex")?.planLabel, "Pro Lite")
        let pool = try XCTUnwrap(report.pool)
        XCTAssertEqual(pool.accounts.count, 4)
        XCTAssertEqual(pool.resetsSupported, true)
        XCTAssertEqual(pool.resetClaimGuardSecs, 43200)
        let office = try account("team-office")
        XCTAssertEqual(office.reserve, PoolReserve(percent: 30, mode: "fixed"))
        XCTAssertNotNil(office.sources(for: "seven_day"), "a window's estimate is found by its id")
        XCTAssertEqual(try account("personal@example.com").resets?.grants.count, 2)

        let providers = try decode(ProviderUsageReport.self, UsageFixtures.providerUsage)
        XCTAssertEqual(providers.grok?.state, "ok")
        XCTAssertEqual(providers.antigravity?.groups.count, 2)
        XCTAssertEqual(providers.mistral?.calls, 502)
        let vibe = try XCTUnwrap(providers.mistralVibe)
        XCTAssertEqual(vibe.state, "ok")
        XCTAssertEqual(vibe.allowance?.planKind, "chat")
        XCTAssertEqual(vibe.allowance?.planTitle, "Pro")
        XCTAssertEqual(vibe.allowance?.usedPercent ?? 0, 0.00925574, accuracy: 1e-9)
        XCTAssertEqual(vibe.allowance?.resetsAt, 1_798_761_600)
        XCTAssertEqual(vibe.allowance?.paygEnabled, false)
        let pi = try XCTUnwrap(providers.unreported?.first)
        XCTAssertEqual(pi.agentType, "pi")
        XCTAssertEqual(pi.tokens7d, 14_412_447)
        XCTAssertEqual(pi.tokens30d, 168_820_845)
        XCTAssertEqual(pi.sessions30d, 19)

        let resets = try decode(LimitResetsReport.self, UsageFixtures.limitResets)
        XCTAssertEqual(resets.provider("codex")?.available, 1)
        XCTAssertEqual(try decode(PoolManageInfo.self, UsageFixtures.manageInfo),
                       PoolManageInfo(available: true, reload: "idle"))
        let mac = try decode(PlanUsageReport.self, UsageFixtures.macPlanUsage)
        XCTAssertTrue(mac.pool?.accounts.allSatisfy { $0.name.hasSuffix(" ☁") } ?? false)
    }

    func testSplitPercentNeverClaimsALimitItHasntReached() {
        XCTAssertEqual(PlanUsageLogic.splitPercent(0.2).used, 1)
        XCTAssertEqual(PlanUsageLogic.splitPercent(99.7).used, 99)
        XCTAssertEqual(PlanUsageLogic.splitPercent(100).used, 100)
        XCTAssertEqual(PlanUsageLogic.splitPercent(56.99999999999999).used, 57)
        XCTAssertEqual(PlanUsageLogic.splitPercent(.nan).used, 0)
        XCTAssertEqual(PlanUsageLogic.splitPercent(26).left, 74)
    }

    func testWindowNames() throws {
        let claude = try XCTUnwrap(try decode(PlanUsageReport.self, UsageFixtures.planUsage).snapshot("claude_code"))
        XCTAssertEqual(claude.windows.map(PlanUsageLogic.windowName),
                       [.session5h, .weekly, .weeklyWithExtra])
        let work = try account("work@example.com")
        XCTAssertEqual(PlanUsageLogic.windowName(work.windows[2]), .weeklyModel("Fable"))
    }

    func testThePoolsOrderFollowsItsPriorities() throws {
        let order = PlanUsageLogic.poolOrder(try pool())
        XCTAssertTrue(order.ordered)
        XCTAssertEqual(order.accounts.map(\.name),
                       ["work@example.com", "personal@example.com", "team-office", "team-desk"])
        XCTAssertEqual(PlanUsageLogic.servingAccount(try pool())?.name, "work@example.com")
        XCTAssertEqual(PlanUsageLogic.move(["a", "b", "c"], from: 2, to: 0), ["c", "a", "b"])
    }

    func testAHoldThatRanOutCountsAsOver() throws {
        let personal = try account("personal@example.com")
        XCTAssertEqual(PlanUsageLogic.accountState(personal, now: now), "exhausted")
        XCTAssertEqual(PlanUsageLogic.accountState(personal, now: 1_797_494_401), "available")
        XCTAssertEqual(PlanUsageLogic.accountState(try account("team-desk"), now: now), "disabled")
        XCTAssertFalse(PlanUsageLogic.exhaustion(try pool(), now: now).exhausted)
    }

    /// The box's exhausted account holds two Fable resets while it is at its
    /// general weekly limit: they would gain nothing, so the pool's "reset
    /// available" is not offered and the row says why, as on the desktop.
    func testAModelResetWontHelpAtTheGeneralWeeklyLimit() throws {
        let pool = try pool()
        let personal = try account("personal@example.com")
        let grant = try XCTUnwrap(PlanUsageLogic.resetToUse(pool, personal, state: "exhausted", now: now))
        XCTAssertEqual(grant.id, "launch-2610-fable-12mo", "the provider's next grant")
        XCTAssertEqual(PlanUsageLogic.grantFit(personal, grant, now: now), .wontHelp(model: "Fable", limit: "weekly"))
        XCTAssertTrue(PlanUsageLogic.resetRecommendations(pool, now: now).isEmpty)
        let groups = PlanUsageLogic.resetGroups(personal)
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups.first?.count, 2)
        XCTAssertEqual(PlanUsageLogic.renewsAt(personal, now: now), 1_797_494_400)
        XCTAssertNil(PlanUsageLogic.resetToUse(pool, try account("team-office"), state: "disabled", now: now))
    }

    func testWhereAWindowsUseCameFrom() throws {
        let office = try account("team-office")
        let window = try XCTUnwrap(office.windows.first { $0.id == "seven_day" })
        XCTAssertEqual(PlanUsageLogic.windowSplit(window, office.sources(for: "seven_day"), now: now),
                       .split(used: 57, pool: 29, elsewhere: 28, low: 21, high: 35, evidence: 20,
                              quality: "rough", partial: false))
        let learning = PoolWindowSources(state: "learning", usedPercent: 40, poolPercent: nil, elsewherePercent: nil,
                                         elsewhereLow: nil, elsewhereHigh: nil, evidencePercent: 6, confidence: nil,
                                         partial: nil, noPoolUse: nil, periodStart: nil)
        XCTAssertEqual(PlanUsageLogic.windowSplit(window, learning, now: now), .learning(used: 57, evidence: 6))
    }

    func testBalancesAndCards() throws {
        let report = try decode(PlanUsageReport.self, UsageFixtures.planUsage)
        let grok = try XCTUnwrap(report.snapshot("grok")?.balances)
        XCTAssertEqual(grok.compactMap(PlanUsageLogic.balanceLine), [.paygOff, .prepaidNone])
        let providers = try decode(ProviderUsageReport.self, UsageFixtures.providerUsage)
        XCTAssertTrue(PlanUsageLogic.showsAntigravity(providers))
        XCTAssertTrue(PlanUsageLogic.showsMistral(providers))
        XCTAssertTrue(PlanUsageLogic.showsGrok(report.snapshot("grok"), providers.grok))
        XCTAssertFalse(PlanUsageLogic.showsGrok(nil, nil))
        XCTAssertNotNil(PlanUsageLogic.activePool(report))
        XCTAssertNil(PlanUsageLogic.unansweredPool(report))
        let antigravity = try XCTUnwrap(providers.antigravity)
        let untouched = PlanUsageLogic.bucketWindow(antigravity.groups[1].buckets[0], observedAt: now)
        XCTAssertNil(untouched.resetsAt)
        XCTAssertEqual(untouched.usedPercent, 0)
        XCTAssertNil(PlanUsageLogic.realResetTime(0))
    }

    /// The desktop's Mistral Vibe card rules (`plan-usage-mistral-vibe.tsx`,
    /// `showsMistralVibeCard`).
    func testTheMistralVibeCardsRules() throws {
        let providers = try decode(ProviderUsageReport.self, UsageFixtures.providerUsage)
        XCTAssertTrue(PlanUsageLogic.showsMistralVibe(providers))
        let box = try XCTUnwrap(providers.mistralVibe?.allowance)
        XCTAssertEqual(PlanUsageLogic.vibeLevel(box), .normal)
        XCTAssertEqual(PlanUsageLogic.vibePlanLabel(box), "Pro")

        let older = try decode(ProviderUsageReport.self, #"{"grok":null,"antigravity":null,"mistral":null,"unreported":[]}"#)
        XCTAssertNil(older.mistralVibe, "a server before fork.282 sends none")
        XCTAssertFalse(PlanUsageLogic.showsMistralVibe(older))
        let missing = try decode(ProviderUsageReport.self,
                                 #"{"mistral_vibe":{"state":"not_installed","message":null,"checked_at":3,"allowance":null}}"#)
        XCTAssertFalse(PlanUsageLogic.showsMistralVibe(missing), "no card until vibe-acp is installed")
        let signedOut = try decode(ProviderUsageReport.self,
                                   #"{"mistral_vibe":{"state":"not_signed_in","message":"sign in","checked_at":3,"allowance":null}}"#)
        XCTAssertTrue(PlanUsageLogic.showsMistralVibe(signedOut))

        func allowance(_ used: Double?, payg: Bool = false, title: String? = "Pro",
                       name: String? = "INDIVIDUAL") -> MistralVibeAllowance {
            MistralVibeAllowance(accountStatus: "ready", planKind: "chat", planName: name, planTitle: title,
                                 usedPercent: used, resetsAt: 1_798_761_600, paygEnabled: payg)
        }
        XCTAssertEqual(PlanUsageLogic.vibeLevel(allowance(79.9)), .normal)
        XCTAssertEqual(PlanUsageLogic.vibeLevel(allowance(80)), .high)
        XCTAssertEqual(PlanUsageLogic.vibeLevel(allowance(100)), .critical, "Vibe pauses until the reset")
        XCTAssertEqual(PlanUsageLogic.vibeLevel(allowance(120, payg: true)), .high, "pay-as-you-go keeps it going")
        XCTAssertEqual(PlanUsageLogic.vibeLevel(allowance(nil)), .normal)
        XCTAssertEqual(PlanUsageLogic.vibePlanLabel(allowance(1, title: " ")), "INDIVIDUAL")
        XCTAssertNil(PlanUsageLogic.vibePlanLabel(allowance(1, title: nil, name: nil)))
        XCTAssertNil(PlanUsageLogic.vibePlanLabel(nil))
    }

    func testCodexResetGroups() throws {
        let resets = try XCTUnwrap(try decode(LimitResetsReport.self, UsageFixtures.limitResets).provider("codex"))
        let groups = PlanUsageLogic.groupLimitResets(resets.items)
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups.first?.label, "Full reset")
        XCTAssertEqual(groups.first?.resetID, "RateLimitResetCredit_155fa525d174819180ffe37c25e80e15")
        XCTAssertEqual(PlanUsageLogic.soonestExpiry(resets), 1_798_265_691)
    }

    func testWhatCanBeSent() {
        XCTAssertNil(PlanUsageLogic.renameProblem(" backup "))
        XCTAssertNotNil(PlanUsageLogic.renameProblem(""))
        XCTAssertNotNil(PlanUsageLogic.renameProblem("-x"))
        XCTAssertNotNil(PlanUsageLogic.renameProblem("1234"))
        XCTAssertNotNil(PlanUsageLogic.renameProblem(String(repeating: "a", count: 65)))
        XCTAssertNil(PlanUsageLogic.validReserve("0"))
        XCTAssertEqual(PlanUsageLogic.validReserve(" 30 "), 30)
        XCTAssertNil(PlanUsageLogic.validReserve("100"))
        XCTAssertNil(PlanUsageLogic.validReserve("5.5"))
        XCTAssertEqual(PlanUsageLogic.validMistral(credits: "25,50", day: "7")?.credits, 25.5)
        XCTAssertNil(PlanUsageLogic.validMistral(credits: "-1", day: "7"))
        XCTAssertNil(PlanUsageLogic.validMistral(credits: "10", day: "32"))
        XCTAssertEqual(PlanUsageWire.camelCased("seven_day_fable"), "sevenDayFable")
    }

    func testDurationsAreShortAndNeverRoundedUp() {
        let en = Locale(identifier: "en_US")
        XCTAssertEqual(UsageFormat.duration(30, locale: en), "<1m")
        XCTAssertEqual(UsageFormat.duration(14 * 60 + 59, locale: en), "14m")
        XCTAssertEqual(UsageFormat.duration(2 * 3600 + 14 * 60 + 59, locale: en), "2h 14m")
        XCTAssertEqual(UsageFormat.duration(2 * 86_400 + 4 * 3600 + 59 * 60, locale: en), "2d 4h")
        XCTAssertEqual(UsageFormat.tokens(14_412_447), "14.4M")
        XCTAssertEqual(UsageFormat.tokens(168_820_845), "169M")
        XCTAssertEqual(UsageFormat.tokens(980), "980")
    }
}

/// What the Mistral Vibe card says when Vibe reported no numbers.
@MainActor
final class MistralVibeCardTests: XCTestCase {
    private func read(_ json: String) throws -> MistralVibeUsageRead {
        try decode(MistralVibeUsageRead.self, json)
    }

    func testWhyThereAreNoNumbers() throws {
        let signedOut = try read(#"{"state":"not_signed_in","message":"Mistral Vibe isn't signed in.","checked_at":7,"allowance":null}"#)
        XCTAssertEqual(MistralVibeUsageCard.copy(signedOut).title, "Vibe isn’t signed in")
        XCTAssertTrue(MistralVibeUsageCard.copy(signedOut).hint.contains("vibe --setup"))

        let apiKey = try read(#"{"state":"unsupported","message":"Vibe is signed in with an API key billed per use.","checked_at":7,"allowance":{"account_status":"ready","plan_kind":"api","plan_name":null,"plan_title":null,"used_percent":null,"resets_at":null,"payg_enabled":false}}"#)
        XCTAssertEqual(MistralVibeUsageCard.copy(apiKey).title, "Signed in with an API key")

        let team = try read(#"{"state":"team_managed","message":"Your admin can see the Team plan's usage.","checked_at":7,"allowance":null}"#)
        XCTAssertEqual(MistralVibeUsageCard.copy(team).title, "Managed by your team")
        XCTAssertEqual(MistralVibeUsageCard.copy(team).hint, "Your admin can see the Team plan's usage.")

        let failed = try read(#"{"state":"failed","message":"whoami failed","checked_at":7,"allowance":null}"#)
        XCTAssertEqual(MistralVibeUsageCard.copy(failed).title, "Couldn’t read the Vibe allowance")
        XCTAssertEqual(MistralVibeUsageCard.copy(failed).hint, "whoami failed", "the server's own words")
        let silent = try read(#"{"state":"failed","message":null,"checked_at":7,"allowance":null}"#)
        XCTAssertEqual(MistralVibeUsageCard.copy(silent).hint, "Try Refresh in a moment.")
    }
}

/// The screen's model against a codeg server: what each change sends, what
/// comes back, and the server's own words when one is refused.
@MainActor
final class UsageModelTests: XCTestCase {
    func testLoadReadsEveryPart() async throws {
        let server = UsageMock.server()
        let model = UsageMock.model(server)
        await model.load()
        XCTAssertEqual(model.pool?.accounts.count, 4)
        XCTAssertEqual(model.providers?.mistral?.sessions, 14)
        XCTAssertEqual(model.resets?.provider("codex")?.available, 1)
        XCTAssertTrue(model.canManagePool)
        XCTAssertFalse(model.loadingReport || model.loadingProviders || model.loadingResets)
        XCTAssertEqual(server.calls("get_plan_usage").first?.body["force"] as? Bool, false)

        await model.load(force: true)
        XCTAssertEqual(server.calls("get_provider_usage").last?.body["force"] as? Bool, true)
    }

    func testMovingAnAccountSendsTheWholeOrder() async throws {
        let server = UsageMock.server()
        server.on("usage_pool_set_order") { _ in .body(UsageMock.change) }
        let model = UsageMock.model(server)
        await model.load()
        await model.move(from: 1, to: 0)
        let names = try XCTUnwrap(server.calls("usage_pool_set_order").first?.body["names"] as? [String])
        XCTAssertEqual(names, ["personal@example.com", "work@example.com", "team-office", "team-desk"])
        XCTAssertEqual(model.orderNames(), names, "the new order shows until the pool's next reading")
        XCTAssertEqual(model.notice?.tone, .success)
        XCTAssertEqual(model.notice?.detail, UsageModel.appliedText("live"))
        XCTAssertEqual(server.calls("get_plan_usage").last?.body["force"] as? Bool, true, "the pool is read again")
    }

    /// The Mac's pool mirrors the box's accounts, and its server refuses an
    /// order for them: the screen says what the server said and goes back to
    /// the order it had.
    func testARefusedOrderSaysTheServersWords() async throws {
        let server = UsageMock.server(plan: UsageFixtures.macPlanUsage)
        server.on("usage_pool_set_order") { _ in
            .status(400, #"{"code":"invalid_input","message":"The pool's accounts changed while you were ordering them. Try again."}"#)
        }
        let model = UsageMock.model(server)
        await model.load()
        let before = model.orderNames()
        await model.move(from: 0, to: 1)
        XCTAssertEqual(model.notice?.tone, .error)
        XCTAssertTrue(model.notice?.text.contains("The pool's accounts changed while you were ordering them.") ?? false,
                      model.notice?.text ?? "")
        XCTAssertNil(model.pendingOrder)
        XCTAssertEqual(model.orderNames(), before)
    }

    func testAutomaticRoutingAndPreferredSendNull() async throws {
        let server = UsageMock.server()
        server.on("usage_pool_set_order") { _ in .body(UsageMock.change) }
        server.on("usage_pool_set_preferred") { _ in .body(UsageMock.change) }
        let model = UsageMock.model(server)
        await model.load()
        await model.useAutomaticRouting()
        XCTAssertTrue(server.calls("usage_pool_set_order").first?.body["names"] is NSNull)
        await model.setPreferred(nil)
        XCTAssertTrue(server.calls("usage_pool_set_preferred").first?.body["name"] is NSNull)
        await model.setPreferred("team-office")
        XCTAssertEqual(server.calls("usage_pool_set_preferred").last?.body["name"] as? String, "team-office")
    }

    func testPauseReserveRenameAndRemove() async throws {
        let server = UsageMock.server()
        for route in ["usage_pool_set_enabled", "usage_pool_set_reserve", "usage_pool_rename", "usage_pool_remove"] {
            server.on(route) { _ in .body(UsageMock.change) }
        }
        let model = UsageMock.model(server)
        await model.load()

        await model.setEnabled("work@example.com", false)
        let pause = try XCTUnwrap(server.calls("usage_pool_set_enabled").first?.body)
        XCTAssertEqual(pause["name"] as? String, "work@example.com")
        XCTAssertEqual(pause["enabled"] as? Bool, false)

        let reserved = await model.setReserve("team-office", percent: 15, dynamic: true)
        XCTAssertTrue(reserved)
        let cleared = await model.setReserve("team-office", percent: nil, dynamic: false)
        XCTAssertTrue(cleared)
        let reserves = server.calls("usage_pool_set_reserve").map(\.body)
        XCTAssertEqual(reserves.first?["percent"] as? Int, 15)
        XCTAssertEqual(reserves.first?["mode"] as? String, "dynamic")
        XCTAssertTrue(reserves.last?["percent"] is NSNull, "no reserve is sent as null")

        let refused = await model.rename("team-desk", to: "1234")
        XCTAssertFalse(refused)
        XCTAssertTrue(server.calls("usage_pool_rename").isEmpty, "a name maxpool can't take is never sent")
        XCTAssertEqual(model.notice?.tone, .error)
        let renamed = await model.rename("team-desk", to: "  backup  ")
        XCTAssertTrue(renamed)
        XCTAssertEqual(server.calls("usage_pool_rename").first?.body["newName"] as? String, "backup")

        let removed = await model.remove("team-desk")
        XCTAssertTrue(removed)
        XCTAssertEqual(server.calls("usage_pool_remove").first?.body["name"] as? String, "team-desk")
    }

    /// codeg's 409 here is "already exists", not a running turn.
    func testAnAlreadyExistsRefusalKeepsItsMessage() async throws {
        let server = UsageMock.server()
        server.on("usage_pool_rename") { _ in
            .status(409, #"{"code":"already_exists","message":"The pool already has an account named \"backup\"."}"#)
        }
        let model = UsageMock.model(server)
        await model.load()
        let renamed = await model.rename("team-desk", to: "backup")
        XCTAssertFalse(renamed)
        XCTAssertTrue(model.notice?.text.contains("already has an account named") ?? false, model.notice?.text ?? "")
    }

    func testUsingAPoolResetAndItsRefusal() async throws {
        let server = UsageMock.server()
        var answer = MockCodegServer.Reply.body(#"{"account":"personal@example.com","outcome":"reset","pool":null,"continued":null}"#)
        server.on("usage_pool_redeem_reset") { _ in answer }
        let model = UsageMock.model(server)
        await model.load()
        let personal = try XCTUnwrap(model.pool?.accounts.first { $0.name == "personal@example.com" })
        let grant = try XCTUnwrap(personal.resets?.grants.first)

        await model.redeem(personal.name, grant: grant, force: true)
        let body = try XCTUnwrap(server.calls("usage_pool_redeem_reset").first?.body)
        XCTAssertEqual(body["name"] as? String, "personal@example.com")
        XCTAssertEqual(body["grantId"] as? String, "launch-2610-fable-12mo")
        XCTAssertEqual(body["force"] as? Bool, true)
        XCTAssertNil(body["conversationId"], "no paused session is named")
        XCTAssertEqual(model.notice?.tone, .success)

        answer = .status(400, #"{"code":"invalid_input","message":"cooldown","i18n_key":"pool.resets.error.cooldown","i18n_params":{"reason":"cooldown"}}"#)
        await model.redeem(personal.name, grant: grant, force: false)
        XCTAssertEqual(model.notice?.tone, .error)
        XCTAssertEqual(model.notice?.text, String(localized: "Another reset can’t be used on this account yet."))
    }

    func testRecheckOutcomes() async throws {
        let server = UsageMock.server()
        var answer = #"{"account":"work@example.com","read":true,"lifted":true,"pool":null}"#
        server.on("usage_pool_recheck") { _ in .body(answer) }
        let model = UsageMock.model(server)
        await model.load()
        await model.recheck("work@example.com")
        XCTAssertEqual(model.notice?.tone, .success)
        answer = #"{"account":"work@example.com","read":true,"lifted":false,"pool":null}"#
        await model.recheck("work@example.com")
        XCTAssertEqual(model.notice?.tone, .info)
        answer = #"{"account":"work@example.com","read":false,"lifted":false,"pool":null}"#
        await model.recheck("work@example.com")
        XCTAssertEqual(model.notice?.tone, .warning)
        XCTAssertEqual(server.calls("usage_pool_recheck").first?.body["name"] as? String, "work@example.com")
    }

    func testRestartNow() async throws {
        let server = UsageMock.server()
        server.on("usage_pool_restart_now") { _ in .body(#"{"available":true,"reload":"idle"}"#) }
        let model = UsageMock.model(server)
        await model.load()
        await model.restartNow()
        XCTAssertEqual(server.calls("usage_pool_restart_now").count, 1)
        XCTAssertEqual(model.manage?.reload, "idle")
        XCTAssertFalse(model.restarting)
    }

    func testUsingACodexResetAndContinuingThePausedSessions() async throws {
        let server = UsageMock.server()
        server.on("use_limit_reset") { _ in
            .body(#"{"provider":"codex","outcome":"reset","resets":{"provider":"codex","available":0,"items":[],"source":"codex_app_server","account":null,"error":null,"fetched_at":1797423900},"paused_conversations":[12],"continued":null}"#)
        }
        server.on("continue_limit_now") { _ in .body("true") }
        let model = UsageMock.model(server)
        await model.load()
        let group = try XCTUnwrap(PlanUsageLogic.groupLimitResets(model.resets?.provider("codex")?.items ?? []).first)
        await model.useCodexReset(group)
        let body = try XCTUnwrap(server.calls("use_limit_reset").first?.body)
        XCTAssertEqual(body["provider"] as? String, "codex")
        XCTAssertEqual(body["id"] as? String, "RateLimitResetCredit_155fa525d174819180ffe37c25e80e15")
        XCTAssertEqual(model.codexResetMessage?.tone, .success)
        XCTAssertEqual(model.resets?.provider("codex")?.available, 0, "the listing read after the reset")
        XCTAssertEqual(model.pausedAfterReset, [12])
        await model.continuePaused()
        XCTAssertEqual(server.calls("continue_limit_now").first?.body["conversationId"] as? Int, 12)
        XCTAssertEqual(model.continueState, .done)
    }

    func testSavingMistralsPlan() async throws {
        let server = UsageMock.server()
        let provider = try XCTUnwrap(
            (try JSONSerialization.jsonObject(with: Data(UsageFixtures.providerUsage.utf8)) as? [String: Any])?["mistral"]
                as? [String: Any])
        var updated = provider
        updated["settings"] = ["monthly_credits_usd": 25.5, "billing_day": 7]
        let text = String(decoding: try JSONSerialization.data(withJSONObject: updated), as: UTF8.self)
        server.on("set_mistral_plan_settings") { _ in .body(text) }
        let model = UsageMock.model(server)
        await model.load()
        try await model.saveMistral(credits: 25.5, billingDay: 7)
        let settings = try XCTUnwrap(server.calls("set_mistral_plan_settings").first?.body["settings"] as? [String: Any])
        XCTAssertEqual(settings["monthly_credits_usd"] as? Double, 25.5)
        XCTAssertEqual(settings["billing_day"] as? Int, 7)
        XCTAssertEqual(model.providers?.mistral?.settings.billingDay, 7)
        XCTAssertNotNil(model.providers?.antigravity, "the rest of the report stays")
    }
}

/// Adding an account or signing one in again: the link, a paste that is
/// refused and may be tried again, one that works, one finished by the
/// server's own browser, and one left unfinished.
@MainActor
final class PoolSignInFlowTests: XCTestCase {
    private func server() -> MockCodegServer {
        let server = MockCodegServer()
        server.on("usage_pool_login_start") { _ in .body(#"{"handle":"h1","url":"https://claude.ai/oauth/authorize?code=true"}"#) }
        server.on("usage_pool_login_cancel") { _ in .body("null") }
        return server
    }

    func testAPasteThatIsRefusedCanBeTriedAgain() async throws {
        let server = server()
        var finishes = 0
        server.on("usage_pool_login_finish") { _ in
            finishes += 1
            return finishes == 1 ? .body(#"{"ok":false,"reason":"invalid_code","retry":true}"#)
                : .body(#"{"ok":true,"reason":null,"retry":false}"#)
        }
        let flow = PoolSignInFlow(mode: .add, transport: server.client)
        XCTAssertEqual(flow.phase, .naming)
        flow.name = "  backup "
        await flow.start()
        let start = PoolSignInStart(handle: "h1", url: "https://claude.ai/oauth/authorize?code=true")
        XCTAssertEqual(flow.phase, .waiting(start))
        let body = try XCTUnwrap(server.calls("usage_pool_login_start").first?.body)
        XCTAssertEqual(body["name"] as? String, "backup")
        XCTAssertTrue(body["reconnect"] is NSNull)

        flow.pasted = "http://localhost:54545/callback?code=abc&state=x"
        let first = await flow.submit()
        XCTAssertFalse(first)
        XCTAssertEqual(flow.phase, .waiting(start))
        XCTAssertEqual(flow.retryNote, PoolSignInFlow.failureText("invalid_code"))
        let second = await flow.submit()
        XCTAssertTrue(second)
        XCTAssertEqual(flow.phase, .done)
        XCTAssertEqual(server.calls("usage_pool_login_finish").last?.body["pasted"] as? String,
                       "http://localhost:54545/callback?code=abc&state=x")
        await flow.cancel()
        XCTAssertTrue(server.calls("usage_pool_login_cancel").isEmpty, "a finished sign-in isn't cancelled")
    }

    func testASignInTheServersBrowserFinished() async throws {
        let server = server()
        server.on("usage_pool_login_state") { _ in .body(#""succeeded""#) }
        let flow = PoolSignInFlow(mode: .reconnect("work@example.com"), transport: server.client)
        XCTAssertEqual(flow.phase, .starting)
        await flow.start()
        let body = try XCTUnwrap(server.calls("usage_pool_login_start").first?.body)
        XCTAssertEqual(body["reconnect"] as? String, "work@example.com")
        XCTAssertTrue(body["name"] is NSNull)
        let finished = await flow.poll()
        XCTAssertTrue(finished)
        XCTAssertEqual(flow.phase, .done)
    }

    func testARefusedSignInAndOneLeftUnfinished() async throws {
        let server = server()
        server.on("usage_pool_login_finish") { _ in .body(#"{"ok":false,"reason":"rejected","retry":false}"#) }
        let refused = PoolSignInFlow(mode: .add, transport: server.client)
        await refused.start()
        refused.pasted = "code"
        _ = await refused.submit()
        XCTAssertEqual(refused.phase, .failed(PoolSignInFlow.failureText("rejected")))

        let left = PoolSignInFlow(mode: .add, transport: server.client)
        await left.start()
        await left.cancel()
        XCTAssertEqual(server.calls("usage_pool_login_cancel").first?.body["handle"] as? String, "h1")
    }
}
