import XCTest
@testable import Codeg

/// A long model list across providers, chosen provider first: the provider
/// names (the desktop's spelling), the `provider/` grouping of a flat list, the
/// 2-provider / 9-model rule that decides between the options sheet's inline
/// rows and its provider list, the current model's "GLM 5.3 · Mistral" label,
/// the search over provider and model names, and a pick applied as the inline
/// rows apply it.
@MainActor
final class ModelProviderPickerTests: XCTestCase {

    // MARK: - Provider names

    func testKnownProvidersAreSpelledAsOnTheDesktop() {
        XCTAssertEqual(ModelProviderNames.label("mistral"), "Mistral")
        XCTAssertEqual(ModelProviderNames.label("baseten"), "BaseTen")
        XCTAssertEqual(ModelProviderNames.label("friendliai"), "FriendliAI")
        XCTAssertEqual(ModelProviderNames.label("zai"), "Z.ai")
        XCTAssertEqual(ModelProviderNames.label("openai-codex"), "OpenAI Codex")
        XCTAssertEqual(ModelProviderNames.label("xai"), "xAI")
        XCTAssertEqual(ModelProviderNames.label(" BaseTen "), "BaseTen")
    }

    func testOtherProvidersAreTitleCased() {
        XCTAssertEqual(ModelProviderNames.label("ollama"), "Ollama")
        XCTAssertEqual(ModelProviderNames.label("qwen-serve"), "Qwen Serve")
        XCTAssertEqual(ModelProviderNames.label("my_gateway  two"), "My Gateway Two")
        XCTAssertEqual(ModelProviderNames.label("inco"), "Inco")
    }

    func testAValueSplitsOnItsFirstSlash() {
        XCTAssertEqual(ModelProviderNames.split("mistral/zai-glm-5-3")?.provider, "mistral")
        XCTAssertEqual(ModelProviderNames.split("baseten/zai-org/GLM-5.3")?.id, "zai-org/GLM-5.3")
        XCTAssertNil(ModelProviderNames.split("glm-5.3"))
        XCTAssertNil(ModelProviderNames.split("/glm-5.3"))
        XCTAssertNil(ModelProviderNames.split("mistral/"))
    }

    func testTheModelIsNamedWithoutItsProviderAndTheProviderBesideIt() {
        func name(_ value: String, _ display: String?) -> String? {
            ModelProviderNames.providerModelName(value: value, name: display)?.formatted
        }
        XCTAssertEqual(name("mistral/zai-glm-5-3", "mistral/GLM 5.3"), "GLM 5.3 · Mistral")
        // A custom provider's name repeating the provider loses the repeat.
        XCTAssertEqual(name("baseten/zai-org/GLM-5.3", "baseten/GLM 5.3 (BaseTen)"), "GLM 5.3 · BaseTen")
        XCTAssertEqual(name("friendliai/zai-org/GLM-5.3", "friendliai/GLM-5.3 (Friendli AI)"), "GLM-5.3 · FriendliAI")
        XCTAssertEqual(name("fireworks/glm-5p3", "GLM 5.3 (Fireworks AI)"), "GLM 5.3 · Fireworks")
        // A note in parentheses that isn't the provider stays.
        XCTAssertEqual(name("inco/glm-5.3:fast", "inco/GLM 5.3 (Fast)"), "GLM 5.3 (Fast) · Inco")
        // No name: the id stands in.
        XCTAssertEqual(name("qwen-serve/Qwen3.5-Max", nil), "Qwen3.5-Max · Qwen Serve")
        XCTAssertNil(name("glm-5.3", "GLM 5.3"))
    }

    func testOnlyPiShowsTheProvider() {
        XCTAssertTrue(ModelProviderNames.showsProvider(for: .pi))
        XCTAssertFalse(ModelProviderNames.showsProvider(for: .openCode))
        XCTAssertFalse(ModelProviderNames.showsProvider(for: .claudeCode))
        XCTAssertFalse(ModelProviderNames.showsProvider(for: nil))
    }

