import XCTest
@testable import Codeg

/// Settings › API Keys on the wire, through the app's own client: the
/// commands codeg's desktop Settings uses, the exact bodies, and that a
/// model provider's clear-text key is never read.
@MainActor
final class ServerKeysWireTests: XCTestCase {
    private var server: MockCodegServer!

    override func setUp() async throws {
        server = MockCodegServer()
        server.on("get_dictation_refine_settings") { _ in .body(Self.settings(groqKey: false)) }
        server.on("update_dictation_refine_settings") { _ in .body(Self.settings(groqKey: true)) }
        server.on("list_model_providers") { _ in
            .body("""
            [{"id": 3, "name": "Baseten", "api_url": "https://inference.baseten.co/v1", "api_key": "bt-SECRET-123456",
              "api_key_masked": "bt-S••••3456", "agent_type": "gemini", "model": null,
              "created_at": "2026-12-01T00:00:00Z", "updated_at": "2026-12-01T00:00:00Z"},
             {"id": 4, "name": "Empty", "api_url": "https://example.com/v1", "api_key": "",
              "api_key_masked": "", "agent_type": "codex", "model": null,
              "created_at": "2026-12-01T00:00:00Z", "updated_at": "2026-12-01T00:00:00Z"}]
            """)
        }
        server.on("update_model_provider") { _ in
            .body("""
            {"provider": {"id": 4, "name": "Empty", "api_url": "https://example.com/v1", "api_key": "new",
              "api_key_masked": "•••", "agent_type": "codex", "model": null,
              "created_at": "2026-12-01T00:00:00Z", "updated_at": "2026-12-01T00:00:00Z"},
             "affectedRunningSessions": 1}
            """)
        }
    }

    override func tearDown() async throws {
        server = nil
    }

    private static func settings(groqKey: Bool) -> String {
        """
        {"provider": "groq", "model": "", "endpoint": "", "targetLanguage": "English", "refine": true,
         "translate": true, "instructions": "", "configured": \(groqKey), "keyError": null,
         "providers": [{"id": "groq", "label": "Groq", "hasKey": \(groqKey), "defaultModel": "openai/gpt-oss-120b"},
                       {"id": "custom", "label": "Custom (OpenAI-compatible)", "hasKey": false, "defaultModel": null}]}
        """
    }

    func testADictationKeyGoesToTheDesktopsCommand() async throws {
        let model = ServerKeysModel(transport: server.client)
        await model.load()
        XCTAssertEqual(model.dictation.value?.providers.first?.hasKey, false)

        try await model.saveDictationKey(provider: "groq", typed: "gsk_typed\n")
        let call = try XCTUnwrap(server.calls("update_dictation_refine_settings").last)
        XCTAssertEqual(call.body as NSDictionary, ["apiKey": "gsk_typed", "keyProvider": "groq"] as NSDictionary,
                       "the key and whose it is, nothing else")
        XCTAssertEqual(model.dictation.value?.providers.first?.hasKey, true)

        try await model.removeDictationKey(provider: "groq")
        let removal = try XCTUnwrap(server.calls("update_dictation_refine_settings").last)
        XCTAssertEqual(removal.body as NSDictionary, ["apiKey": "", "keyProvider": "groq"] as NSDictionary)

        try await model.useDictationProvider("custom")
        let switched = try XCTUnwrap(server.calls("update_dictation_refine_settings").last)
        XCTAssertEqual(switched.body as NSDictionary, ["provider": "custom"] as NSDictionary)
        XCTAssertEqual(server.calls("update_dictation_refine_settings").count, 3)
    }

    func testAModelProviderKeyIsReplacedThroughUpdateModelProvider() async throws {
        let model = ServerKeysModel(transport: server.client)
        await model.load()
        let providers = try XCTUnwrap(model.modelProviders.value)
        XCTAssertEqual(providers, [
            ModelProviderKeyItem(id: 3, name: "Baseten", agentName: AgentType.gemini.displayName, hasKey: true),
            ModelProviderKeyItem(id: 4, name: "Empty", agentName: AgentType.codex.displayName, hasKey: false),
        ])
        XCTAssertFalse(String(describing: providers).contains("SECRET"), "the clear-text key isn't read")

        try await model.saveModelProviderKey(id: 4, typed: " new ")
        let call = try XCTUnwrap(server.calls("update_model_provider").last)
        XCTAssertEqual(call.body as NSDictionary, ["id": 4, "apiKey": "new"] as NSDictionary,
                       "name, endpoint, agent and model are left out, so kept")
        XCTAssertNotNil(model.notice)
    }

    func testAnOlderServerHasNoDictationKeys() async {
        server.on("get_dictation_refine_settings") { _ in
            .status(501, #"{"code": "not_implemented", "message": "API endpoint is not available in web mode"}"#)
        }
        let model = ServerKeysModel(transport: server.client)
        await model.load()
        XCTAssertEqual(model.dictation, .notAvailable)
        XCTAssertNotNil(model.modelProviders.value)
    }
}
