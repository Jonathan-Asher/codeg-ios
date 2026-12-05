import Foundation

// Settings › API Keys over the commands codeg's desktop Settings uses:
// `get_dictation_refine_settings` / `update_dictation_refine_settings`
// (Settings › General › Dictation clean-up and translation) and
// `list_model_providers` / `update_model_provider` (Settings › Model
// Providers). The request bodies are never logged.

extension DictationRefineWire {
    /// Takes ``DictationRefineSettingsUpdate``; answers as `settingsCommand`.
    static let updateSettingsCommand = "update_dictation_refine_settings"
}

extension CodegClient: ServerKeysTransport {
    func dictationKeySettings() async throws -> DictationRefineSettings {
        try await dictationRefineSettings()
    }

    func updateDictationKeySettings(_ update: DictationRefineSettingsUpdate) async throws -> DictationRefineSettings {
        let settings: DictationRefineSettings = try await postJSON(DictationRefineWire.updateSettingsCommand, update)
        // The next dictation asks again rather than going by the old answer.
        await DictationRefineStatusCache.shared.forget(refineServerKey)
        return settings
    }

    func modelProviderKeys() async throws -> [ModelProviderKeyItem] {
        try await listModelProviders().map {
            ModelProviderKeyItem(id: $0.id, name: $0.name, agentName: $0.agentType.displayName,
                                 hasKey: !$0.apiKeyMasked.isEmpty)
        }
    }

    func setModelProviderKey(id: Int, apiKey: String) async throws -> Int {
        try await updateModelProvider(UpdateModelProviderBody(id: id, apiKey: apiKey)).affectedRunningSessions
    }
}
