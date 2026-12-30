import Foundation

/// HTTP client for a single codeg server. Value type — cheap to create per
/// request; holds the resolved base URL + bearer token. All endpoints are
/// `POST /api/<name>`.
struct CodegClient: Sendable {
    let baseURL: URL
    let token: String
    let session: URLSession

    init(baseURL: URL, token: String, session: URLSession = CodegClient.defaultSession) {
        self.baseURL = baseURL
        self.token = token
        self.session = session
    }

    static let defaultSession: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 30
        cfg.timeoutIntervalForResource = 120
        cfg.waitsForConnectivity = true
        return URLSession(configuration: cfg)
    }()

    /// Snappier session for the frequently-polled list reads (folders +
    /// conversations). These normally answer in well under a second, so a dead
    /// LAN host should surface in ~15s rather than the 30s default — that keeps a
    /// retry quick and the failure banner from feeling stuck. The 60s resource
    /// cap still allows a slow-but-progressing transfer on a large server.
    static let readSession: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 60
        cfg.waitsForConnectivity = true
        return URLSession(configuration: cfg)
    }()

    /// Longer-timeout session for slow server operations: `acp_describe_agent_options`
    /// spawns a probe agent (up to ~60s to come up), and `clone_repository` runs a
    /// full `git clone` that can take a while. The 30s default would abort either.
    static let probeSession: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 90
        cfg.timeoutIntervalForResource = 150
        cfg.waitsForConnectivity = true
        return URLSession(configuration: cfg)
    }()

    /// For `submit_session_feedback`: the server answers once the agent has
    /// taken the message, and a message into a turn held open for background
    /// work can take a while to confirm. With the 30 s default a delivered
    /// message came back as a "network error".
    static let steeringSession: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 90
        cfg.timeoutIntervalForResource = 120
        cfg.waitsForConnectivity = true
        return URLSession(configuration: cfg)
    }()

    /// Very-long-timeout session for agent install/upgrade/uninstall: the server's
    /// `acp_download_agent_binary` / `acp_prepare_npx_agent` / `acp_install_uv_tool`
    /// handlers block until the install finishes (a cold npx/uv install can take
    /// minutes — the web sets a 10-min ceiling on uv). `timeoutIntervalForRequest`
    /// is the inactivity timeout; `timeoutIntervalForResource` is the overall cap.
    static let installSession: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 120
        cfg.timeoutIntervalForResource = 900
        cfg.waitsForConnectivity = true
        return URLSession(configuration: cfg)
    }()

    // MARK: - Endpoints

    /// Validate connectivity + auth for a server profile. Uses the snappier read
    /// session (15s) so a dead LAN host surfaces as offline in ~15s rather than
    /// the 30s default — this endpoint normally answers in well under a second,
    /// and it backs the per-server status dots and the editor's Test Connection.
    func health() async throws -> HealthResponse {
        try await postJSON("health", EmptyBody(), session: Self.readSession)
    }

    /// All projects/folders known to the server.
    func listFolders() async throws -> [FolderDetail] {
        try await postJSON("list_all_folder_details", EmptyBody(), session: Self.readSession)
    }

    /// Folders shown in the workspace lists: open + `regular` only (the server
    /// excludes closed and `chat` scratch folders). Worktree children ARE included
    /// (they carry a `parentId`); the frontend hides those whose root is also open
    /// — see ``FolderVisibility``. Use ``listFolders()`` (the full set) for by-id
    /// lookups so a conversation in a worktree/chat folder still resolves.
    func listOpenFolders() async throws -> [FolderDetail] {
        try await postJSON("list_open_folder_details", EmptyBody(), session: Self.readSession)
    }

    /// The desktop sidebar's folder groups (`list_folder_groups`). Read only so
    /// a folder in an archived group counts as archived; the app draws no
    /// groups.
    func listFolderGroups() async throws -> [FolderGroupDetail] {
        try await postJSON("list_folder_groups", EmptyBody(), session: Self.readSession)
    }

    /// Archive or unarchive one folder (`set_folder_archived`). Presentational
    /// only: the folder stays open and its sessions are untouched.
    @discardableResult
    func setFolderArchived(folderId: Int, archived: Bool) async throws -> FolderDetail {
        try await postJSON("set_folder_archived",
                           SetFolderArchivedBody(folderId: folderId, archived: archived))
    }

    /// Archive or unarchive a desktop folder group and every folder in it
    /// (`set_folder_group_archived`).
    @discardableResult
    func setFolderGroupArchived(groupId: Int, archived: Bool) async throws -> FolderGroupDetail {
        try await postJSON("set_folder_group_archived",
                           SetFolderGroupArchivedBody(groupId: groupId, archived: archived))
    }

    /// Conversations, optionally filtered by folder / status / search text.
    func listConversations(
        folderIds: [Int]? = nil,
        status: String? = nil,
        search: String? = nil,
        sortBy: String? = nil
    ) async throws -> [ConversationSummary] {
        let data = try await send("list_all_conversations", body: ListConversationsBody(
            folderIds: folderIds,
            agentType: nil,
            search: search,
            sortBy: sortBy,
            status: status,
            includeChildren: nil
        ), session: Self.readSession)
        let summaries: [ConversationSummary]
        do { summaries = try CodegJSON.decoder.decode([ConversationSummary].self, from: data) }
        catch { throw APIError.decoding(String(describing: error)) }
        // `selector_state` keys are config ids; read them from the raw JSON so
        // the snake_case key conversion can't rename them.
        return ConversationSelectorState.patch(summaries, from: data)
    }

    /// Full session detail incl. message history.
    func conversationDetail(id: Int) async throws -> ConversationDetail {
        try await decodeConversationDetail(send("get_folder_conversation", body: ConversationIdBody(conversationId: id)))
    }

    /// Session detail with a turn window (see `TranscriptSync`). A server
    /// without the window protocol ignores the window and sends everything.
    /// Large pictures come as previews where the server can
    /// (``conversationDetailTimed(id:window:)``).
    func conversationDetail(id: Int, window: TranscriptSync.Request) async throws -> ConversationDetail {
        try await conversationDetailTimed(id: id, window: window).detail
    }

    /// Older history: up to `limit` turns ending just before `beforeIndex`.
    func conversationTurnsPage(id: Int, beforeIndex: Int, limit: Int) async throws -> ConversationTurnsPage {
        try await postJSON("get_folder_conversation_turns",
                           ConversationTurnsPageBody(conversationId: id, beforeIndex: beforeIndex, limit: limit))
    }

    func decodeConversationDetail(_ data: Data) throws -> ConversationDetail {
        var detail: ConversationDetail
        do { detail = try CodegJSON.decoder.decode(ConversationDetail.self, from: data) }
        catch { throw APIError.decoding(String(describing: error)) }
        if let state = ConversationSelectorState.index(from: data)[detail.summary.id] {
            detail.summary.selectorState = state
        }
        return detail
    }

    /// Create a conversation row up front (before the first prompt) and return its
    /// id. The server broadcasts a `conversation_upsert` on creation, so every
    /// connected client (desktop / web) sees the new session immediately — unlike
    /// the implicit creation that happens when prompting with a nil `conversationId`,
    /// which announces the link only on the prompting client's own stream. Mirrors
    /// the web client's new-tab flow. Response is a bare JSON integer.
    func createConversation(folderId: Int, agentType: AgentType, title: String?) async throws -> Int {
        try await postJSON("create_conversation", CreateConversationBody(
            folderId: folderId,
            agentType: agentType,
            title: title
        ))
    }

    /// Pin or unpin a conversation. Server-side this sets/clears `pinned_at`
    /// (without touching `updated_at`); the response is `null`.
    func setPinned(conversationId: Int, pinned: Bool) async throws {
        _ = try await send("update_conversation_pinned",
                           body: UpdateConversationPinnedBody(conversationId: conversationId, pinned: pinned))
    }

    /// Archive or unarchive one session (server `update_conversation_archived`,
    /// codeg `feat/session-archive`). Archiving also clears its pin and closes
    /// its tabs in every space; unarchiving reopens nothing. The response is
    /// `null`, and the row comes back through the conversation upsert event.
    func setArchived(conversationId: Int, archived: Bool) async throws {
        _ = try await send("update_conversation_archived",
                           body: UpdateConversationArchivedBody(conversationId: conversationId, archived: archived))
    }

    /// Rename a conversation (server `update_conversation_title`). Response is `null`.
    func renameConversation(conversationId: Int, title: String) async throws {
        _ = try await send("update_conversation_title",
                           body: UpdateConversationTitleBody(conversationId: conversationId, title: title))
    }

    /// Set a conversation's lifecycle status (server `update_conversation_status`).
    /// `status` is the raw wire value. Response is `null`.
    func updateStatus(conversationId: Int, status: ConversationStatus) async throws {
        _ = try await send("update_conversation_status",
                           body: UpdateConversationStatusBody(conversationId: conversationId, status: status.rawValue))
    }

    /// Permanently delete a conversation (server `delete_conversation`). Response is `null`.
    func deleteConversation(conversationId: Int) async throws {
        _ = try await send("delete_conversation",
                           body: ConversationIdBody(conversationId: conversationId))
    }

    // MARK: - Folder management (Folders tab "+" menu)

    /// Add a folder to the workspace by its absolute server-side path (upsert +
    /// mark open), returning its full detail. Used by "Open Folder" and after a
    /// clone to register the freshly cloned directory.
    func openFolder(path: String) async throws -> FolderDetail {
        try await postJSON("open_folder", PathBody(path: path))
    }

    /// The server's home directory — the directory browser's default start path.
    /// Returns a bare JSON string (decoded like `acp_connect`'s connection id).
    func homeDirectory() async throws -> String {
        try await postJSON("get_home_directory", EmptyBody())
    }

    /// Subdirectories of `path` for the server-side directory browser (the server
    /// returns directories only).
    func listDirectoryEntries(path: String) async throws -> [DirectoryEntry] {
        try await postJSON("list_directory_entries", PathBody(path: path))
    }

    /// Clone a git repo into `targetDir` (the full destination path) on the
    /// server. Pass `credentials` for a private repo. Runs a real `git clone`, so
    /// it uses the longer-timeout `probeSession`. Returns when the clone finishes;
    /// callers then `openFolder(path: targetDir)` to add it to the workspace.
    func cloneRepository(url: String, targetDir: String, credentials: GitCredentials?) async throws {
        _ = try await send(
            "clone_repository",
            body: CloneRepositoryBody(url: url, targetDir: targetDir, credentials: credentials),
            session: Self.probeSession
        )
    }

    /// Agents registered/installed on the server.
    func listAgents() async throws -> [AcpAgentInfo] {
        try await postJSON("acp_list_agents", EmptyBody())
    }

    /// Spawn (or resume, when `sessionId` is set) an agent process. Returns the
    /// connection id (a bare JSON string). `preferredModeId`/`preferredConfigValues`
    /// (the user's last-used selections) are applied by the server before it
    /// reports session state — see `SelectorPrefsStore`.
    func connect(
        agentType: AgentType,
        workingDir: String?,
        sessionId: String?,
        preferredModeId: String? = nil,
        preferredConfigValues: [String: String]? = nil
    ) async throws -> String {
        let data = try await send("acp_connect", body: ConnectBody(
            agentType: agentType,
            workingDir: workingDir,
            sessionId: sessionId,
            preferredModeId: preferredModeId,
            preferredConfigValues: preferredConfigValues
        ))
        return try Self.decodeConnectionID(data)
    }

    /// Have the server open the agent of session `sessionId` in the background
    /// because the user is about to write to it (codeg fork `acp_preconnect`).
    /// It starts parked; the `connect` that follows (same agent, folder and
    /// session) takes it over through the server's dedup instead of starting
    /// the agent then. Bounded on the server (one such open at a time, none
    /// while it is busy). A server without it answers 404, read as `.skipped`.
    @discardableResult
    func preconnect(agentType: AgentType, workingDir: String?, sessionId: String) async throws -> PreconnectOutcome {
        let data: Data
        do {
            data = try await send("acp_preconnect", body: PreconnectBody(
                agentType: agentType, workingDir: workingDir, sessionId: sessionId
            ))
        } catch APIError.server(let status, _, _) where status == 404 || status == 405 {
            return .skipped
        }
        return (try? CodegJSON.decoder.decode(PreconnectOutcome.self, from: data)) ?? .skipped
    }

    /// Send a prompt to a live connection. The reply streams over the WebSocket.
    /// Returns whether the server already had this message (the same
    /// `clientMessageId` accepted before, so it was not sent again); an older
    /// server answers with no body, which reads as false. `spoken`: the
    /// message was said in Talk (sent as `spoken: true`; nil sends nothing).
    @discardableResult
    func prompt(
        connectionId: String,
        blocks: [PromptInputBlock],
        folderId: Int?,
        conversationId: Int?,
        clientMessageId: String?,
        spoken: Bool? = nil
    ) async throws -> Bool {
        let data = try await send("acp_prompt", body: PromptBody(
            connectionId: connectionId,
            blocks: blocks,
            folderId: folderId,
            conversationId: conversationId,
            clientMessageId: clientMessageId,
            spoken: spoken
        ))
        return (try? CodegJSON.decoder.decode(PromptAccepted.self, from: data))?.duplicate ?? false
    }

    /// Cancel the in-flight turn on a connection.
    func cancel(connectionId: String) async throws {
        _ = try await send("acp_cancel", body: ConnectionIdBody(connectionId: connectionId))
    }

    /// Resolve a `permission_request` (or ExitPlanMode) by picking an option. The
    /// agent continues — or stops, for a `reject*` option — and the rest of the
    /// turn streams over the WebSocket.
    func respondPermission(connectionId: String, requestId: String, optionId: String) async throws {
        _ = try await send("acp_respond_permission", body: RespondPermissionBody(
            connectionId: connectionId,
            requestId: requestId,
            optionId: optionId
        ))
    }

    /// Answer an `ask_user_question`. Pass `QuestionAnswer.dismissed` to decline.
    /// The agent resumes streaming once answered.
    func answerQuestion(connectionId: String, questionId: String, answer: QuestionAnswer) async throws {
        _ = try await send("acp_answer_question", body: AnswerQuestionBody(
            connectionId: connectionId,
            questionId: questionId,
            answer: answer
        ))
    }

    /// Resolve Grok's blocked `exit_plan_mode`. The backend broadcasts
    /// `plan_approval_resolved` so every client viewing the conversation clears
    /// its card, then unblocks the parked ext request.
    func answerPlanApproval(connectionId: String, approvalId: String,
                            decision: PlanApprovalDecision, feedback: String?) async throws {
        _ = try await send("acp_answer_plan_approval", body: AnswerPlanApprovalBody(
            connectionId: connectionId,
            approvalId: approvalId,
            answer: PlanApprovalAnswer(decision: decision, feedback: feedback)
        ))
    }

    /// Find a live connection already bound to a conversation, if any. The
    /// server requires `agentType` and uses `sessionId` (the conversation's
    /// `external_id`) to match a connection before the first prompt binds one.
    func findConnection(conversationId: Int, sessionId: String?, agentType: AgentType) async throws -> ConversationConnectionInfo? {
        let data = try await send("acp_find_connection_for_conversation",
                                  body: FindConnectionBody(
                                    conversationId: conversationId,
                                    sessionId: sessionId,
                                    agentType: agentType
                                  ))
        if Self.isJSONNull(data) { return nil }
        do { return try CodegJSON.decoder.decode(ConversationConnectionInfo.self, from: data) }
        catch { throw APIError.decoding(String(describing: error)) }
    }

    /// Enumerate the agent's configurable mode + config options. The server
    /// spawns a throwaway probe agent to answer, so this can be slow (uses the
    /// longer `probeSession` timeout). The returned `current*` values are the
    /// probe's session defaults, not the chat session's live state.
    func describeAgentOptions(agentType: AgentType, workingDir: String?) async throws -> AgentOptionsSnapshot {
        try await postJSON(
            "acp_describe_agent_options",
            DescribeAgentOptionsBody(agentType: agentType, workingDir: workingDir),
            session: Self.probeSession
        )
    }

    /// The AUTHORITATIVE live session state for a conversation (current mode +
    /// config), or nil when no live session is *bound to the conversation* yet.
    /// Used to load the options sheet for display. NOTE: a resumed connection is
    /// only bound to its conversation on the first prompt-link, so before that this
    /// returns nil even if a connection exists — reconcile-after-apply uses the
    /// by-connection variant below instead.
    func sessionSnapshot(conversationId: Int) async throws -> SessionSnapshot? {
        let data = try await send("acp_get_session_snapshot_by_conversation",
                                  body: ConversationSnapshotBody(conversationId: conversationId))
        return try Self.decodeSnapshot(data)
    }

    /// What a session waits for (a permission, a question, a plan), with the
    /// connection that asks, or nil when no agent runs for it: tens of
    /// kilobytes however long the turn is, and only the session's id needed.
    func waitingSnapshot(conversationId: Int) async throws -> LiveSessionSnapshot? {
        try await liveSnapshot("acp_get_session_snapshot_by_conversation",
                               ConversationSnapshotBody(conversationId: conversationId))
    }

    /// The AUTHORITATIVE live session state for a specific connection id, or nil if
    /// the connection is gone. Used to reconcile after an apply against the exact
    /// connection the `set_*` command targeted — works even in the pre-first-prompt
    /// window where the connection isn't bound to a conversation yet.
    func connectionSnapshot(connectionId: String) async throws -> SessionSnapshot? {
        let data = try await send("acp_get_session_snapshot",
                                  body: ConnectionSnapshotBody(connectionId: connectionId))
        return try Self.decodeSnapshot(data)
    }

    /// The live snapshot of one connection (`acp_get_session_snapshot`) without
    /// its running reply, or nil when the connection is gone: whether a turn
    /// runs, the id of its prompt and the messages delivered into it. Confirms
    /// a prompt or a message into the turn whose response never arrived.
    func liveSessionSnapshot(connectionId: String) async throws -> LiveSessionSnapshot? {
        try await liveSnapshot("acp_get_session_snapshot", ConnectionSnapshotBody(connectionId: connectionId))
    }

    private func liveSnapshot<Body: Encodable>(_ path: String, _ body: Body) async throws -> LiveSessionSnapshot? {
        let data = try await send(path, body: body, session: Self.readSession)
        if Self.isJSONNull(data) { return nil }
        do { return try CodegJSON.decoder.decode(LiveSessionSnapshot.self, from: data) }
        catch { throw APIError.decoding(String(describing: error)) }
    }

    private static func decodeSnapshot(_ data: Data) throws -> SessionSnapshot? {
        if isJSONNull(data) { return nil }
        do { return try CodegJSON.decoder.decode(SessionSnapshot.self, from: data) }
        catch { throw APIError.decoding(String(describing: error)) }
    }

    /// Set the active mode on a live chat connection.
    func setMode(connectionId: String, modeId: String) async throws {
        _ = try await send("acp_set_mode", body: SetModeBody(connectionId: connectionId, modeId: modeId))
    }

    /// Set a select config option's value on a live chat connection.
    func setConfigOption(connectionId: String, configId: String, valueId: String) async throws {
        _ = try await send("acp_set_config_option",
                           body: SetConfigOptionBody(connectionId: connectionId, configId: configId, valueId: valueId))
    }

    /// What every live session is blocked on (fork `list_conversation_attention`).
    func listConversationAttention() async throws -> [ConversationAttentionEntry] {
        try await postJSON("list_conversation_attention", EmptyBody(), session: Self.readSession)
    }

    /// Deliver a message into the running turn (fork `submit_session_feedback`).
    /// With native steering the agent reads it at once; otherwise it waits for
    /// the agent's `check_user_feedback`. Throws `APIError.server` with a
    /// "no active turn" message when the turn already ended
    /// (``APIError/isNoActiveTurn``): the caller then sends it as a prompt.
    /// Returns the note the server recorded (its id and whether the agent has
    /// it), or nil when the answer carries none (an older server). `spoken`:
    /// said in Talk, as for ``prompt(connectionId:blocks:folderId:conversationId:clientMessageId:spoken:)``.
    @discardableResult
    func submitSessionFeedback(connectionId: String, text: String,
                               blocks: [PromptInputBlock]?, clientId: String? = nil,
                               spoken: Bool? = nil) async throws -> FeedbackNoteSnapshot? {
        let data = try await send("submit_session_feedback", body: SubmitFeedbackBody(
            connectionId: connectionId,
            text: text,
            blocks: (blocks?.isEmpty ?? true) ? nil : blocks,
            clientId: clientId,
            spoken: spoken
        ), session: Self.steeringSession)
        guard let note = try? CodegJSON.decoder.decode(FeedbackNoteSnapshot.self, from: data), !note.id.isEmpty
        else { return nil }
        return note
    }

    // MARK: - Compose "+" menu sources

    /// Reusable message templates for the "+" menu's Quick Messages list.
    func quickMessages() async throws -> [QuickMessage] {
        try await postJSON("quick_messages_list", EmptyBody())
    }

    /// Experts/skills linked to an agent, for the "+" menu's Expert Skills list.
    ///
    /// There is no server-side "list for one agent" endpoint — web derives this
    /// client-side too (`useEnabledSkillIds`): fetch the global catalog plus the
    /// bulk per-(expert, agent) link-status snapshot, then keep only the entries
    /// linked to THIS agent. (An earlier version of this call posted to a
    /// `experts_list_for_agent` route that was never implemented server-side —
    /// every request 501'd in web/server mode.)
    func experts(agentType: AgentType) async throws -> [ExpertListItem] {
        async let catalog = builtInExperts()
        async let statuses = expertsAllInstallStatuses()
        let linkedIDs = Set(
            try await statuses
                .filter { $0.agentType == agentType && $0.state == .linkedToCodeg }
                .map(\.expertId)
        )
        return try await catalog.filter { linkedIDs.contains($0.id) }
    }

    /// The global built-in expert catalog (`experts_list`). Agent-linked experts
    /// are a subset of this; the web uses these ids as its "known expert" set when
    /// deciding whether to replace an existing expert mention in the draft.
    func builtInExperts() async throws -> [ExpertListItem] {
        try await postJSON("experts_list", EmptyBody())
    }

    /// Bulk (expert, agent) link-status snapshot — the same one call the web
    /// client fans out to office-tools/science and merges (`use-enabled-skill-ids.ts`);
    /// this app only manages built-in experts today, so no merge is needed here.
    func expertsAllInstallStatuses() async throws -> [ExpertInstallStatus] {
        try await postJSON("experts_list_all_install_statuses", EmptyBody())
    }

    // MARK: - Core request plumbing
    //
    // `postJSON` / `send(_:body:)` are `internal` (not `private`) so feature
    // extensions in other files (e.g. `CodegClient+Settings.swift`) can reuse the
    // same `POST /api/<name>` transport. The raw-body `send` stays private.

    func postJSON<Req: Encodable, Res: Decodable>(_ path: String, _ body: Req, session: URLSession? = nil) async throws -> Res {
        let data = try await send(path, body: body, session: session)
        do { return try CodegJSON.decoder.decode(Res.self, from: data) }
        catch { throw APIError.decoding(String(describing: error)) }
    }

    @discardableResult
    func send<Req: Encodable>(_ path: String, body: Req, session: URLSession? = nil) async throws -> Data {
        let encoded: Data
        do { encoded = try CodegJSON.encoder.encode(body) }
        catch { throw APIError.decoding(String(describing: error)) }
        return try await send(path, rawBody: encoded, session: session)
    }

    /// Internal (not private) so feature extensions can send a hand-built JSON
    /// body — used for settings objects that must preserve snake_case keys the
    /// shared encoder/decoder would otherwise mangle (e.g. delegation settings).
    func send(_ path: String, rawBody: Data, session: URLSession? = nil) async throws -> Data {
        let (status, data) = try await exchange(path, rawBody: rawBody, session: session)
        guard (200..<300).contains(status) else { throw Self.refusalError(status: status, body: data) }
        return data
    }

    /// One `POST /api/<path>` and the server's answer as it came: the status
    /// and the body, whatever the status. Throws only when no answer came.
    /// ``send(_:rawBody:session:)`` turns a refusal into an ``APIError``; a
    /// call that needs more of a refusal than that (a move's i18n code, which
    /// a 409 would lose to ``APIError/turnInProgress``) reads the body itself.
    func exchange(_ path: String, rawBody: Data, session: URLSession? = nil) async throws -> (status: Int, body: Data) {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await resolvedSession(session).data(for: apiRequest(path, rawBody: rawBody))
        } catch {
            throw Self.transportError(error)
        }
        return try answer(data, response)
    }

    /// ``exchange(_:rawBody:session:)`` started at once, on the calling thread,
    /// rather than once an awaiting task gets to run: requests started one
    /// after another go out in that order, where two tasks that each
    /// `exchange` start theirs in either order. Await the answer with
    /// ``StartedExchange/response()``; cancelling that wait cancels the request.
    func start(_ path: String, rawBody: Data, session: URLSession? = nil) -> StartedExchange {
        let started = StartedExchange()
        let client = self
        let task = resolvedSession(session).dataTask(with: apiRequest(path, rawBody: rawBody)) { data, response, error in
            if let error {
                started.finish(.failure(Self.transportError(error)))
            } else if let response {
                started.finish(Result { try client.answer(data ?? Data(), response) })
            } else {
                started.finish(.failure(APIError.transport("Malformed response")))
            }
        }
        started.begin(task)
        return started
    }

    /// The session a call goes through. The per-call sessions above are tuned
    /// for a real server; a client made with its own session (the unit tests'
    /// mock server) sends every call through that one.
    private func resolvedSession(_ session: URLSession?) -> URLSession {
        self.session === Self.defaultSession ? (session ?? self.session) : self.session
    }

    private func apiRequest(_ path: String, rawBody: Data) -> URLRequest {
        let url = baseURL.appendingPathComponent("api").appendingPathComponent(path)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = rawBody
        return request
    }

    private static func transportError(_ error: Error) -> APIError {
        APIError.transport((error as? URLError)?.localizedDescription ?? error.localizedDescription)
    }

    /// What came back, as ``exchange(_:rawBody:session:)`` returns it.
    private func answer(_ data: Data, _ response: URLResponse) throws -> (status: Int, body: Data) {
        guard let http = response as? HTTPURLResponse else {
            throw APIError.transport("Malformed response")
        }
        // An answer of any status: the server can be reached.
        ServerReachability.noteAnswer(from: baseURL, token: token)
        return (http.statusCode, data)
    }

    /// The ``APIError`` a refusal stands for: `status` (outside 2xx) and the
    /// server's error body.
    static func refusalError(status: Int, body data: Data) -> APIError {
        if status == 401 { return .unauthorized }
        let parsed = try? CodegJSON.decoder.decode(ServerError.self, from: data)
        // codeg's `pool_exhausted` is a 409 too, but no turn runs: every
        // account of the account pool is at its limit (see `isPoolExhausted`).
        if (status == 409 && parsed?.code != "pool_exhausted") || parsed?.code == "turn_in_progress" {
            return .turnInProgress
        }
        return .server(
            status: status,
            code: parsed?.code,
            message: parsed?.message ?? HTTPURLResponse.localizedString(forStatusCode: status)
        )
    }

    // MARK: - Bare-value helpers

    /// `acp_connect` returns a bare JSON string connection id (server side:
    /// `Ok(Json(connection_id))`). Require exactly that: a non-empty JSON string.
    /// A `null`, object, array, empty body, or a stray proxy/HTML 200 must be
    /// rejected — otherwise we'd attach/prompt against a bogus id like "null" or
    /// "{}" and fail in confusing, harder-to-diagnose ways downstream.
    static func decodeConnectionID(_ data: Data) throws -> String {
        guard let raw = try? CodegJSON.decoder.decode(String.self, from: data) else {
            throw APIError.decoding("acp_connect did not return a connection id string")
        }
        let id = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else {
            throw APIError.decoding("acp_connect returned an empty connection id")
        }
        return id
    }

    static func isJSONNull(_ data: Data) -> Bool {
        let s = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty || s == "null"
    }
}

