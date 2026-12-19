import UIKit
import XCTest
@testable import Codeg

private func decodeAgents(_ json: String) throws -> [AcpAgentInfo] {
    try CodegJSON.decoder.decode([AcpAgentInfo].self, from: Data(json.utf8))
}

/// A codeg server answering the Agents settings with the box's real answers
/// (``AgentFixtures``).
@MainActor
enum AgentsMock {
    static func server(agents: String = AgentFixtures.agents) -> MockCodegServer {
        let server = MockCodegServer()
        server.on("acp_list_agents") { _ in .body(agents) }
        server.on("list_model_providers") { _ in .body(AgentFixtures.providers) }
        server.on("acp_preflight") { call in
            (call.body["agentType"] as? String) == "mistral_vibe"
                ? .body(AgentFixtures.vibePreflight) : .body(AgentFixtures.antigravityPreflight)
        }
        server.on("acp_update_agent_env") { _ in .body("0") }
        server.on("acp_update_agent_config") { _ in .body("0") }
        return server
    }

    static func model(_ server: MockCodegServer) async -> AgentsSettingsModel {
        let model = AgentsSettingsModel(client: server.client)
        await model.load()
        return model
    }
}

/// Google Antigravity and Mistral Vibe as built-in agents: their wire ids,
/// names and marks, and the box's agent list decoded.
@MainActor
final class NewAgentTypeTests: XCTestCase {
    func testWireIdsParseToTheBuiltIns() {
        XCTAssertEqual(AgentType.parse("antigravity"), .antigravity)
        XCTAssertEqual(AgentType.parse("mistral_vibe"), .mistralVibe)
        XCTAssertEqual(AgentType.antigravity.wireValue, "antigravity")
        XCTAssertEqual(AgentType.mistralVibe.wireValue, "mistral_vibe")
        XCTAssertEqual(AgentType.antigravity.displayName, "Google Antigravity")
        XCTAssertEqual(AgentType.mistralVibe.displayName, "Mistral Vibe")
        XCTAssertTrue(AgentType.allCases.contains(.antigravity))
        XCTAssertTrue(AgentType.allCases.contains(.mistralVibe))
        XCTAssertEqual(AgentType.parse("deepseek"), .unknown("deepseek"), "other new agents stay unknown")
    }

    func testTheyHaveTheirOwnMarks() {
        XCTAssertNotNil(UIImage(named: AgentType.antigravity.iconAsset), "the arch mark ships")
        XCTAssertNotNil(UIImage(named: AgentType.mistralVibe.iconAsset), "the pixel M ships")
        XCTAssertTrue(AgentType.antigravity.iconIsTemplate, "a mono mark, tinted like Cursor's")
        XCTAssertFalse(AgentType.mistralVibe.iconIsTemplate, "a color mark")
    }

    func testDecodesTheBoxsAgents() throws {
        let agents = try decodeAgents(AgentFixtures.agents)
        XCTAssertEqual(agents.map(\.agentType), [.antigravity, .mistralVibe])
        let vibe = try XCTUnwrap(agents.last)
        XCTAssertEqual(vibe.installedVersion, "3.2.4")
        XCTAssertEqual(vibe.minimumVersion, "3.2.0")
        XCTAssertEqual(vibe.distributionType, "system")
        XCTAssertNil(AgentVersion.check(vibe), "a system install has no managed version row")

        let bound = try XCTUnwrap(try decodeAgents(AgentFixtures.boundAntigravity).first)
        XCTAssertEqual(bound.modelProviderId, 3)
        XCTAssertEqual(bound.modelProviderProtocol, "openai_chat")
        XCTAssertTrue(bound.modelProviderModel?.contains("\"levels\"") ?? false)
    }

