import Foundation
import Observation

// Settings › API Keys: the keys a codeg server keeps that the iPhone can set,
// through the same commands codeg's desktop Settings uses. A key goes from
// the field straight into one request to the server it is typed for and is
// never kept on the iPhone; what comes back is only whether a key is set.

// MARK: - Wire

/// `update_dictation_refine_settings`'s body (Rust
/// `DictationRefineSettingsUpdate`): a partial update in which every field is
/// optional and an omitted one keeps its value. `apiKey` replaces the stored
/// key of `keyProvider` (the provider in use when that is left out), and an
/// EMPTY `apiKey` REMOVES it; the server trims it first, so blanks remove it
/// too. Made only by ``ServerKeyRequests``, which sends an empty key for
/// Remove and nothing else. Its descriptions leave the key out, so printing
/// or dumping one can't log it.
struct DictationRefineSettingsUpdate: Encodable, Equatable, Sendable {
    var provider: String?
    var model: String?
    var endpoint: String?
    var targetLanguage: String?
    var refine: Bool?
    var translate: Bool?
    var instructions: String?
    var apiKey: String?
    var keyProvider: String?
}

extension DictationRefineSettingsUpdate: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    private var keyShown: String {
        guard let apiKey else { return "nil" }
        return apiKey.isEmpty ? "\"\" (remove)" : "<redacted>"
    }

    var description: String {
        "DictationRefineSettingsUpdate(provider: \(provider ?? "nil"), keyProvider: \(keyProvider ?? "nil"), apiKey: \(keyShown))"
    }

    var debugDescription: String { description }

    var customMirror: Mirror {
        Mirror(self, children: ["provider": provider as Any, "keyProvider": keyProvider as Any, "apiKey": keyShown],
               displayStyle: .struct)
    }
}

/// One model provider as the keys screen shows it: its name, its agent, and
/// whether a key is set. Made from `list_model_providers`, whose clear-text
/// `api_key` is never decoded (``ModelProviderInfo``): only whether its masked
/// form is empty.
struct ModelProviderKeyItem: Identifiable, Equatable, Sendable {
    let id: Int
    let name: String
    /// The agent the provider is for, as the app names it ("Codex CLI").
    let agentName: String
    let hasKey: Bool
}

/// The requests the keys screen sends, as plain functions.
enum ServerKeyRequests {
    /// The key as it is stored: without the spaces and line breaks a paste
    /// brings. nil when nothing is left, which is never sent as a key.
    static func cleaned(_ typed: String) -> String? {
        let key = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        return key.isEmpty ? nil : key
    }

    /// Set or replace a dictation provider's key (`apiKey` + `keyProvider`,
    /// nothing else). nil for a blank entry: the server would take an empty
    /// key as Remove.
    static func setDictationKey(provider: String, typed: String) -> DictationRefineSettingsUpdate? {
        guard let key = cleaned(typed) else { return nil }
        return DictationRefineSettingsUpdate(apiKey: key, keyProvider: provider)
    }

    /// Remove a dictation provider's key: the only request with an empty
    /// `apiKey`, sent only from Remove Key.
    static func removeDictationKey(provider: String) -> DictationRefineSettingsUpdate {
        DictationRefineSettingsUpdate(apiKey: "", keyProvider: provider)
    }

    /// Clean up and translate with `provider` from now on. No `apiKey`, so
    /// every stored key stays as it is; the server drops a model override
    /// that belonged to the old provider.
    static func useDictationProvider(_ provider: String) -> DictationRefineSettingsUpdate {
        DictationRefineSettingsUpdate(provider: provider)
    }

    /// A model provider's new key, for `update_model_provider {id, apiKey}`
    /// (every other field left out, so kept). nil for a blank entry: the
    /// server would store it as an empty key. There is no Remove: as on the
    /// desktop, a provider always has a key.
    static func setModelProviderKey(id: Int, typed: String) -> (id: Int, apiKey: String)? {
        guard let key = cleaned(typed) else { return nil }
        return (id, key)
    }

    /// The dictation providers the phone offers to switch to: every one but
    /// a custom endpoint that has none set up, which needs its endpoint and
    /// model from codeg Settings on the computer.
    static func selectableDictationProviders(_ settings: DictationRefineSettings) -> [DictationRefineProvider] {
        settings.providers.filter { provider in
            guard provider.id == customDictationProvider else { return true }
            return provider.id == settings.provider
                || (settings.endpoint?.isEmpty == false && settings.model?.isEmpty == false)
        }
    }

    /// The OpenAI-compatible endpoint of your own, whose key is optional.
    static let customDictationProvider = "custom"
}

// MARK: - Transport