// MARK: - A request already on its way

/// A request ``CodegClient/start(_:rawBody:session:)`` started.
final class StartedExchange: @unchecked Sendable {
    typealias Answer = (status: Int, body: Data)

    private let lock = NSLock()
    private var task: URLSessionDataTask?
    private var outcome: Result<Answer, Error>?
    private var waiter: CheckedContinuation<Answer, Error>?
    private var cancelled = false

    fileprivate func begin(_ task: URLSessionDataTask) {
        let cancelNow = lock.withLock { () -> Bool in
            self.task = task
            return cancelled
        }
        task.resume()
        if cancelNow { task.cancel() }
    }

    fileprivate func finish(_ result: Result<Answer, Error>) {
        let waiting = lock.withLock { () -> CheckedContinuation<Answer, Error>? in
            guard outcome == nil else { return nil }
            outcome = result
            defer { waiter = nil }
            return waiter
        }
        waiting?.resume(with: result)
    }

    /// The server's answer, whatever its status; throws when none came.
    /// Cancelling the waiting task cancels the request.
    func response() async throws -> Answer {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Answer, Error>) in
                let ready = lock.withLock { () -> Result<Answer, Error>? in
                    if let outcome { return outcome }
                    waiter = continuation
                    return nil
                }
                if let ready { continuation.resume(with: ready) }
            }
        } onCancel: {
            let task = lock.withLock { () -> URLSessionDataTask? in
                cancelled = true
                return self.task
            }
            task?.cancel()
        }
    }

    /// The body of a 2xx answer, or the ``APIError`` a refusal stands for, as
    /// ``CodegClient/send(_:rawBody:session:)`` returns them.
    func body() async throws -> Data {
        let (status, data) = try await response()
        guard (200..<300).contains(status) else { throw CodegClient.refusalError(status: status, body: data) }
        return data
    }
}