    func testTheVibeSignInIsAPreflightRow() throws {
        let result = try CodegJSON.decoder.decode(PreflightResult.self, from: Data(AgentFixtures.vibePreflight.utf8))
        let row = try XCTUnwrap(result.checks.first { $0.checkId == MistralVibeStatusSection.signInCheckID })
        XCTAssertTrue(row.isOK)
        XCTAssertEqual(row.message, "Signed in to Mistral Vibe 3.2.4 with your Mistral account")
        XCTAssertEqual(MistralVibeStatusSection.glyph(row).symbol, "checkmark.circle.fill")
        XCTAssertEqual(MistralVibeStatusSection.glyph(nil).symbol, "questionmark.circle")
    }
}

/// Antigravity's env as the desktop panel writes it
/// (`buildAntigravityEnv`).
final class AntigravityConfigTests: XCTestCase {
    private typealias Config = AntigravityConfig

    func testReadsTheStoredEnv() {
        XCTAssertEqual(Config.inferMethod([:]), .oauthPersonal)
        XCTAssertEqual(Config.inferMethod(["AGY_AUTH_METHOD": " agent-platform "]), .agentPlatform)
        XCTAssertEqual(Config.inferMethod(["AGY_AUTH_METHOD": "vertex-ai"]), .oauthPersonal,
                       "the pre-rebrand spelling isn't one of the four")
        XCTAssertTrue(Config.knobOn(["AGY_SANDBOX": "TRUE"], Config.sandboxEnv))
        XCTAssertTrue(Config.knobOn(["AGY_SANDBOX": "1"], Config.sandboxEnv))
        XCTAssertFalse(Config.knobOn(["AGY_SANDBOX": "yes"], Config.sandboxEnv))
        let values = Config.values(from: ["AGY_DANGEROUSLY_SKIP_PERMISSIONS": "1", "GOOGLE_CLOUD_PROJECT": "p"])
        XCTAssertTrue(values.turbo)
        XCTAssertEqual(values.gcpProject, "p")
    }

    func testWritesOnlyTheChosenMethodsCredentials() {
        let previous = ["GEMINI_API_KEY": "old", "GOOGLE_API_KEY": "g", "GOOGLE_CLOUD_PROJECT": "p",
                        "GOOGLE_CLOUD_LOCATION": "l", "OTHER": "kept", "AGY_LLM_GATEWAY_URL": "https://gw"]
        var values = Config.Values(method: .oauthPersonal)
        var env = Config.buildEnv(previous, values, bound: false)
        XCTAssertEqual(env, ["AGY_AUTH_METHOD": "oauth-personal", "AGY_DANGEROUSLY_SKIP_PERMISSIONS": "0",
                             "AGY_SANDBOX": "0", "AGY_DISABLE_TELEMETRY": "0", "OTHER": "kept",
                             "AGY_LLM_GATEWAY_URL": "https://gw"],
                       "a credential left from another method is dropped; the gateway and other keys stay")

        values = Config.Values(method: .geminiApiKey, turbo: true, geminiApiKey: " AIza-1 ")
        env = Config.buildEnv(previous, values, bound: false)
        XCTAssertEqual(env["GEMINI_API_KEY"], "AIza-1")
        XCTAssertEqual(env["AGY_DANGEROUSLY_SKIP_PERMISSIONS"], "1")
        XCTAssertNil(env["GOOGLE_API_KEY"])

        values = Config.Values(method: .agentPlatform, googleApiKey: "k", gcpProject: "p", gcpLocation: "l")
        env = Config.buildEnv([:], values, bound: false)
        XCTAssertEqual(env["GOOGLE_API_KEY"], "k")
        XCTAssertNil(env["GOOGLE_CLOUD_PROJECT"], "the key suppresses project and location server-side")

        values.googleApiKey = ""
        env = Config.buildEnv([:], values, bound: false)
        XCTAssertEqual(env["GOOGLE_CLOUD_PROJECT"], "p")
        XCTAssertEqual(env["GOOGLE_CLOUD_LOCATION"], "l")

        values = Config.Values(method: .oauthBusiness, gcpProject: "p", gcpLocation: "")
        env = Config.buildEnv([:], values, bound: false)
        XCTAssertEqual(env["GOOGLE_CLOUD_PROJECT"], "p")
        XCTAssertNil(env["GOOGLE_CLOUD_LOCATION"], "an empty field is not written")
    }

