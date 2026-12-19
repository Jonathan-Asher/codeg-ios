import Foundation

/// Status of a live ACP connection (Rust `ConnectionStatus`).
enum ConnectionStatus: String, Codable, Hashable, Sendable {
    case connecting
    case connected
    case prompting
    case disconnected
    case error

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = ConnectionStatus(rawValue: raw) ?? .error
    }
}

/// A block of a user's submitted prompt as echoed on the connection stream
/// (Rust `UserMessageBlock`).
enum UserMessageBlock: Hashable, Sendable, Decodable {
    case text(String)
    case image(ImageData)
    case unknown

    private enum CodingKeys: String, CodingKey { case type, text, data, mimeType }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .type) {
        case "text":
            self = .text(try c.decodeIfPresent(String.self, forKey: .text) ?? "")
        case "image":
            self = .image(ImageData(
                data: try c.decodeIfPresent(String.self, forKey: .data) ?? "",
                mimeType: try c.decodeIfPresent(String.self, forKey: .mimeType) ?? "image/png",
                uri: nil
            ))
        default:
            self = .unknown
        }
    }
}

/// A backend→client ACP event (Rust `AcpEvent`, internally tagged `type`).
/// Decode-only. Unknown event types decode to `.unknown` so a new server event
/// never breaks the stream.
enum AcpEvent: Hashable, Sendable, Decodable {
    /// Text of the reply. `parentToolUseId` is set when a sub-agent wrote it
    /// (`_meta.claudeCode.parentToolUseId`); nil is the main thread.
    case contentDelta(text: String, parentToolUseId: String? = nil)
    case thinking(text: String)
    /// `images`: pictures the tool returned (a Read of a PNG); nil when the
    /// event carries none, which keeps what an earlier event showed.
    case toolCall(id: String, title: String, kind: String, status: String, content: String?, rawInput: String?, rawOutput: String?, meta: AnyJSON?, images: [ImageData]?)
    case toolCallUpdate(id: String, title: String?, status: String?, content: String?, rawInput: String?, rawOutput: String?, append: Bool, meta: AnyJSON?, images: [ImageData]?)
    case turnComplete(stopReason: String)
    case sessionStarted(sessionId: String)
    case conversationLinked(conversationId: Int, folderId: Int)
    case conversationStatusChanged(conversationId: Int, status: ConversationStatus)
    case statusChanged(status: ConnectionStatus)
    case usageUpdate(used: UInt64, size: UInt64)
    case userMessage(messageId: String, blocks: [UserMessageBlock])
    case userPromptSent(textPreview: String)
    case error(message: String, code: String?)
    /// Agent asks the user to approve a tool call before it runs. Also carries
    /// ExitPlanMode — the proposed plan rides inside `toolCall`. Resolve via
    /// `acp_respond_permission` with the chosen `option_id`.
    case permissionRequest(requestId: String, toolCall: AnyJSON, options: [PermissionOption])
    /// A pending permission was resolved (by this or another client) — clear the card.
    case permissionResolved(requestId: String)
    /// Agent asks one or more multiple-choice questions (`ask_user_question`).
    /// Resolve via `acp_answer_question`.
    case questionRequest(questionId: String, questions: [QuestionSpec])
    /// A pending question was resolved — clear the card.
    case questionResolved(questionId: String)
    /// Grok's native `exit_plan_mode`: the agent finished planning and is BLOCKED
    /// on the user's approval before it leaves plan mode and starts implementing.
    /// Resolve via `acp_answer_plan_approval`; also carried on the session
    /// snapshot so a mid-turn attach recovers it.
    case planApprovalRequest(approvalId: String, toolCallId: String, planMarkdown: String)
    /// A pending plan approval was answered (from any client) or canceled — clear
    /// the card. Idempotent on apply.
    case planApprovalResolved(approvalId: String)
    /// The agent's live plan / TODO list (display only; does not block the turn).
    case planUpdate(entries: [PlanEntry])
    /// Progress of opening the session (`queued`, `starting`, `resuming`,
    /// `loading`, `creating`, `configuring`, `ready`, `failed`).
    /// `poolResumesAt` rides with `pool_wait`: when the account pool's first
    /// held-back account frees up, if the pool knows.
    case attachProgress(phase: String, elapsedMs: Int, poolResumesAt: Date? = nil)
    /// The prompting turn is held open only for background work: the agent
    /// answered and is idle. `nativeSteering` says a message can be delivered
    /// into the held turn right away (`_session/steering`).
    case awaitingBackground(awaiting: Bool, nativeSteering: Bool)
    /// Background tasks (async sub-agents, background shells) still running,
    /// from the transcript watcher, and the turns written outside a turn
    /// since the last event (`turns`, upserted by id: a still-growing turn
    /// comes again, whole, on every update).
    case backgroundActivity(outstanding: Int, turns: [MessageTurn] = [])
    /// A message was recorded for the running turn: delivered into it (native
    /// steering, where the agent has it at once) or waiting for the agent's
    /// `check_user_feedback`. Broadcast to every client of the connection.
    case feedbackSubmitted(FeedbackNoteSnapshot)
    /// The agent read one or more feedback notes.
    case feedbackConsumed(ids: [String])
    /// The session's mode changed: the agent left plan mode on its own, or a
    /// client (this one, the desktop) set it. Also mid-turn.
    case modeChanged(modeId: String)
    /// The agent's mode list (and current mode), on connect or when it changes.
    case sessionModes(SessionModeState)
    /// The agent's whole config option list with current values (model,
    /// effort, Claude's mode, …), on connect and after every change.
    case sessionConfigOptions([SessionConfigOption])
    /// The agent settled a `set_config_option` on another value than the one
    /// asked for (labels for the message, `actualValue` the raw id).
    case configOptionRejected(configId: String, optionName: String, requested: String, actual: String, actualValue: String)
    /// Whether the agent can fork its session (`session/fork`), once it has
    /// started, whether its adapter forks while a turn runs
    /// (`while_running`), and whether it forks exactly at a named reply or
    /// refuses (`strict_point`, what editing a message needs; pi-acp says so
    /// from 0.0.34-steering.3). Both nil from a server that doesn't say.
    case forkSupported(Bool, whileRunning: Bool? = nil, strictPoint: Bool? = nil)
    /// The agent couldn't load the session (`session/load` failed in a way
    /// codeg doesn't paper over): `code` is `resource_not_found` (the agent
    /// has no record of it), `session_unavailable` (the session or its
    /// process is gone), `session_archived` or `session_busy`. The
    /// connection's status goes to `error` next.
    case sessionLoadFailed(sessionId: String, message: String, code: String)
    /// The newest card of a Pi sub-agent run or background job (fork.234,
    /// `acp::pi_meta`): `meta` is the call's whole `meta` in the shape the
    /// history parser writes (`codeg.subagentRun` / `codeg.backgroundJob`) and
    /// replaces the previous one. The call may sit in an earlier turn or in
    /// history, so it is looked up by id wherever it is drawn
    /// (``LiveToolCards``).
    case toolCard(toolCallId: String, meta: AnyJSON)
    /// The codeg extensions the agent's adapter offers, once at initialize
    /// and only from an adapter that offers one: `/btw` side questions
    /// (``SideQuestionModel``) and prompt suggestions.
    case codegExtensions(sideQuestion: Bool, promptSuggestions: Bool)
    case unknown(type: String)