    // MARK: - Grouping

    func testAFlatPiListIsGroupedByProviderInTheAgentsOrder() throws {
        let option = PiModelFixtures.modelOption()
        let groups = try XCTUnwrap(ModelOptionGroups.derivedGroups(option))
        XCTAssertEqual(groups.map(\.key), PiModelFixtures.providerOrder)
        // Every row repeats its `provider/`: that is the header, off the rows.
        XCTAssertEqual(groups.first?.name, "baseten")
        XCTAssertEqual(groups.first?.options.first?.name, "GLM 5.3 Flash (BaseTen)")
        XCTAssertEqual(groups.first?.options.first?.value, "baseten/zai-org/GLM-5.3-Flash")
    }

    func testPiGroupsAreNamedByProviderAndRowsByModel() throws {
        let groups = ModelOptionGroups.withProviderLabels(ModelOptionGroups.listGroups(PiModelFixtures.modelOption()))
        XCTAssertEqual(groups.map(\.name), ["BaseTen", "Fireworks", "FriendliAI", "Inco", "Mistral", "Ollama", "Qwen Serve"])
        let baseten = try XCTUnwrap(groups.first)
        XCTAssertEqual(baseten.options.map(\.name).prefix(2), ["GLM 5.3 Flash", "GLM 5.3"])
        XCTAssertEqual(baseten.options.map(\.value).prefix(2), ["baseten/zai-org/GLM-5.3-Flash", "baseten/zai-org/GLM-5.3"])
    }

    func testValuesWithoutAProviderComeFirstWithNoHeader() throws {
        let option = Self.select(id: "model", values: [("opencode/big-pickle", "OpenCode Zen/Big Pickle"),
                                                       ("auto", "Auto"),
                                                       ("opencode/grok-code", "OpenCode Zen/Grok Code"),
                                                       ("anthropic/claude", "Claude"),
                                                       ("openai/gpt", "GPT-6/preview")])
        let groups = try XCTUnwrap(ModelOptionGroups.derivedGroups(option))
        XCTAssertEqual(groups.map(\.key), ["__ungrouped__", "opencode", "anthropic", "openai"])
        XCTAssertEqual(groups.map(\.name), [nil, "OpenCode Zen", "anthropic", "openai"])
        XCTAssertEqual(groups[1].options.map(\.name), ["Big Pickle", "Grok Code"])
        // One row's name prefix is only a provider when it is the value's.
        XCTAssertEqual(groups[3].options.map(\.name), ["GPT-6/preview"])
    }

    func testAListThatGroupingWouldNotHelpStaysAsItIs() {
        // No prefixes at all.
        XCTAssertNil(ModelOptionGroups.derivedGroups(Self.select(id: "model", values: [("opus", "Opus"), ("sonnet", "Sonnet")])))
        // One provider whose names don't repeat it.
        XCTAssertNil(ModelOptionGroups.derivedGroups(Self.select(id: "model", values: [("a/x", "X"), ("a/y", "Y")])))
        // Not the model selector.
        XCTAssertNil(ModelOptionGroups.derivedGroups(Self.select(id: "effort", values: [("a/x", "a/X"), ("b/y", "b/Y")])))
        XCTAssertEqual(ModelOptionGroups.listGroups(Self.select(id: "model", values: [("opus", "Opus")])).map(\.key),
                       ["__all__"])
    }

    func testTheAgentsOwnGroupsAreKept() throws {
        let option = Self.grouped(id: "model", groups: [("openrouter", "OpenRouter", 5), ("custom:codeg", "codeg", 4)])
        XCTAssertNil(ModelOptionGroups.derivedGroups(option))
        XCTAssertEqual(ModelOptionGroups.listGroups(option).map(\.name), ["OpenRouter", "codeg"])
        let picker = try XCTUnwrap(ModelProviderPicker(option: option, agent: .hermes, currentValue: "custom:codeg:m2"))
        XCTAssertEqual(picker.providers.map(\.label), ["OpenRouter", "codeg"])
        XCTAssertEqual(picker.currentProvider?.key, "custom:codeg")
        XCTAssertEqual(picker.currentLabel, "Model 2 · codeg")
    }

