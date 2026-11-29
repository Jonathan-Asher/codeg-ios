import Foundation

extension CodegClient {
    /// A draft is small and only worth having while it is fresh: a save that
    /// can't get through soon is retried with the next edit instead.
    static let draftSession: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 10
        cfg.timeoutIntervalForResource = 20
        return URLSession(configuration: cfg)
    }()

    /// The conversation's message-box draft on this server, shared with its
    /// other clients; nil when none was ever saved (codeg fork
    /// `docs/draft-sync.md`).
    func conversationDraft(conversationId: Int) async throws -> ConversationDraft? {
        try await postJSON("get_conversation_draft", ConversationDraftBody(conversationId: conversationId),
                           session: Self.draftSession)
    }

    /// Save the draft against the revision this client last saw.
    func saveConversationDraft(_ body: SetConversationDraftBody) async throws -> ConversationDraftSaveResult {
        try await postJSON("set_conversation_draft", body, session: Self.draftSession)
    }
}
