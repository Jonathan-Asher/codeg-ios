import XCTest
@testable import Codeg

/// A codeg server for Settings › API Keys that keeps keys as codeg does: a
/// dictation provider's key is set by a non-empty `apiKey` (trimmed) for
/// `keyProvider` (else the provider in use) and removed by an empty one; a
/// model provider's key is replaced by `update_model_provider`.
private final class KeysServer: ServerKeysTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var settings: DictationRefineSettings
    private var providers: [ModelProviderKeyItem]
    private var _updates: [DictationRefineSettingsUpdate] = []
    private var _providerKeys: [(id: Int, apiKey: String)] = []
    private var _storedKeys: [String: String] = [:]
    var restartsNeeded = 0
    var failDictation: Error?
    var failProviders: Error?

    init(settings: DictationRefineSettings = KeysServer.groqInUse, providers: [ModelProviderKeyItem] = []) {
        self.settings = settings
        self.providers = providers
    }

    static let groqInUse = DictationRefineSettings(
        configured: false,
        providers: [DictationRefineProvider(id: "groq", label: "Groq", hasKey: false, defaultModel: "openai/gpt-oss-120b"),
                    DictationRefineProvider(id: "cerebras", label: "Cerebras", hasKey: true),
                    DictationRefineProvider(id: "google", label: "Google Cloud Translation", hasKey: false),
                    DictationRefineProvider(id: "custom", label: "Custom (OpenAI-compatible)", hasKey: false)],
        provider: "groq")

    var updates: [DictationRefineSettingsUpdate] { lock.withLock { _updates } }
    var providerKeys: [(id: Int, apiKey: String)] { lock.withLock { _providerKeys } }
    func storedKey(_ provider: String) -> String? { lock.withLock { _storedKeys[provider] } }

    func dictationKeySettings() async throws -> DictationRefineSettings {
        if let failDictation { throw failDictation }
        return lock.withLock { settings }
    }

    func updateDictationKeySettings(_ update: DictationRefineSettingsUpdate) async throws -> DictationRefineSettings {
        lock.withLock {
            _updates.append(update)
            if let provider = update.provider { settings.provider = provider }
            if let key = update.apiKey {
                let target = update.keyProvider ?? settings.provider ?? ""
                let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
                _storedKeys[target] = trimmed.isEmpty ? nil : trimmed
                if let index = settings.providers.firstIndex(where: { $0.id == target }) {
                    settings.providers[index].hasKey = !trimmed.isEmpty
                }
            }
            settings.configured = settings.providers.contains { $0.id == settings.provider && $0.hasKey }
            return settings
        }
    }

    func modelProviderKeys() async throws -> [ModelProviderKeyItem] {
        if let failProviders { throw failProviders }
        return lock.withLock { providers }
    }

    func setModelProviderKey(id: Int, apiKey: String) async throws -> Int {
        lock.withLock {
            _providerKeys.append((id, apiKey))
            if let index = providers.firstIndex(where: { $0.id == id }) {
                let old = providers[index]
                providers[index] = ModelProviderKeyItem(id: old.id, name: old.name, agentName: old.agentName,
                                                        hasKey: !apiKey.isEmpty)
            }
            return restartsNeeded
        }
    }
}

/// Settings › API Keys: what each request carries (an empty `apiKey` only
/// from Remove), what the rows say (only whether a key is set), and how the
/// screen's model follows the server.
@MainActor
final class ServerKeysTests: XCTestCase {
    private let relay = KeysServer.groqInUse

    // MARK: - The requests

    func testABlankKeyIsNeverSent() {
        XCTAssertNil(ServerKeyRequests.setDictationKey(provider: "groq", typed: ""))
        XCTAssertNil(ServerKeyRequests.setDictationKey(provider: "groq", typed: "   \n\t"),
                     "the server trims a key and removes it when nothing is left")
        XCTAssertNil(ServerKeyRequests.setModelProviderKey(id: 3, typed: "  "))
    }

    func testAKeyGoesOutTrimmedForItsProviderOnly() throws {
        let update = try XCTUnwrap(ServerKeyRequests.setDictationKey(provider: "cerebras", typed: "  gsk_live_123\n"))
        XCTAssertEqual(update, DictationRefineSettingsUpdate(apiKey: "gsk_live_123", keyProvider: "cerebras"))
        let provider = try XCTUnwrap(ServerKeyRequests.setModelProviderKey(id: 4, typed: " sk-abc "))
        XCTAssertEqual(provider.id, 4)
        XCTAssertEqual(provider.apiKey, "sk-abc")
    }