// MARK: - Server pulse (folders + conversations)

/// Result of a combined folders + conversations load (the Chats list + Activity
/// "pulse"). A `nil` list means that endpoint failed after retries; the caller
/// keeps its prior value for it, so one endpoint blipping degrades gracefully
/// instead of turning the whole screen red.
struct ServerSnapshotLoad {
    /// What each session is blocked on (`list_conversation_attention`), keyed
    /// by the conversation the list shows (a sub-agent's root). `nil` when the
    /// call failed or the server predates it.
    var attention: [Int: String]? = nil
    /// The full folder set (`list_all_folder_details`) — for by-id lookups (a
    /// conversation's folder name/path, incl. worktree and chat folders).
    let folders: [FolderDetail]?
    /// The workspace-visible folder set (`list_open_folder_details`, open+regular)
    /// — the source for the displayed Folders list / Chats grouping after
    /// ``FolderVisibility`` hides worktree children.
    let openFolders: [FolderDetail]?
    let conversations: [ConversationSummary]?
    /// The desktop folder groups (`list_folder_groups`), read only for their
    /// archive flags. `nil` when the call failed or the server predates groups
    /// — callers keep what they had, so a blip can't unarchive a group's
    /// folders for one refresh.
    var groups: [FolderGroupDetail]? = nil
    /// User-facing message for the first failure, or nil when all succeeded.
    let message: String?
    /// The load was cancelled (view disappeared / a newer fetch superseded it) —
    /// callers leave their state untouched, matching the old `catch CancellationError`.
    let cancelled: Bool
    /// The first failure was the network's: the server couldn't be reached
    /// (as opposed to a server that answered with an error).
    var unreachable = false