/// The server commands the keys screen uses. `CodegClient` is the real one
/// (`CodegClient+Keys.swift`); tests use a stand-in.
protocol ServerKeysTransport: Sendable {
    /// `get_dictation_refine_settings`: each provider's `hasKey`, never a key.
    func dictationKeySettings() async throws -> DictationRefineSettings
    /// `update_dictation_refine_settings`; answers as the read does.
    func updateDictationKeySettings(_ update: DictationRefineSettingsUpdate) async throws -> DictationRefineSettings
    /// `list_model_providers`, without the keys.
    func modelProviderKeys() async throws -> [ModelProviderKeyItem]
    /// `update_model_provider {id, apiKey}`. Answers how many running
    /// sessions use the old key until they restart.
    func setModelProviderKey(id: Int, apiKey: String) async throws -> Int
}

// MARK: - The model

/// What Settings › API Keys shows for one server and what its buttons do.
/// Keys pass through as arguments and are never stored here.
@MainActor
@Observable
final class ServerKeysModel {
    enum LoadState<Value: Equatable>: Equatable {
        case loading
        case loaded(Value)
        /// An older codeg server without the command.
        case notAvailable
        case failed(String)

        var value: Value? {
            if case .loaded(let value) = self { return value }
            return nil
        }
    }

    private(set) var dictation: LoadState<DictationRefineSettings> = .loading
    private(set) var modelProviders: LoadState<[ModelProviderKeyItem]> = .loading
    /// A short confirmation after a save ("Groq key saved").
    var notice: String?

    @ObservationIgnored private let transport: (any ServerKeysTransport)?

    init(transport: (any ServerKeysTransport)?) {
        self.transport = transport
    }

    /// Read both sections. A failed section keeps what it showed before.
    func load() async {
        guard let transport else {
            let message = String(localized: "No server selected.")
            dictation = .failed(message)
            modelProviders = .failed(message)
            return
        }
        dictation = Self.merged(dictation, await Self.read { try await transport.dictationKeySettings() })
        modelProviders = Self.merged(modelProviders, await Self.read { try await transport.modelProviderKeys() })
    }

    /// Save the key typed for the dictation provider `provider`. false when
    /// there was nothing to send (a blank entry, which never goes out).
    @discardableResult
    func saveDictationKey(provider: String, typed: String) async throws -> Bool {
        guard let transport, let update = ServerKeyRequests.setDictationKey(provider: provider, typed: typed)
        else { return false }
        dictation = .loaded(try await transport.updateDictationKeySettings(update))
        notice = String(localized: "\(dictationProviderLabel(provider)) key saved")
        return true
    }

    /// Remove Key, after the confirmation.
    func removeDictationKey(provider: String) async throws {
        guard let transport else { return }
        dictation = .loaded(try await transport.updateDictationKeySettings(
            ServerKeyRequests.removeDictationKey(provider: provider)))
        notice = String(localized: "\(dictationProviderLabel(provider)) key removed")
    }

    /// Clean up and translate with `provider`.
    func useDictationProvider(_ provider: String) async throws {
        guard let transport, provider != dictation.value?.provider else { return }
        dictation = .loaded(try await transport.updateDictationKeySettings(
            ServerKeyRequests.useDictationProvider(provider)))
    }

    /// Save the key typed for model provider `id`. false when there was
    /// nothing to send.
    @discardableResult
    func saveModelProviderKey(id: Int, typed: String) async throws -> Bool {
        guard let transport, let request = ServerKeyRequests.setModelProviderKey(id: id, typed: typed)
        else { return false }
        let restartsNeeded = try await transport.setModelProviderKey(id: request.id, apiKey: request.apiKey)
        let name = modelProviders.value?.first { $0.id == id }?.name ?? ""
        if restartsNeeded > 0 {
            notice = String(localized: "\(name) key saved. Sessions running with it use it after a restart.")
        } else {
            notice = String(localized: "\(name) key saved")
        }
        // The list says whether a key is set; read it again rather than
        // assume.
        if let fresh = try? await transport.modelProviderKeys() { modelProviders = .loaded(fresh) }
        return true
    }

    /// "Groq" for "groq", as the server labels it.
    func dictationProviderLabel(_ id: String) -> String {
        dictation.value?.providers.first { $0.id == id }?.label ?? id
    }

    /// A read that failed keeps what the section showed before.
    private static func merged<Value>(_ old: LoadState<Value>, _ new: LoadState<Value>) -> LoadState<Value> {
        if case .failed = new, old.value != nil { return old }
        return new
    }

    private static func read<Value: Equatable>(_ request: () async throws -> Value) async -> LoadState<Value> {
        do {
            return .loaded(try await request())
        } catch {
            if DictationRefineWire.isNotAvailable(error) { return .notAvailable }
            return .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }
}