    // MARK: - The 2-provider / 9-model rule

    func testALongListAcrossProvidersIsSplitByProvider() throws {
        let picker = try XCTUnwrap(ModelProviderPicker(option: PiModelFixtures.modelOption(), agent: .pi,
                                                       currentValue: nil))
        XCTAssertEqual(picker.providers.map(\.label),
                       ["BaseTen", "Fireworks", "FriendliAI", "Inco", "Mistral", "Ollama", "Qwen Serve"])
        XCTAssertEqual(picker.providers.map(\.models.count), [5, 3, 5, 4, 4, 2, 2])
        XCTAssertEqual(picker.modelCount, 25)
    }

    func testNineModelsAcrossTwoProvidersIsTheThreshold() {
        let eight = Self.select(id: "model", values: Self.values("a", 4) + Self.values("b", 4))
        let nine = Self.select(id: "model", values: Self.values("a", 4) + Self.values("b", 5))
        XCTAssertNil(ModelProviderPicker(option: eight, agent: .pi, currentValue: nil))
        XCTAssertNotNil(ModelProviderPicker(option: nine, agent: .pi, currentValue: nil))
        XCTAssertEqual(ModelProviderPicker.minimumModels, 9)
    }

    func testOneProviderOrAShortListStaysInline() {
        // Twenty models, one provider.
        XCTAssertNil(ModelProviderPicker(option: Self.select(id: "model", values: Self.values("a", 20)),
                                         agent: .pi, currentValue: nil))
        // Claude's handful, no providers.
        XCTAssertNil(ModelProviderPicker(option: Self.select(id: "model", values: [("opus", "Opus"), ("sonnet", "Sonnet")]),
                                         agent: .claudeCode, currentValue: nil))
        // A long list that isn't the model selector.
        XCTAssertNil(ModelProviderPicker(option: Self.select(id: "effort", category: "thought_level",
                                                             values: Self.values("a", 6) + Self.values("b", 6)),
                                         agent: .pi, currentValue: nil))
    }

    func testTheModelCategoryCountsAsTheModelSelector() {
        let option = Self.select(id: "llm", category: "model", values: Self.values("a", 5) + Self.values("b", 5))
        XCTAssertNotNil(ModelProviderPicker(option: option, agent: .pi, currentValue: nil))
    }

    // MARK: - The current model

    func testTheCurrentModelIsShownWithItsProvider() throws {
        let picker = try XCTUnwrap(ModelProviderPicker(option: PiModelFixtures.modelOption(current: "mistral/zai-glm-5-3"),
                                                       agent: .pi, currentValue: nil))
        XCTAssertEqual(picker.currentProvider?.label, "Mistral")
        XCTAssertEqual(picker.currentModel?.name, "GLM 5.3")
        XCTAssertEqual(picker.currentLabel, "GLM 5.3 · Mistral")
    }

    func testTheSheetsSelectionWinsOverTheListsCurrentValue() throws {
        let picker = try XCTUnwrap(ModelProviderPicker(option: PiModelFixtures.modelOption(current: "mistral/zai-glm-5-3"),
                                                       agent: .pi, currentValue: "baseten/zai-org/GLM-5.3"))
        XCTAssertEqual(picker.currentProvider?.key, "baseten")
        XCTAssertEqual(picker.currentLabel, "GLM 5.3 · BaseTen")
    }

    func testAModelTheListDoesNotHaveStillNamesItsProvider() throws {
        let picker = try XCTUnwrap(ModelProviderPicker(option: PiModelFixtures.modelOption(), agent: .pi,
                                                       currentValue: "mistral/magistral-2"))
        XCTAssertNil(picker.currentProvider)
        XCTAssertEqual(picker.currentLabel, "magistral-2 · Mistral")
    }