    func testABoundProviderKeepsTheGoogleSettings() {
        let previous = ["AGY_AUTH_METHOD": "gemini-api-key", "GEMINI_API_KEY": "AIza-1",
                        "AGY_LLM_GATEWAY_URL": "https://gw", "AGY_LLM_GATEWAY_API_KEY": "sk"]
        let env = Config.buildEnv(previous, Config.Values(method: .oauthPersonal, sandbox: true), bound: true)
        XCTAssertEqual(env["AGY_AUTH_METHOD"], "gemini-api-key")
        XCTAssertEqual(env["GEMINI_API_KEY"], "AIza-1")
        XCTAssertEqual(env["AGY_LLM_GATEWAY_URL"], "https://gw")
        XCTAssertEqual(env["AGY_SANDBOX"], "1", "the launch switches are written either way")
    }

    func testIncompleteReasons() {
        XCTAssertNil(Config.incompleteReason(.init(method: .oauthPersonal)))
        XCTAssertEqual(Config.incompleteReason(.init(method: .geminiApiKey)), .missingGeminiApiKey)
        XCTAssertEqual(Config.incompleteReason(.init(method: .agentPlatform, gcpProject: "p")),
                       .missingAgentPlatformConfig)
        XCTAssertNil(Config.incompleteReason(.init(method: .agentPlatform, googleApiKey: "k")))
        XCTAssertEqual(Config.incompleteReason(.init(method: .oauthBusiness, gcpLocation: "l")),
                       .missingEnterpriseConfig)
        XCTAssertNil(Config.incompleteReason(.init(method: .oauthBusiness, gcpProject: "p", gcpLocation: "l")))
    }

    func testTheDraftRoundTripsTheEnv() throws {
        let agent = try XCTUnwrap(try decodeAgents(AgentFixtures.boundAntigravity).first)
        var draft = AgentDraft(agent: agent)
        XCTAssertEqual(draft.antigravityMethod, .geminiApiKey)
        XCTAssertTrue(draft.antigravityTurbo)
        XCTAssertTrue(draft.antigravityDisableTelemetry)
        XCTAssertEqual(draft.geminiApiKey, "AIza-test-key")
        XCTAssertEqual(draft.modelProviderId, 3)
        let before = EnvText.parse(draft.envText)
        draft.reapply(.antigravity)
        XCTAssertEqual(EnvText.parse(draft.envText), before, "reapplying what was read changes nothing")
        XCTAssertEqual(Config.protocolLabel(agent.modelProviderProtocol), "OpenAI Chat Completions")
    }
}

/// What a save and the enable switch send for the new agents.
@MainActor
final class NewAgentsSaveTests: XCTestCase {
    func testAnAntigravitySaveWritesTheEnvAlone() async throws {
        let server = AgentsMock.server()
        let model = await AgentsMock.model(server)
        let agent = try XCTUnwrap(model.agent(.antigravity))
        var draft = AgentDraft(agent: agent)
        draft.antigravityMethod = .geminiApiKey
        draft.geminiApiKey = "AIza-new"
        draft.antigravityTurbo = true
        draft.reapply(.antigravity)
        try await model.saveAgentConfig(.antigravity, draft: draft)

        let call = try XCTUnwrap(server.calls("acp_update_agent_env").last)
        XCTAssertEqual(call.body["agentType"] as? String, "antigravity")
        XCTAssertEqual(call.body["env"] as? [String: String],
                       ["AGY_AUTH_METHOD": "gemini-api-key", "GEMINI_API_KEY": "AIza-new",
                        "AGY_DANGEROUSLY_SKIP_PERMISSIONS": "1", "AGY_SANDBOX": "0", "AGY_DISABLE_TELEMETRY": "0"])
        XCTAssertNil(call.body["modelProviderId"], "nothing is bound")
        XCTAssertTrue(server.calls("acp_update_agent_config").isEmpty,
                      "the CLI's own settings.json is never written")
    }