    private enum CodingKeys: String, CodingKey {
        case type, text, title, kind, status, content, meta
        case toolCallId, rawInput, rawOutput, rawOutputAppend
        case stopReason, sessionId, conversationId, folderId
        case used, size, messageId, blocks, message, code, textPreview
        case requestId, toolCall, options, questionId, questions, entries
        case approvalId, planMarkdown
        case phase, elapsedMs, poolResumesAt, awaiting, nativeSteering, outstanding, item, ids
        case images
        case modeId, modes, configOptions, configId, optionName, requested, actual, actualValue
        case supported, whileRunning, strictPoint
        case parentToolUseId, turns
        case sideQuestion, promptSuggestions
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let type = try c.decode(String.self, forKey: .type)
        switch type {
        case "content_delta":
            self = .contentDelta(
                text: try c.decodeIfPresent(String.self, forKey: .text) ?? "",
                parentToolUseId: (try? c.decodeIfPresent(String.self, forKey: .parentToolUseId)) ?? nil
            )
        case "thinking":
            self = .thinking(text: try c.decodeIfPresent(String.self, forKey: .text) ?? "")
        case "tool_call":
            self = .toolCall(
                id: try c.decodeIfPresent(String.self, forKey: .toolCallId) ?? "",
                title: try c.decodeIfPresent(String.self, forKey: .title) ?? "",
                kind: try c.decodeIfPresent(String.self, forKey: .kind) ?? "",
                status: try c.decodeIfPresent(String.self, forKey: .status) ?? "",
                content: try c.decodeIfPresent(String.self, forKey: .content),
                rawInput: try c.decodeIfPresent(String.self, forKey: .rawInput),
                rawOutput: try c.decodeIfPresent(String.self, forKey: .rawOutput),
                meta: try c.decodeIfPresent(AnyJSON.self, forKey: .meta),
                images: Self.images(c)
            )
        case "tool_call_update":
            self = .toolCallUpdate(
                id: try c.decodeIfPresent(String.self, forKey: .toolCallId) ?? "",
                title: try c.decodeIfPresent(String.self, forKey: .title),
                status: try c.decodeIfPresent(String.self, forKey: .status),
                content: try c.decodeIfPresent(String.self, forKey: .content),
                // Some hosts deliver the arguments on a later update rather than the
                // initial tool_call (or only ever send updates). Capture it so live
                // companion classification (which keys off the input shape) works.
                rawInput: try c.decodeIfPresent(String.self, forKey: .rawInput),
                rawOutput: try c.decodeIfPresent(String.self, forKey: .rawOutput),
                append: try c.decodeIfPresent(Bool.self, forKey: .rawOutputAppend) ?? false,
                // The delegate lifecycle patches `meta["codeg.delegation"]` to the
                // terminal status on an update so the live card stops reading "running".
                meta: try c.decodeIfPresent(AnyJSON.self, forKey: .meta),
                images: Self.images(c)
            )
        case "turn_complete":
            self = .turnComplete(stopReason: try c.decodeIfPresent(String.self, forKey: .stopReason) ?? "end_turn")
        case "session_started":
            self = .sessionStarted(sessionId: try c.decodeIfPresent(String.self, forKey: .sessionId) ?? "")
        case "conversation_linked":
            self = .conversationLinked(
                conversationId: try c.decodeIfPresent(Int.self, forKey: .conversationId) ?? 0,
                folderId: try c.decodeIfPresent(Int.self, forKey: .folderId) ?? 0
            )
        case "conversation_status_changed":
            self = .conversationStatusChanged(
                conversationId: try c.decodeIfPresent(Int.self, forKey: .conversationId) ?? 0,
                status: try c.decodeIfPresent(ConversationStatus.self, forKey: .status) ?? .other
            )
        case "status_changed":
            self = .statusChanged(status: try c.decodeIfPresent(ConnectionStatus.self, forKey: .status) ?? .error)
        case "usage_update":
            self = .usageUpdate(
                used: try c.decodeIfPresent(UInt64.self, forKey: .used) ?? 0,
                size: try c.decodeIfPresent(UInt64.self, forKey: .size) ?? 0
            )
        case "user_message":
            self = .userMessage(
                messageId: try c.decodeIfPresent(String.self, forKey: .messageId) ?? "",
                blocks: try c.decodeIfPresent([UserMessageBlock].self, forKey: .blocks) ?? []
            )
        case "user_prompt_sent":
            self = .userPromptSent(textPreview: try c.decodeIfPresent(String.self, forKey: .textPreview) ?? "")
        case "error":
            self = .error(
                message: try c.decodeIfPresent(String.self, forKey: .message) ?? "Unknown error",
                code: try c.decodeIfPresent(String.self, forKey: .code)
            )
        case "permission_request":
            self = .permissionRequest(
                requestId: try c.decodeIfPresent(String.self, forKey: .requestId) ?? "",
                toolCall: try c.decodeIfPresent(AnyJSON.self, forKey: .toolCall) ?? .null,
                options: try c.decodeIfPresent([PermissionOption].self, forKey: .options) ?? []
            )
        case "permission_resolved":
            self = .permissionResolved(requestId: try c.decodeIfPresent(String.self, forKey: .requestId) ?? "")
        case "question_request":
            self = .questionRequest(
                questionId: try c.decodeIfPresent(String.self, forKey: .questionId) ?? "",
                questions: try c.decodeIfPresent([QuestionSpec].self, forKey: .questions) ?? []
            )
        case "question_resolved":
            self = .questionResolved(questionId: try c.decodeIfPresent(String.self, forKey: .questionId) ?? "")
        case "plan_approval_request":
            self = .planApprovalRequest(
                approvalId: try c.decodeIfPresent(String.self, forKey: .approvalId) ?? "",
                toolCallId: try c.decodeIfPresent(String.self, forKey: .toolCallId) ?? "",
                // An empty/missing plan still opens the approval surface (Grok's
                // plan-mode doc allows it) — the card shows an empty-state notice.
                planMarkdown: try c.decodeIfPresent(String.self, forKey: .planMarkdown) ?? ""
            )
        case "plan_approval_resolved":
            self = .planApprovalResolved(approvalId: try c.decodeIfPresent(String.self, forKey: .approvalId) ?? "")
        case "plan_update":
            self = .planUpdate(entries: try c.decodeIfPresent([PlanEntry].self, forKey: .entries) ?? [])
        case "attach_progress":
            self = .attachProgress(
                phase: (try? c.decodeIfPresent(String.self, forKey: .phase)) ?? "starting",
                elapsedMs: (try? c.decodeIfPresent(Int.self, forKey: .elapsedMs)) ?? 0,
                poolResumesAt: ((try? c.decodeIfPresent(Int64.self, forKey: .poolResumesAt)) ?? nil)
                    .map { Date(timeIntervalSince1970: TimeInterval($0)) }
            )
        case "awaiting_background":
            self = .awaitingBackground(
                awaiting: (try? c.decodeIfPresent(Bool.self, forKey: .awaiting)) ?? false,
                nativeSteering: (try? c.decodeIfPresent(Bool.self, forKey: .nativeSteering)) ?? false
            )
        case "background_activity":
            self = .backgroundActivity(
                outstanding: (try? c.decodeIfPresent(Int.self, forKey: .outstanding)) ?? 0,
                turns: Self.turns(c)
            )
        case "feedback_submitted":
            if let item = (try? c.decodeIfPresent(FeedbackNoteSnapshot.self, forKey: .item)) ?? nil {
                self = .feedbackSubmitted(item)
            } else {
                self = .unknown(type: type)
            }
        case "feedback_consumed":
            self = .feedbackConsumed(ids: (try? c.decodeIfPresent([String].self, forKey: .ids)) ?? [])
        case "mode_changed":
            self = .modeChanged(modeId: (try? c.decodeIfPresent(String.self, forKey: .modeId)) ?? "")
        case "session_modes":
            // A shape surprise must not cost the stream its frame: read as unknown.
            if let modes = (try? c.decodeIfPresent(SessionModeState.self, forKey: .modes)) ?? nil {
                self = .sessionModes(modes)
            } else {
                self = .unknown(type: type)
            }
        case "session_config_options":
            if let options = (try? c.decodeIfPresent([SessionConfigOption].self, forKey: .configOptions)) ?? nil {
                self = .sessionConfigOptions(options)
            } else {
                self = .unknown(type: type)
            }
        case "config_option_rejected":
            self = .configOptionRejected(
                configId: (try? c.decodeIfPresent(String.self, forKey: .configId)) ?? "",
                optionName: (try? c.decodeIfPresent(String.self, forKey: .optionName)) ?? "",
                requested: (try? c.decodeIfPresent(String.self, forKey: .requested)) ?? "",
                actual: (try? c.decodeIfPresent(String.self, forKey: .actual)) ?? "",
                actualValue: (try? c.decodeIfPresent(String.self, forKey: .actualValue)) ?? ""
            )
        case "fork_supported":
            if let supported = (try? c.decodeIfPresent(Bool.self, forKey: .supported)) ?? nil {
                self = .forkSupported(
                    supported, whileRunning: (try? c.decodeIfPresent(Bool.self, forKey: .whileRunning)) ?? nil,
                    strictPoint: (try? c.decodeIfPresent(Bool.self, forKey: .strictPoint)) ?? nil)
            } else {
                self = .unknown(type: type)
            }
        case "session_load_failed":
            self = .sessionLoadFailed(
                sessionId: ((try? c.decodeIfPresent(String.self, forKey: .sessionId)) ?? nil) ?? "",
                message: ((try? c.decodeIfPresent(String.self, forKey: .message)) ?? nil) ?? "",
                code: ((try? c.decodeIfPresent(String.self, forKey: .code)) ?? nil) ?? ""
            )
        case "codeg_extensions":
            self = .codegExtensions(
                sideQuestion: (try? c.decodeIfPresent(Bool.self, forKey: .sideQuestion)) ?? false,
                promptSuggestions: (try? c.decodeIfPresent(Bool.self, forKey: .promptSuggestions)) ?? false
            )
        case "tool_card":
            // A card this build can't read is no card, not a broken stream.
            if let id = (try? c.decodeIfPresent(String.self, forKey: .toolCallId)) ?? nil, !id.isEmpty,
               let meta = (try? c.decodeIfPresent(AnyJSON.self, forKey: .meta)) ?? nil, meta.object != nil {
                self = .toolCard(toolCallId: id, meta: meta)
            } else {
                self = .unknown(type: type)
            }
        default:
            self = .unknown(type: type)
        }
    }