    func testNoCurrentModelHasNoLabel() throws {
        let picker = try XCTUnwrap(ModelProviderPicker(option: PiModelFixtures.modelOption(current: ""), agent: .pi,
                                                       currentValue: nil))
        XCTAssertNil(picker.currentLabel)
        XCTAssertNil(picker.currentProvider)
    }

    func testAnotherAgentsCurrentModelNamesItsProviderGroup() throws {
        let values: [(String, String)] = (1...5).map { ("opencode/m\($0)", "OpenCode Zen/Model \($0)") }
            + (1...5).map { ("anthropic/c\($0)", "Claude \($0)") }
        let picker = try XCTUnwrap(ModelProviderPicker(option: Self.select(id: "model", values: values),
                                                       agent: .openCode, currentValue: "opencode/m2"))
        XCTAssertEqual(picker.providers.map(\.label), ["OpenCode Zen", "Anthropic"])
        XCTAssertEqual(picker.currentLabel, "Model 2 · OpenCode Zen")
        // Other agents keep their own row names.
        XCTAssertEqual(picker.provider("anthropic")?.models.first?.name, "Claude 1")
    }

    // MARK: - Search

    func testSearchingModelAndProviderFindsThatProvidersModel() throws {
        let picker = try XCTUnwrap(ModelProviderPicker(option: PiModelFixtures.modelOption(), agent: .pi, currentValue: nil))
        let matches = picker.search("glm mistral")
        XCTAssertEqual(matches.map(\.label), ["Mistral"])
        XCTAssertEqual(matches.first?.models.map(\.name), ["GLM 5.3", "GLM 5.3 Flash"])
        XCTAssertEqual(matches.first?.models.first?.value, "mistral/zai-glm-5-3")
    }

    func testSearchingAModelListsItUnderEveryProvider() throws {
        let picker = try XCTUnwrap(ModelProviderPicker(option: PiModelFixtures.modelOption(), agent: .pi, currentValue: nil))
        let matches = picker.search("GLM 5.3 flash")
        XCTAssertEqual(matches.map(\.label), ["BaseTen", "FriendliAI", "Mistral"])
        XCTAssertEqual(matches.map { $0.models.map(\.name) }, [["GLM 5.3 Flash"], ["GLM-5.3 Flash"], ["GLM 5.3 Flash"]])
    }

    func testSearchingAProviderListsAllItsModels() throws {
        let picker = try XCTUnwrap(ModelProviderPicker(option: PiModelFixtures.modelOption(), agent: .pi, currentValue: nil))
        XCTAssertEqual(picker.search("qwen serve").map(\.label), ["Qwen Serve"])
        XCTAssertEqual(picker.search("  BASETEN ").first?.models.count, 5)
    }

    func testAnEmptySearchKeepsEveryProviderAndNoMatchKeepsNone() throws {
        let picker = try XCTUnwrap(ModelProviderPicker(option: PiModelFixtures.modelOption(), agent: .pi, currentValue: nil))
        XCTAssertEqual(picker.search("   "), picker.providers)
        XCTAssertTrue(picker.search("gpt-9").isEmpty)
    }

    func testTheModelsWithoutAProviderAreFoundAsOther() throws {
        let values: [(String, String)] = [("auto", "Auto")] + Self.values("a", 4) + Self.values("b", 4)
        let picker = try XCTUnwrap(ModelProviderPicker(option: Self.select(id: "model", values: values),
                                                       agent: .pi, currentValue: nil))
        XCTAssertNil(picker.providers.first?.label)
        XCTAssertEqual(picker.search("other", other: "Other").first?.models.map(\.value), ["auto"])
        XCTAssertEqual(picker.search("其他", other: "其他").first?.models.map(\.value), ["auto"])
    }

    // MARK: - Picking