    func testABoundAntigravityKeepsItsBinding() async throws {
        let server = AgentsMock.server(agents: AgentFixtures.boundAntigravity)
        let model = await AgentsMock.model(server)
        let agent = try XCTUnwrap(model.agent(.antigravity))
        var draft = AgentDraft(agent: agent)
        draft.antigravityTurbo = false
        draft.reapply(.antigravity)
        try await model.saveAgentConfig(.antigravity, draft: draft)

        let call = try XCTUnwrap(server.calls("acp_update_agent_env").last)
        let env = try XCTUnwrap(call.body["env"] as? [String: String])
        XCTAssertEqual(env["AGY_DANGEROUSLY_SKIP_PERMISSIONS"], "0")
        XCTAssertEqual(env["GEMINI_API_KEY"], "AIza-test-key", "the Google settings wait as they were")
        XCTAssertEqual(env["AGY_LLM_GATEWAY_URL"], "https://inference.example.com/v1")
        XCTAssertEqual(call.body["modelProviderId"] as? Int, 3)
        XCTAssertEqual(call.body["modelProviderProtocol"] as? String, "openai_chat")
        XCTAssertEqual(call.body["modelProviderModel"] as? String, agent.modelProviderModel,
                       "the reasoning levels aren't dropped")
        XCTAssertTrue(server.calls("acp_update_agent_config").isEmpty)
    }

    func testTheEnableSwitchKeepsTheBinding() async throws {
        let server = AgentsMock.server(agents: AgentFixtures.boundAntigravity)
        let model = await AgentsMock.model(server)
        let agent = try XCTUnwrap(model.agent(.antigravity))
        let outcome = await model.setEnabled(agent, false)
        guard case .applied = outcome else { return XCTFail("the switch didn't apply") }
        let call = try XCTUnwrap(server.calls("acp_update_agent_env").last)
        XCTAssertEqual(call.body["enabled"] as? Bool, false)
        XCTAssertEqual(call.body["modelProviderProtocol"] as? String, "openai_chat")
        XCTAssertEqual(call.body["modelProviderModel"] as? String, agent.modelProviderModel)
    }

    func testTheBoundProvidersNameReadsFromTheNewerShape() async throws {
        let server = AgentsMock.server()
        let names = try await server.client.modelProviderNames()
        XCTAssertEqual(names, [3: "Example Gateway"])
        let model = await AgentsMock.model(server)
        await model.loadProviderNames()
        XCTAssertEqual(model.providerNames, [3: "Example Gateway"])
        let full = try? await server.client.listModelProviders()
        XCTAssertNil(full, "the older provider model can't read this shape, hence the names-only read")
    }

    func testANewProviderSendsNoStoredBinding() throws {
        let agent = try XCTUnwrap(try decodeAgents(AgentFixtures.boundAntigravity).first)
        XCTAssertEqual(AgentsSettingsModel.binding(keeping: 3, of: agent).format, "openai_chat")
        let other = AgentsSettingsModel.binding(keeping: 4, of: agent)
        XCTAssertNil(other.format)
        XCTAssertNil(other.model)
        XCTAssertNil(AgentsSettingsModel.binding(keeping: nil, of: agent).model)
        XCTAssertFalse(AgentsSettingsModel.savesNativeConfig(.antigravity))
        XCTAssertFalse(AgentsSettingsModel.savesNativeConfig(.mistralVibe))
        XCTAssertTrue(AgentsSettingsModel.savesNativeConfig(.cursor))
    }
}