    /// A tool event's images; nil when it carries none.
    private static func images(_ c: KeyedDecodingContainer<CodingKeys>) -> [ImageData]? {
        let images = ImageData.lenientList(c, forKey: .images)
        return images.isEmpty ? nil : images
    }

    /// A `background_activity` event's turns, skipping any that don't decode:
    /// one malformed turn must not cost the others (or the event its count).
    private static func turns(_ c: KeyedDecodingContainer<CodingKeys>) -> [MessageTurn] {
        guard c.contains(.turns), (try? c.decodeNil(forKey: .turns)) == false,
              var list = try? c.nestedUnkeyedContainer(forKey: .turns) else { return [] }
        var out: [MessageTurn] = []
        while !list.isAtEnd {
            if let turn = try? list.decode(MessageTurn.self) {
                out.append(turn)
            } else if (try? list.decode(SkippedEventElement.self)) == nil {
                break
            }
        }
        return out
    }
}

/// Always decodes, so a list element that failed to decode is stepped over
/// rather than retried.
private struct SkippedEventElement: Decodable {
    init(from decoder: Decoder) {}
}

/// The flat ACP event envelope (Rust `EventEnvelope`): `{seq, connection_id,
/// type, ...payload}` — the payload is flattened, so we decode `seq` +
/// `connectionId` and then the event from the same container.
struct EventEnvelope: Sendable, Decodable {
    let seq: UInt64
    let connectionId: String
    let event: AcpEvent