    func testPickingAModelAppliesItAsTheInlineRowsDoAndGoesBack() async throws {
        let server = MockCodegServer()
        server.on("acp_set_config_option") { _ in .body("null") }
        server.on("acp_get_session_snapshot") { _ in .body(PiModelFixtures.connectionSnapshotJSON(current: "inco/glm-5.3")) }
        let options = AgentOptionsModel(client: server.client)
        defer { options.teardown() }
        options.resolveConnection = { "conn-1" }
        options.applyLiveSnapshot(modes: nil, currentMode: nil, configOptions: PiModelFixtures.configOptions())
        var closed = 0
        let context = ModelPickerContext(options: options, isBusy: true, cardWaiting: false, close: { closed += 1 })
        let option = try XCTUnwrap(context.option("model"))
        XCTAssertEqual(context.picker(for: option)?.currentProvider?.key, "mistral")
        XCTAssertTrue(context.availability(option).enabled, "a model changes while the agent responds")

        context.pick(option, "inco/glm-5.3")

        XCTAssertEqual(closed, 1)
        XCTAssertEqual(options.selectedConfig["model"], "inco/glm-5.3")
        XCTAssertEqual(context.picker(for: option)?.currentProvider?.key, "inco")
        XCTAssertFalse(context.availability(option).enabled, "the next pick waits for this one")
        let settled = await eventually { options.applying.isEmpty }
        XCTAssertTrue(settled)
        XCTAssertEqual(options.selectedConfig["model"], "inco/glm-5.3")
        let call = try XCTUnwrap(server.calls("acp_set_config_option").first)
        XCTAssertEqual(call.body["configId"] as? String, "model")
        XCTAssertEqual(call.body["valueId"] as? String, "inco/glm-5.3")
    }

    // MARK: - Helpers

    private static func values(_ provider: String, _ count: Int) -> [(String, String)] {
        (1...count).map { ("\(provider)/m\($0)", "\(provider)/Model \($0)") }
    }

    private static func select(id: String, category: String? = nil, values: [(String, String)]) -> SessionConfigOption {
        SessionConfigOption(id: id, name: id.capitalized, description: nil, category: category,
                            kind: .select(currentValue: values.first?.0 ?? "",
                                          options: values.map { SessionConfigSelectOption(value: $0.0, name: $0.1, description: nil) },
                                          groups: []))
    }

    /// An option grouped by the agent: (group id, name, model count).
    private static func grouped(id: String, groups: [(String, String, Int)]) -> SessionConfigOption {
        let built = groups.map { group, name, count in
            SessionConfigSelectGroup(group: group, name: name, options: (1...count).map {
                SessionConfigSelectOption(value: "\(group):m\($0)", name: "Model \($0)", description: nil)
            })
        }
        return SessionConfigOption(id: id, name: "Model", description: nil, category: "model",
                                   kind: .select(currentValue: "", options: [], groups: built))
    }
}

/// A Pi model selector as pi-acp sends it through the codeg server: one flat
/// list, values `provider/model-id` and names `provider/Name`, seven providers
/// (custom providers in `models.json` often repeat the provider in the name).
enum PiModelFixtures {
    static let providerOrder = ["baseten", "fireworks", "friendliai", "inco", "mistral", "ollama", "qwen-serve"]