    /// At least one endpoint returned data — the screen has something fresh to show.
    var anySucceeded: Bool { folders != nil || openFolders != nil || conversations != nil }
}

extension CodegClient {
    /// Concurrently load folders + conversations, each with its own transient
    /// retry, and report whichever succeeded. Folding the dual fetch here fixes
    /// two amplifiers of the old "network error" banner: the previous
    /// `try await (folders, conversations)` threw on the *first* failure (so one
    /// endpoint failing masked the other's success), and a single momentary blip
    /// surfaced instantly with no retry. Now a lone failure keeps the other half,
    /// and a sub-second hiccup is ridden out invisibly.
    func loadServerSnapshot() async -> ServerSnapshotLoad {
        async let foldersResult = resultOfRetry { try await self.listFolders() }
        async let openFoldersResult = resultOfRetry { try await self.listOpenFolders() }
        async let conversationsResult = resultOfRetry { try await self.listConversations() }
        async let attentionResult = try? await self.listConversationAttention()
        async let groupsResult = try? await self.listFolderGroups()
        let folders = await foldersResult
        let openFolders = await openFoldersResult
        let conversations = await conversationsResult
        let attention = await attentionResult
        let groups = await groupsResult

        // All fail with a cancellation when the awaiting task is torn down — report
        // it so callers don't clobber on-screen state with an empty/error result.
        if Task.isCancelled {
            return ServerSnapshotLoad(folders: nil, openFolders: nil, conversations: nil, message: nil, cancelled: true)
        }

        let firstError = folders.failureError ?? openFolders.failureError ?? conversations.failureError
        let message = firstError.map { ($0 as? LocalizedError)?.errorDescription ?? $0.localizedDescription }
        var unreachable = false
        if case .transport? = firstError as? APIError { unreachable = true }
        return ServerSnapshotLoad(
            attention: attention.map(ConversationAttentionEntry.byConversation),
            folders: try? folders.get(),
            openFolders: try? openFolders.get(),
            conversations: try? conversations.get(),
            groups: groups,
            message: message,
            cancelled: false,
            unreachable: unreachable
        )
    }

    /// Run one read through `withNetworkRetry`, capturing the outcome as a `Result`
    /// so a single endpoint's failure can't abort its sibling (each `async let`
    /// resolves independently).
    private func resultOfRetry<T>(_ operation: () async throws -> T) async -> Result<T, Error> {
        do { return .success(try await withNetworkRetry(operation)) }
        catch { return .failure(error) }
    }
}

private extension Result {
    /// The wrapped error if this is a `.failure`, else nil — for "first failure" picking.
    var failureError: Failure? {
        if case .failure(let error) = self { return error }
        return nil
    }
}