    private enum CodingKeys: String, CodingKey { case seq, connectionId }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        seq = try c.decodeIfPresent(UInt64.self, forKey: .seq) ?? 0
        connectionId = try c.decodeIfPresent(String.self, forKey: .connectionId) ?? ""
        event = try AcpEvent(from: decoder)
    }
}

/// Projection of the live session snapshot delivered on attach (Rust
/// `LiveSessionSnapshot`). The scalar fields drive the send path; the
/// reconstruction fields (`liveMessage` / `activeToolCalls` / `pendingPermission`
/// / `pendingQuestion`) let `reattachIfLive()` rebuild an in-flight turn — and any
/// pending interactive card — when opening a session whose turn is still running.
///
/// All reconstruction fields decode with `try?`: a shape surprise yields `nil`
/// rather than failing the whole snapshot decode (the send path depends on this
/// decode succeeding on every `.snapshot` frame).
struct LiveSessionSnapshot: Sendable, Decodable {
    let connectionId: String?
    let conversationId: Int?
    let folderId: Int?
    let status: ConnectionStatus?
    let externalId: String?
    let eventSeq: UInt64?
    let liveMessage: LiveMessageSnapshot?
    let activeToolCalls: [ToolCallStateSnapshot]?
    let pendingPermission: PendingPermissionSnapshot?
    let pendingQuestion: PendingQuestionSnapshot?
    let pendingPlanApproval: PendingPlanApprovalSnapshot?
    /// The prompting turn is held open only for background work (fork).
    let awaitingBackground: Bool
    /// Launched-but-unresolved background tasks (fork). 0 = none or unknown.
    let backgroundOutstanding: Int
    /// Messages can be delivered into the running turn through the native
    /// `_session/steering` channel (fork). Absent means false.
    let nativeSteeringAvailable: Bool
    /// The id of the prompt the turn in flight answers
    /// (`pending_user_message.message_id`): the client message id of the send
    /// that started it. Set when the agent takes the prompt, cleared when the
    /// turn ends.
    let pendingUserMessageId: String?
    /// Messages delivered into the running turn (fork `feedback`), cleared by
    /// the next turn's prompt.
    let feedback: [FeedbackNoteSnapshot]
    /// The connection's mode list and current mode, and its config options
    /// with their current values: what the options sheet shows, current as of
    /// this snapshot.
    let modes: SessionModeState?
    let currentMode: String?
    let configOptions: [SessionConfigOption]?
    /// The agent can fork its session (`fork_supported`, from its
    /// `session/fork` capability). nil from a server that doesn't say.
    let forkSupported: Bool?
    /// The agent's adapter forks from a separate process while a turn runs
    /// (`fork_while_running`: Claude Code, and pi-acp from 0.0.34-steering.3).
    /// nil from a server that doesn't say.
    let forkWhileRunning: Bool?
    /// The agent's adapter forks exactly at a named reply or refuses
    /// (`fork_strict_point`): the gate for editing a message. nil from a
    /// server that doesn't say.
    let forkStrictPoint: Bool?
    /// How the connection's last turn ended (`last_stop_reason`: ACP's stop
    /// reason, `end_turn`, `max_tokens`, …). Set when a turn completes and
    /// cleared when the next prompt starts; nil from an older server.
    let lastStopReason: String?
    /// The latest card of each Pi sub-agent run and background job, by the
    /// call that started it (`tool_cards`, fork.234): drawn wherever the call
    /// sits, live or in history (``LiveToolCards``). Empty from an older
    /// server, and while nothing was launched.
    let toolCards: [ToolCardSnapshot]
    /// The agent's adapter answers `/btw` side questions
    /// (`side_question_supported`, from its `codeg_extensions`). The server
    /// leaves it out when false, and an older server never sends it.
    let sideQuestionSupported: Bool