    static let models: [(provider: String, id: String, name: String)] = [
        ("baseten", "zai-org/GLM-5.3-Flash", "GLM 5.3 Flash (BaseTen)"),
        ("baseten", "zai-org/GLM-5.3", "GLM 5.3 (BaseTen)"),
        ("baseten", "zai-org/GLM-5.3-Fast", "GLM 5.3 Fast (BaseTen)"),
        ("baseten", "zai-org/GLM-5.2", "GLM 5.2 (BaseTen)"),
        ("baseten", "deepseek-ai/DeepSeek-V4.1-Flash", "DeepSeek V4.1 Flash (BaseTen)"),
        ("fireworks", "accounts/fireworks/models/glm-5p3", "GLM 5.3"),
        ("fireworks", "accounts/fireworks/models/kimi-k3", "Kimi K3"),
        ("fireworks", "accounts/fireworks/models/deepseek-v4p1", "DeepSeek V4.1"),
        ("friendliai", "zai-org/GLM-5.3", "GLM-5.3 (FriendliAI)"),
        ("friendliai", "zai-org/GLM-5.3-Flash", "GLM-5.3 Flash (FriendliAI)"),
        ("friendliai", "zai-org/GLM-5.2", "GLM-5.2 (FriendliAI)"),
        ("friendliai", "google/gemma-4-31B-it", "Gemma 4 31B IT (FriendliAI)"),
        ("friendliai", "MiniMaxAI/MiniMax-M2.5", "MiniMax M2.5 (FriendliAI)"),
        ("inco", "glm-5.3:fast", "GLM 5.3 FAST (Inco)"),
        ("inco", "glm-5.3", "GLM 5.3 (Inco)"),
        ("inco", "kimi-k3:fast", "Kimi K3 FAST (Inco)"),
        ("inco", "minimax-m3", "MiniMax M3 (Inco)"),
        ("mistral", "zai-glm-5-3", "GLM 5.3"),
        ("mistral", "zai-glm-5-3-flash", "GLM 5.3 Flash"),
        ("mistral", "devstral-3", "Devstral 3"),
        ("mistral", "mistral-large-3", "Mistral Large 3"),
        ("ollama", "qwen3.5-coder:32b", "qwen3.5-coder:32b"),
        ("ollama", "gpt-oss:20b", "gpt-oss:20b"),
        ("qwen-serve", "Qwen3.5-Coder-480B", "Qwen3.5 Coder 480B"),
        ("qwen-serve", "Qwen3.5-Max", "Qwen3.5 Max"),
    ]

    /// The `model` and `thought_level` options, snake_case as the server sends them.
    static func configOptionsWire(current: String = "mistral/zai-glm-5-3") -> [[String: Any]] {
        let modelChoices: [[String: Any]] = models.map {
            ["value": "\($0.provider)/\($0.id)", "name": "\($0.provider)/\($0.name)", "description": NSNull()]
        }
        let thinking: [[String: Any]] = ["low", "high", "max"].map {
            ["value": $0, "name": "Thinking: \($0)", "description": NSNull()]
        }
        return [
            ["id": "model", "name": "Model", "description": "Select the model for this session", "category": "model",
             "kind": ["type": "select", "current_value": current, "options": modelChoices, "groups": []]],
            ["id": "thought_level", "name": "Thinking", "description": "Set the reasoning effort for this session",
             "category": "thought_level",
             "kind": ["type": "select", "current_value": "high", "options": thinking, "groups": []]],
        ]
    }

    static func configOptions(current: String = "mistral/zai-glm-5-3") -> [SessionConfigOption] {
        let data = try! JSONSerialization.data(withJSONObject: configOptionsWire(current: current))
        return try! CodegJSON.decoder.decode([SessionConfigOption].self, from: data)
    }

    static func modelOption(current: String = "mistral/zai-glm-5-3") -> SessionConfigOption {
        configOptions(current: current)[0]
    }

    /// `acp_get_session_snapshot` for a Pi connection on `current`.
    static func connectionSnapshotJSON(current: String = "mistral/zai-glm-5-3") -> String {
        let body: [String: Any] = [
            "connection_id": "conn-1", "status": "connected", "selectors_ready": true,
            "config_options": configOptionsWire(current: current), "available_commands": [],
        ]
        let data = try! JSONSerialization.data(withJSONObject: body)
        return String(decoding: data, as: UTF8.self)
    }

    static func snapshot(current: String = "mistral/zai-glm-5-3") -> SessionSnapshot {
        try! CodegJSON.decoder.decode(SessionSnapshot.self, from: Data(connectionSnapshotJSON(current: current).utf8))
    }
}