    func testOnlyRemoveSendsAnEmptyKey() {
        XCTAssertEqual(ServerKeyRequests.removeDictationKey(provider: "groq"),
                       DictationRefineSettingsUpdate(apiKey: "", keyProvider: "groq"))
        XCTAssertNil(ServerKeyRequests.useDictationProvider("cerebras").apiKey,
                     "switching the provider leaves every key as it is")
        XCTAssertEqual(ServerKeyRequests.useDictationProvider("cerebras").provider, "cerebras")
    }

    func testTheBodyHasOnlyTheFieldsItSets() throws {
        func keys(_ update: DictationRefineSettingsUpdate) throws -> Set<String> {
            let data = try CodegJSON.encoder.encode(update)
            return Set(try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any]).keys)
        }
        let set = try XCTUnwrap(ServerKeyRequests.setDictationKey(provider: "groq", typed: "gsk_1"))
        XCTAssertEqual(try keys(set), ["apiKey", "keyProvider"], "camelCase, as the server reads them")
        XCTAssertEqual(try keys(ServerKeyRequests.useDictationProvider("groq")), ["provider"])
    }

    func testAnUpdateNeverPrintsItsKey() throws {
        let update = try XCTUnwrap(ServerKeyRequests.setDictationKey(provider: "groq", typed: "gsk_secret_value"))
        for text in [String(describing: update), String(reflecting: update), "\(update)"] {
            XCTAssertFalse(text.contains("gsk_secret_value"), text)
            XCTAssertTrue(text.contains("<redacted>"), text)
        }
        var dumped = ""
        dump(update, to: &dumped)
        XCTAssertFalse(dumped.contains("gsk_secret_value"), dumped)
    }

    func testACustomEndpointIsOfferedOnlyWhenItIsSetUp() {
        XCTAssertEqual(ServerKeyRequests.selectableDictationProviders(relay).map(\.id), ["groq", "cerebras", "google"])
        var custom = relay
        custom.endpoint = "https://llm.example.com/v1"
        custom.model = "qwen"
        XCTAssertEqual(ServerKeyRequests.selectableDictationProviders(custom).map(\.id),
                       ["groq", "cerebras", "google", "custom"])
    }

    // MARK: - The screen's model

    func testTheRowsSayOnlyWhetherAKeyIsSet() async {
        let server = KeysServer(providers: [ModelProviderKeyItem(id: 1, name: "Baseten", agentName: "Gemini CLI", hasKey: true),
                                            ModelProviderKeyItem(id: 2, name: "Local", agentName: "Codex CLI", hasKey: false)])
        let model = ServerKeysModel(transport: server)
        await model.load()
        let settings = model.dictation.value
        XCTAssertEqual(settings?.providers.map(\.hasKey), [false, true, false, false])
        XCTAssertEqual(settings?.provider, "groq")
        XCTAssertEqual(model.modelProviders.value?.map(\.hasKey), [true, false])
    }

    func testSavingAKeySendsItOnceAndShowsItSet() async throws {
        let server = KeysServer()
        let model = ServerKeysModel(transport: server)
        await model.load()

        let sent = try await model.saveDictationKey(provider: "groq", typed: " gsk_new ")
        XCTAssertTrue(sent)
        XCTAssertEqual(server.updates, [DictationRefineSettingsUpdate(apiKey: "gsk_new", keyProvider: "groq")])
        XCTAssertEqual(server.storedKey("groq"), "gsk_new")
        XCTAssertEqual(model.dictation.value?.providers.first?.hasKey, true, "the server's answer, not a guess")
        XCTAssertEqual(model.dictation.value?.isSetUp, true)
        XCTAssertEqual(model.notice, "Groq key saved")
        XCTAssertEqual(server.storedKey("cerebras"), nil, "no other provider was touched")
    }

    func testABlankSaveSendsNothing() async throws {
        let server = KeysServer()
        let model = ServerKeysModel(transport: server)
        await model.load()
        let sentDictation = try await model.saveDictationKey(provider: "cerebras", typed: "  ")
        let sentProvider = try await model.saveModelProviderKey(id: 1, typed: "")
        XCTAssertFalse(sentDictation)
        XCTAssertFalse(sentProvider)
        XCTAssertTrue(server.updates.isEmpty, "a blank field would remove the key on the server")
        XCTAssertTrue(server.providerKeys.isEmpty)
        XCTAssertEqual(model.dictation.value?.providers[1].hasKey, true, "Cerebras keeps its key")
    }

    func testRemoveIsTheOnlyWayToDeleteAKey() async throws {
        let server = KeysServer()
        let model = ServerKeysModel(transport: server)
        await model.load()
        try await model.removeDictationKey(provider: "cerebras")
        XCTAssertEqual(server.updates, [DictationRefineSettingsUpdate(apiKey: "", keyProvider: "cerebras")])
        XCTAssertEqual(model.dictation.value?.providers[1].hasKey, false)
        XCTAssertEqual(model.notice, "Cerebras key removed")
    }

    func testSwitchingTheProviderSendsNoKey() async throws {
        let server = KeysServer()
        let model = ServerKeysModel(transport: server)
        await model.load()
        try await model.useDictationProvider("cerebras")
        XCTAssertEqual(server.updates, [DictationRefineSettingsUpdate(provider: "cerebras")])
        XCTAssertEqual(model.dictation.value?.provider, "cerebras")
        XCTAssertEqual(model.dictation.value?.isSetUp, true, "Cerebras already has a key")
        try await model.useDictationProvider("cerebras")
        XCTAssertEqual(server.updates.count, 1, "picking the provider in use sends nothing")
    }

    func testAModelProviderKeyIsReplacedAndTheListReadAgain() async throws {
        let server = KeysServer(providers: [ModelProviderKeyItem(id: 7, name: "Baseten", agentName: "Gemini CLI", hasKey: false)])
        server.restartsNeeded = 2
        let model = ServerKeysModel(transport: server)
        await model.load()
        let sent = try await model.saveModelProviderKey(id: 7, typed: "bt-key\n")
        XCTAssertTrue(sent)
        XCTAssertEqual(server.providerKeys.map { $0.id }, [7])
        XCTAssertEqual(server.providerKeys.map { $0.apiKey }, ["bt-key"])
        XCTAssertEqual(model.modelProviders.value?.first?.hasKey, true)
        XCTAssertEqual(model.notice, "Baseten key saved. Sessions running with it use it after a restart.")
    }

    func testAnOlderServerAndAFailedReadAreSaidApart() async {
        let older = KeysServer()
        older.failDictation = APIError.server(status: 501, code: "not_implemented", message: "unknown command")
        let olderModel = ServerKeysModel(transport: older)
        await olderModel.load()
        XCTAssertEqual(olderModel.dictation, .notAvailable)
        XCTAssertNotNil(olderModel.modelProviders.value, "the other section still loads")

        let flaky = KeysServer()
        let model = ServerKeysModel(transport: flaky)
        await model.load()
        flaky.failDictation = APIError.transport("offline")
        await model.load()
        XCTAssertNotNil(model.dictation.value, "a failed refresh keeps what was shown")

        let fresh = ServerKeysModel(transport: flaky)
        await fresh.load()
        guard case .failed = fresh.dictation else { return XCTFail("a first read that failed says so") }
    }

    func testAFailedSaveThrowsAndChangesNothing() async {
        let server = FailingKeysServer()
        let model = ServerKeysModel(transport: server)
        await model.load()
        do {
            try await model.saveDictationKey(provider: "groq", typed: "gsk_x")
            XCTFail("the server refused")
        } catch {
            XCTAssertEqual(model.dictation.value?.providers.first?.hasKey, false)
            XCTAssertNil(model.notice)
        }
    }
}

/// A server whose key store refuses every write.
private final class FailingKeysServer: ServerKeysTransport, @unchecked Sendable {
    func dictationKeySettings() async throws -> DictationRefineSettings { KeysServer.groqInUse }
    func updateDictationKeySettings(_ update: DictationRefineSettingsUpdate) async throws -> DictationRefineSettings {
        throw APIError.server(status: 500, code: "io_error", message: "Could not store the Groq key")
    }
    func modelProviderKeys() async throws -> [ModelProviderKeyItem] { [] }
    func setModelProviderKey(id: Int, apiKey: String) async throws -> Int { 0 }
}