    private enum CodingKeys: String, CodingKey {
        case connectionId, conversationId, folderId, status, externalId, eventSeq
        case liveMessage, activeToolCalls, pendingPermission, pendingQuestion, pendingPlanApproval
        case awaitingBackground, backgroundOutstanding, nativeSteeringAvailable
        case pendingUserMessage, feedback
        case modes, currentMode, configOptions
        case forkSupported, forkWhileRunning, forkStrictPoint
        case lastStopReason
        case toolCards
        case sideQuestionSupported
    }

    private struct PendingUserMessageRef: Decodable {
        let messageId: String?
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        connectionId = try c.decodeIfPresent(String.self, forKey: .connectionId)
        conversationId = try c.decodeIfPresent(Int.self, forKey: .conversationId)
        folderId = try c.decodeIfPresent(Int.self, forKey: .folderId)
        status = try? c.decodeIfPresent(ConnectionStatus.self, forKey: .status)
        externalId = try c.decodeIfPresent(String.self, forKey: .externalId)
        eventSeq = try c.decodeIfPresent(UInt64.self, forKey: .eventSeq)
        liveMessage = (try? c.decodeIfPresent(LiveMessageSnapshot.self, forKey: .liveMessage)) ?? nil
        activeToolCalls = (try? c.decodeIfPresent([ToolCallStateSnapshot].self, forKey: .activeToolCalls)) ?? nil
        pendingPermission = (try? c.decodeIfPresent(PendingPermissionSnapshot.self, forKey: .pendingPermission)) ?? nil
        pendingQuestion = (try? c.decodeIfPresent(PendingQuestionSnapshot.self, forKey: .pendingQuestion)) ?? nil
        pendingPlanApproval = (try? c.decodeIfPresent(PendingPlanApprovalSnapshot.self, forKey: .pendingPlanApproval)) ?? nil
        awaitingBackground = (try? c.decodeIfPresent(Bool.self, forKey: .awaitingBackground)) ?? false
        backgroundOutstanding = (try? c.decodeIfPresent(Int.self, forKey: .backgroundOutstanding)) ?? 0
        nativeSteeringAvailable = (try? c.decodeIfPresent(Bool.self, forKey: .nativeSteeringAvailable)) ?? false
        pendingUserMessageId = ((try? c.decodeIfPresent(PendingUserMessageRef.self, forKey: .pendingUserMessage)) ?? nil)?
            .messageId
        feedback = ((try? c.decodeIfPresent([FeedbackNoteSnapshot].self, forKey: .feedback)) ?? nil) ?? []
        modes = (try? c.decodeIfPresent(SessionModeState.self, forKey: .modes)) ?? nil
        currentMode = (try? c.decodeIfPresent(String.self, forKey: .currentMode)) ?? nil
        configOptions = (try? c.decodeIfPresent([SessionConfigOption].self, forKey: .configOptions)) ?? nil
        forkSupported = (try? c.decodeIfPresent(Bool.self, forKey: .forkSupported)) ?? nil
        forkWhileRunning = (try? c.decodeIfPresent(Bool.self, forKey: .forkWhileRunning)) ?? nil
        forkStrictPoint = (try? c.decodeIfPresent(Bool.self, forKey: .forkStrictPoint)) ?? nil
        lastStopReason = (try? c.decodeIfPresent(String.self, forKey: .lastStopReason)) ?? nil
        toolCards = ToolCardSnapshot.lenientList(c, forKey: .toolCards)
        sideQuestionSupported = (try? c.decodeIfPresent(Bool.self, forKey: .sideQuestionSupported)) ?? false
    }
}

