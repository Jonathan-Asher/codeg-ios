import Foundation

/// A conversation's message-box draft as its codeg server keeps it, shared by
/// every client of that server (codeg fork `docs/draft-sync.md`, Rust
/// `ConversationDraftInfo`). Also the payload of `conversation-draft://changed`.
/// The desktop composer's own document (`doc`) is left out: the iPhone shows
/// and edits `text`.
struct ConversationDraft: Decodable, Equatable, Sendable {
    let conversationId: Int
    /// What every client shows; empty once the message was sent.
    let text: String
    /// Grows by one on every save; 0 when nothing was saved yet.
    let rev: Int
    var updatedAt: String?
    /// The client that saved it (one composer of one app or window).
    var clientId: String?
    /// The device that saved it (this app install, a desktop app, a browser).
    var deviceId: String?
    /// What to call that device in "Draft changed on …".
    var deviceName: String?
    /// `desktop`, `web` or `ios`.
    var deviceKind: String?
}

/// The answer to `set_conversation_draft`.
struct ConversationDraftSaveResult: Decodable, Sendable {
    /// `saved`, `unchanged` or `conflict` (another device saved since the
    /// revision the save named; `draft` is the newer one).
    let status: String
    let draft: ConversationDraft

    var isConflict: Bool { status == "conflict" }
}

/// Body of `get_conversation_draft`.
struct ConversationDraftBody: Encodable, Sendable {
    let conversationId: Int
}

/// Body of `set_conversation_draft` (Rust `SetConversationDraftParams`).
struct SetConversationDraftBody: Encodable, Equatable, Sendable {
    let conversationId: Int
    let text: String
    /// The revision this client last saw; the save is refused when the draft
    /// moved on since.
    let baseRev: Int
    /// Save whatever the revision: a send clearing the draft.
    let force: Bool
    let clientId: String
    let deviceId: String
    let deviceName: String?
    let deviceKind: String
}