/// One message sent into the running turn (Rust `FeedbackItem`), as the
/// `feedback_submitted` event, the `submit_session_feedback` response and the
/// snapshot's `feedback` carry it.
struct FeedbackNoteSnapshot: Sendable, Decodable, Hashable {
    /// `FeedbackStatus`.
    enum Status: Hashable, Sendable {
        /// The agent has it: pushed into the turn over native steering (such a
        /// note is delivered from the start), or read through the pull tool.
        case delivered
        /// Waiting for the agent's `check_user_feedback` (the pull channel).
        case pending
        /// No status, or one this build doesn't know.
        case unknown
    }

    let id: String
    let text: String
    let status: Status
    /// When the server recorded it, in epoch milliseconds: before the agent
    /// took it (`created_at`).
    let createdAtMillis: Int64?
    /// What was sent when it was more than text (pictures); empty otherwise.
    let blocks: [UserMessageBlock]
    /// Said in Talk rather than typed (`spoken`); false from an older server.
    let spoken: Bool

    init(id: String, text: String, status: Status = .delivered, createdAtMillis: Int64? = nil,
         blocks: [UserMessageBlock] = [], spoken: Bool = false) {
        self.id = id
        self.text = text
        self.status = status
        self.createdAtMillis = createdAtMillis
        self.blocks = blocks
        self.spoken = spoken
    }

    private enum CodingKeys: String, CodingKey { case id, text, status, createdAt, blocks, spoken }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? ""
        text = (try? c.decodeIfPresent(String.self, forKey: .text)) ?? ""
        switch (try? c.decodeIfPresent(String.self, forKey: .status)) ?? nil {
        case "delivered": status = .delivered
        case "pending": status = .pending
        default: status = .unknown
        }
        // Read the text: the shared date decoder drops 6-digit fractions.
        createdAtMillis = ((try? c.decodeIfPresent(String.self, forKey: .createdAt)) ?? nil).flatMap(TranscriptTime.millis)
        blocks = ((try? c.decodeIfPresent([UserMessageBlock].self, forKey: .blocks)) ?? nil) ?? []
        spoken = ((try? c.decodeIfPresent(Bool.self, forKey: .spoken)) ?? nil) ?? false
    }

    /// When it was recorded, if the server said.
    var createdAt: Date? {
        createdAtMillis.map { Date(timeIntervalSince1970: TimeInterval($0) / 1000) }
    }

    /// The message as the conversation shows it: what was sent when the note
    /// carries it (text and pictures; `text` is then only its display form,
    /// which words the pictures), else its text.
    var displayBlocks: [ContentBlock] {
        var out: [ContentBlock] = []
        for block in blocks {
            switch block {
            case .text(let t): if !t.isEmpty { out.append(.text(t)) }
            case .image(let image): out.append(.image(image))
            case .unknown: break
            }
        }
        return out.isEmpty ? [.text(text)] : out
    }
}

/// In-flight assistant message carried by a snapshot (Rust `LiveMessage`).
struct LiveMessageSnapshot: Sendable, Decodable {
    let content: [LiveContentBlockSnapshot]

    private enum CodingKeys: String, CodingKey { case content }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        content = try c.decodeIfPresent([LiveContentBlockSnapshot].self, forKey: .content) ?? []
    }
}

/// One ordered block of the in-flight message (Rust `LiveContentBlock`,
/// `kind`-tagged). `toolCallRef` points into `activeToolCalls` by id.
enum LiveContentBlockSnapshot: Sendable, Decodable {
    /// `parentToolUseId`: a sub-agent wrote it (see ``AcpEvent/contentDelta(text:parentToolUseId:)``).
    case text(String, parentToolUseId: String? = nil)
    case thinking(String)
    case toolCallRef(toolCallId: String)
    case plan(entries: AnyJSON)
    case unknown

    private enum CodingKeys: String, CodingKey { case kind, text, toolCallId, entries, parentToolUseId }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decodeIfPresent(String.self, forKey: .kind) ?? "" {
        case "text":
            self = .text(try c.decodeIfPresent(String.self, forKey: .text) ?? "",
                         parentToolUseId: (try? c.decodeIfPresent(String.self, forKey: .parentToolUseId)) ?? nil)
        case "thinking": self = .thinking(try c.decodeIfPresent(String.self, forKey: .text) ?? "")
        case "tool_call_ref": self = .toolCallRef(toolCallId: try c.decodeIfPresent(String.self, forKey: .toolCallId) ?? "")
        case "plan": self = .plan(entries: try c.decodeIfPresent(AnyJSON.self, forKey: .entries) ?? .null)
        default: self = .unknown
        }
    }
}

/// One active tool call carried by a snapshot (Rust `ToolCallState`). `kind` /
/// `status` are bare strings; `input` / `output` are freeform JSON (`output` is
/// `{kind,...}`-tagged — text/error/json).
struct ToolCallStateSnapshot: Sendable, Decodable {
    let id: String
    let kind: String
    let label: String
    let status: String
    let input: AnyJSON?
    let output: AnyJSON?
    let content: String?
    let meta: AnyJSON?
    /// Pictures the call returned, so a reattach shows them like the stream did.
    let images: [ImageData]

    private enum CodingKeys: String, CodingKey { case id, kind, label, status, input, output, content, meta, images }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? ""
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
        status = try c.decodeIfPresent(String.self, forKey: .status) ?? ""
        input = try c.decodeIfPresent(AnyJSON.self, forKey: .input)
        output = try c.decodeIfPresent(AnyJSON.self, forKey: .output)
        content = try c.decodeIfPresent(String.self, forKey: .content)
        meta = try c.decodeIfPresent(AnyJSON.self, forKey: .meta)
        images = ImageData.lenientList(c, forKey: .images)
    }

    /// Flatten the `{kind,...}`-tagged output into plain text for the live card.
    var outputText: String {
        guard let o = output?.object else { return output?.string ?? "" }
        switch o["kind"]?.string {
        case "text": return o["content"]?.string ?? ""
        case "error": return o["message"]?.string ?? ""
        case "json": return o["value"].map { $0.prettyPrinted } ?? ""
        default: return ""
        }
    }

    /// The agent's argument JSON as a preview string (matches the event path's
    /// `raw_input`, which already arrives as a string).
    var inputPreview: String? {
        guard let input, !input.isNull else { return nil }
        if case .string(let s) = input { return s }
        return input.prettyPrinted
    }
}

/// Pending permission carried by a snapshot (Rust `PendingPermissionState`).
struct PendingPermissionSnapshot: Sendable, Decodable {
    let requestId: String
    let toolCall: AnyJSON
    let options: [PermissionOption]

    private enum CodingKeys: String, CodingKey { case requestId, toolCall, options }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        requestId = try c.decodeIfPresent(String.self, forKey: .requestId) ?? ""
        toolCall = try c.decodeIfPresent(AnyJSON.self, forKey: .toolCall) ?? .null
        options = try c.decodeIfPresent([PermissionOption].self, forKey: .options) ?? []
    }
}

/// Pending question carried by a snapshot (Rust `PendingQuestionState`).
struct PendingQuestionSnapshot: Sendable, Decodable {
    let questionId: String
    let questions: [QuestionSpec]

    private enum CodingKeys: String, CodingKey { case questionId, questions }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        questionId = try c.decodeIfPresent(String.self, forKey: .questionId) ?? ""
        questions = try c.decodeIfPresent([QuestionSpec].self, forKey: .questions) ?? []
    }
}

/// Pending Grok plan approval carried by a snapshot (Rust
/// `PendingPlanApprovalState`), so a client attaching mid-turn recovers the
/// blocked `exit_plan_mode` card instead of watching the turn spin.
struct PendingPlanApprovalSnapshot: Sendable, Decodable {
    let approvalId: String
    let toolCallId: String
    let planMarkdown: String

    private enum CodingKeys: String, CodingKey { case approvalId, toolCallId, planMarkdown }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        approvalId = try c.decodeIfPresent(String.self, forKey: .approvalId) ?? ""
        toolCallId = try c.decodeIfPresent(String.self, forKey: .toolCallId) ?? ""
        planMarkdown = try c.decodeIfPresent(String.self, forKey: .planMarkdown) ?? ""
    }
}

/// A registered agent on a server (Rust `AcpAgentInfo`). The structured per-type
/// config detail round-trips most of these: `env` + `modelProviderId` via
/// `acp_update_agent_env`, and the native config files (`configJson` and the
/// per-agent `*AuthJson` / `codexConfigToml` / `hermesConfigYaml`) via
/// `acp_update_agent_config` / `acp_update_hermes_config`. Every config field is
/// optional (`decodeIfPresent`) so a partial payload — or an older server that
/// omits some — can't fail the whole list decode.
///
/// SECURITY: unlike `ModelProviderInfo` (which masks `api_key`), the agent
/// endpoints return env/config in CLEARTEXT (real tokens live in `config.env`,
/// `cline` config, the auth JSONs, etc.). These are only ever held in-memory and
/// sent straight back to the dedicated endpoints — never persisted on device.
struct AcpAgentInfo: Decodable, Identifiable, Hashable, Sendable {
    let agentType: AgentType
    let registryId: String
    let name: String
    let description: String
    /// Custom-agent mark from the server. Built-ins leave this nil and use
    /// the shipped asset.
    let iconUrl: String?
    let available: Bool
    /// `var` (not `let`) so the agents list model can optimistically flip an
    /// agent's enabled state for the instant row/detail toggle, reverting on a
    /// failed write. Decoding is unaffected.
    var enabled: Bool
    let sortOrder: Int
    let installedVersion: String?
    let env: [String: String]?
    let modelProviderId: Int?
    /// The bound provider's API format (`openai_chat`, `gemini`, …) and the
    /// binding's model value, in the agent's own format (Antigravity's level
    /// rows, Claude's model slots). Sent back unchanged by a write that keeps
    /// the binding, so it isn't reset to the server's defaults.
    let modelProviderProtocol: String?
    let modelProviderModel: String?

    // MARK: Version / distribution (drives the install/upgrade/uninstall row)
    /// Latest version the registry knows of (npm / GitHub releases). `nil` when
    /// the server couldn't reach the registry.
    let registryVersion: String?
    /// `"binary" | "npx" | "uvx" | "system"`. Optional + leniently handled:
    /// absent/unknown → no managed-version row (see ``AgentVersion/check(_:uvReady:)``).
    let distributionType: String?
    /// The oldest version codeg runs (Mistral Vibe: 3.2.0); `nil` when none.
    let minimumVersion: String?

    // MARK: Native config files (per-type; most are nil for a given agent)
    /// The agent's `config.json` as a raw JSON string (claude/gemini/openclaw use
    /// merge-on-save; opencode/cline replace; hermes' is a backend projection).
    let configJson: String?
    /// Display-only path of the on-disk config file.
    let configFilePath: String?
    /// `open_code` `~/.config/opencode/auth.json` (provider apiKeys mirror here).
    let opencodeAuthJson: String?
    /// `codex` `~/.codex/auth.json` (set by the ChatGPT OAuth flow; read-only here).
    let codexAuthJson: String?
    /// `codex` `~/.codex/config.toml` (reasoning effort / websockets / skills / fast).
    let codexConfigToml: String?
    /// `cline` secrets file — decode-only; cline keeps its apiKey inline in
    /// `configJson`, so nothing is written back here (vestigial, kept for decode
    /// compatibility).
    let clineSecretsJson: String?
    /// `hermes` raw `~/.hermes/config.yaml` (the "advanced / raw" editor source).
    let hermesConfigYaml: String?
    /// `grok` raw `~/.grok/config.toml` (the Advanced escape-hatch editor source).
    let grokConfigToml: String?
    /// `grok` parsed scalar settings (permission mode / reasoning effort) backing
    /// the structured controls — derived server-side from `grokConfigToml`.
    let grokSettings: GrokSettings?
    /// `cursor` raw `~/.cursor/cli-config.json` (the Advanced escape-hatch editor
    /// source). Shared with the Cursor CLI's own `/config` UI.
    let cursorCliConfigJson: String?
    /// `cursor` parsed scalar settings (sandbox mode / permission rules) backing
    /// the structured controls — derived server-side from `cursorCliConfigJson`.
    let cursorSettings: CursorSettings?

    var id: String { registryId }
}

/// Parsed scalar keys from `~/.grok/config.toml` backing the Grok panel's
/// structured controls (`nil` = the key is absent). Serialized snake_case by the
/// backend (`default_reasoning_effort` / `permission_mode`), so the shared
/// `.convertFromSnakeCase` decoder maps them to these camelCase props.
struct GrokSettings: Decodable, Hashable, Sendable {
    let defaultReasoningEffort: String?
    let permissionMode: String?
}

/// The subset of `~/.cursor/cli-config.json` codeg manages, projected by the
/// backend (`sandbox_mode` / `permissions_allow` / `permissions_deny` → camelCase
/// here via the shared decoder). Everything else in the file is preserved
/// verbatim on write, so this is a view, not the whole document. The rule lists
/// default to empty rather than failing when the key is absent.
struct CursorSettings: Decodable, Hashable, Sendable {
    let sandboxMode: String?
    let permissionsAllow: [String]
    let permissionsDeny: [String]

    private enum CodingKeys: String, CodingKey { case sandboxMode, permissionsAllow, permissionsDeny }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sandboxMode = try c.decodeIfPresent(String.self, forKey: .sandboxMode)
        permissionsAllow = try c.decodeIfPresent([String].self, forKey: .permissionsAllow) ?? []
        permissionsDeny = try c.decodeIfPresent([String].self, forKey: .permissionsDeny) ?? []
    }
}
