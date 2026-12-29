import SwiftUI
import UIKit

/// The content to the right of a timeline node's marker. Dispatches on the node's
/// `Content` and reuses the existing rendering leaves verbatim — `MarkdownContent`,
/// `ToolCallCard`/`ToolGroupCard`, `DiffView`, `ReasoningBlock`, `InlineImageView`,
/// `LivePlanView` — so the timeline is purely a new *shell*: the per-block
/// renderers (and their caches) are unchanged. Live text / reasoning are rendered
/// by small `@Bindable` leaves that read `run.text`, preserving the 50 ms-coalesced
/// streaming + caret behaviour.
struct NodeBody: View {
    let node: TimelineNode

    var body: some View {
        switch node.content {
        case .user(let turn):
            UserNodeBody(turn: turn, media: node.attachedMedia)
        case .insertedUser(let turn):
            UserNodeBody(turn: turn, sentDuringTurn: true)
        case .delegatedResult(let result):
            DelegatedResultCard(result: result)
        case .system(let turn):
            SystemNodeBody(turn: turn)
        case .assistantText(let s):
            MarkdownContent(raw: s)
        case .liveText(let run, let streaming):
            LiveTextNode(run: run, streaming: streaming)
        case .reasoning(let t):
            ReasoningBlock(text: t)
        case .liveReasoning(let run, let streaming):
            LiveReasoningNode(run: run, streaming: streaming)
        case .tool(let vm):
            switch vm.companion {
            case .delegate:
                DelegatedSubThreadCard(vm: vm)
            case .cancelDelegation:
                DelegationStatusGroupCard(polls: [vm], kind: .cancel)
            case .delegationStatus:
                // Normally grouped upstream; a lone straggler still renders as a card.
                DelegationStatusGroupCard(polls: [vm], kind: .status)
            case .askQuestion:
                AskQuestionResultCard(vm: vm)
            case .none:
                if vm.bucket == .task {
                    // A Pi sub-agent run's card, when it has one.
                    SubagentRunToolCard(vm: vm)
                } else {
                    ToolCallCard(vm: vm)
                }
            }
        case .toolGroup(let items, let streaming):
            ToolGroupCard(items: items, streaming: streaming)
        case .delegationStatusGroup(let polls):
            DelegationStatusGroupCard(polls: polls)
        case .taskGroup(let ops):
            TaskListCard(ops: ops)
        case .image(let img, let cap):
            InlineImageView(image: img, caption: cap)
                .railHead(.top(14))
        case .media(let group):
            MediaGroupView(group: group)
                .railHead(.top(14))
        case .compaction(let mark):
            ContextCompactionDivider(mark: mark)
        case .agentWake(let wake):
            AgentWakeDivider(wake: wake)
        case .systemNote(let text):
            PiNoteView(text: text)
        case .jobPollGroup(let polls):
            JobPollGroupCard(polls: polls)
        case .continuation(let divider):
            ContinuationDivider(divider: divider)
        case .footer(let turn, let questionID, let forkTurnID):
            TurnFooter(turn: turn, questionID: questionID, forkTurnID: forkTurnID)
        case .plan(let entries, let streaming):
            LivePlanView(entries: entries, isStreaming: streaming)
        case .thinking:
            ThinkingShimmer()
                .railHead(.top(10))
        case .error(let message):
            InlineTurnError(message: message)
        case .unsupported(let type):
            UnsupportedBlock(type: type)
        case .outputLimit(let notice):
            notice
        }
    }
}

// MARK: - User

/// The user's own message, as a left-aligned faint-accent card (the timeline puts
/// every actor on one spine, so user prompts are rail nodes too — not right-side
/// bubbles). The card fills the content column to the same width as the agent's
/// message cards, so a user turn and the reply it prompts read as one column.
private struct UserNodeBody: View {
    let turn: MessageTurn
    /// The message's own files (an attached video): shown in the card, in
    /// place of the attachment links in its text.
    var media: MediaGroup?
    /// Sent into the running turn: the agent took it while it worked.
    var sentDuringTurn = false
    @Environment(\.codegMedia) private var mediaEnvironment
    @Environment(\.messageEdit) private var messageEdit

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(turn.blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .text(let raw):
                    let text = shownText(raw)
                    if !text.isEmpty {
                        // The card's long press (Copy, Select Text, Edit
                        // Message) stands in for the text's own.
                        MarkdownText(raw: text, selectable: false)
                            .multilineTextAlignment(.leading)
                    }
                case .image(let image):
                    InlineImageView(image: image, caption: nil)
                default:
                    ContentBlockView(block: block)
                }
            }
            if let media {
                MediaGroupView(group: media)
            }
            if sentDuringTurn || turn.spoken {
                HStack(spacing: 10) {
                    if sentDuringTurn {
                        Label("Sent during the turn", systemImage: "arrow.turn.down.right")
                            .labelStyle(.titleAndIcon)
                    }
                    // Said in Talk rather than typed.
                    if turn.spoken {
                        Label("Spoken", systemImage: "mic.fill")
                            .labelStyle(.titleAndIcon)
                    }
                }
                .font(.caption2)
                .foregroundStyle(Theme.textTertiary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Theme.accent.opacity(0.14),
            in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
        )
        .hairlineBorder(Theme.Radius.md, color: Theme.accent.opacity(0.30))
        // A long press: Copy, Select Text, and Edit Message on the open
        // session, greyed out with the reason while it can't run now.
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
        .contextMenu { menu }
        .accessibilityActions {
            if let edit = editOffer, edit.availability.isEnabled {
                Button("Edit Message") { edit.action.start(turn.id) }
            }
        }
    }

    /// "Edit Message" for this message, unless it isn't offered here.
    private var editOffer: (action: MessageEditAction, availability: MessageEditAvailability)? {
        guard !sentDuringTurn, let messageEdit else { return nil }
        let availability = messageEdit.availability(turn.id)
        guard availability != .hidden else { return nil }
        return (messageEdit, availability)
    }

    @ViewBuilder
    private var menu: some View {
        let copy = MessageEditRules.editableText(turn)
        if !copy.isEmpty {
            Button {
                UIPasteboard.general.string = copy
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
            }
        }
        SelectTextButton(source: .message(selectableText))
        if let edit = editOffer {
            Button {
                edit.action.start(turn.id)
            } label: {
                Label {
                    Text("Edit Message")
                    if let reason = edit.availability.reason { Text(verbatim: reason) }
                } icon: {
                    Image(systemName: "pencil")
                }
            }
            .disabled(!edit.availability.isEnabled)
        }
    }

    /// The message's text as the card shows it, for Select Text.
    private var selectableText: String {
        turn.blocks.compactMap { block -> String? in
            guard case .text(let raw) = block else { return nil }
            let text = shownText(raw)
            return text.isEmpty ? nil : text
        }.joined(separator: "\n\n")
    }

    /// The text without the attachment links whose files show below it.
    private func shownText(_ raw: String) -> String {
        guard let media, let context = mediaEnvironment?.context else { return raw }
        return MediaAttachmentText.removingLinks(to: Set(media.items.map(\.ref.path)), from: raw, context: context)
    }
}

// MARK: - System

/// A system note as a left-aligned dim line (log-style), so it reads as a minor
/// tick on the rail rather than a centered banner. The builder skips empty system
/// turns, so this always has text.
private struct SystemNodeBody: View {
    let turn: MessageTurn

    var body: some View {
        Text(SystemText.of(turn))
            .font(.caption)
            .foregroundStyle(Theme.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Joins a turn's text blocks — shared by the builder (to skip empty system turns)
/// and the system body.
enum SystemText {
    static func of(_ turn: MessageTurn) -> String {
        turn.blocks.compactMap { block -> String? in
            if case .text(let t) = block { return t }
            return nil
        }
        .joined(separator: "\n")
        .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Live text / reasoning leaves

/// Streaming prose. Holds the `LiveTextRun` as `@Bindable` and reads `run.text`
/// in its own body so each ~50 ms coalesced publish re-renders just this node
/// (and only the trailing segment carries the typing caret). The text MUST be
/// read here, not snapshotted into the node, or streaming stops updating.
private struct LiveTextNode: View {
    @Bindable var run: LiveTextRun
    let streaming: Bool

    var body: some View {
        MarkdownContent(raw: run.text, streaming: streaming)
    }
}

private struct LiveReasoningNode: View {
    @Bindable var run: LiveTextRun
    let streaming: Bool

    var body: some View {
        ReasoningBlock(text: run.text, streaming: streaming)
    }
}

// MARK: - Footer (migrated from the old TurnView)

/// The action + metadata row under an assistant reply: a leading Copy affordance,
/// a "scroll to question" jump, then the reply time and faint model / token /
/// duration stats. The copy button is omitted only when the turn has no prose to
/// copy; the jump only when there's a known prompting user message.
private struct TurnFooter: View {
    let turn: MessageTurn
    var questionID: String?
    /// The reply's last turn, where "Fork from here" forks.
    var forkTurnID: String?
    @Environment(\.replyFork) private var replyFork

    /// "Fork from here" for this reply, when the session screen offers it.
    private var fork: (action: ReplyForkAction, turnID: String, availability: ForkAvailability)? {
        guard let replyFork, let forkTurnID else { return nil }
        let availability = replyFork.availability(forkTurnID)
        guard availability != .hidden else { return nil }
        return (replyFork, forkTurnID, availability)
    }

    private var copyText: String {
        turn.blocks.compactMap { block -> String? in
            guard case .text(let t) = block,
                  !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return t
        }.joined(separator: "\n\n")
    }

    /// The reply's time, tokens and duration; without the tokens, then the
    /// time alone, where the row has no room.
    private var metaTexts: [String] {
        let time = RelativeTime.string(from: turn.completedAt ?? turn.timestamp)
        let tokens = turn.usage.flatMap { $0.total > 0 ? TokenFormat.compact($0.total) : nil }
        let duration = turn.durationMs.flatMap { $0 > 0 ? DurationFormat.short($0) : nil }
        return [[time, tokens, duration], [time, duration], [time]]
            .map { $0.compactMap { $0 }.joined(separator: " · ") }
    }

    var body: some View {
        let fork = self.fork
        HStack(spacing: 10) {
            if !copyText.isEmpty {
                CopyButton(text: copyText, label: "Copy").fixedSize()
                ReadAloudButton(id: turn.id, blocks: turn.blocks).fixedSize()
            }
            if let fork {
                ForkReplyButton(availability: fork.availability) {
                    fork.action.perform(fork.turnID)
                } explain: { reason in
                    fork.action.explain(reason)
                }
                .fixedSize()
            }
            if let questionID {
                JumpToQuestionButton(questionID: questionID)
            }
            // The room goes to the buttons and the stats, then to the model's
            // name if all of it fits, and the space between takes the rest.
            // (A spacer of the same rank took it all, and left "c" of the name.)
            Spacer(minLength: 8)
                .layoutPriority(-2)
            if let model = turn.model, !model.isEmpty {
                ViewThatFits(in: .horizontal) {
                    Text(model)
                        .font(Theme.Typography.codeMeta)
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(1)
                        .fixedSize()
                    Color.clear.frame(width: 0, height: 0)
                }
                .layoutPriority(-1)
            }
            ViewThatFits(in: .horizontal) {
                ForEach(Array(metaTexts.enumerated()), id: \.offset) { _, text in
                    Text(text)
                        .font(Theme.Typography.metaLabel.monospacedDigit())
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .layoutPriority(1)
        }
        .padding(.top, 2)
        // A long press on the reply's footer: Copy, Select Text (the whole
        // reply) and Fork from Here, the reason under a greyed-out fork.
        .contentShape(Rectangle())
        .contextMenu {
            if !copyText.isEmpty {
                Button {
                    UIPasteboard.general.string = copyText
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }
                SelectTextButton(source: .markdown(copyText))
            }
            if let fork {
                Button {
                    fork.action.perform(fork.turnID)
                } label: {
                    Label {
                        Text("Fork from Here")
                        if let reason = fork.availability.reason { Text(verbatim: reason) }
                    } icon: {
                        Image(systemName: "arrow.triangle.branch")
                    }
                }
                .disabled(!fork.availability.isEnabled)
            }
        }
    }
}

/// "Fork from here" in a reply's footer, beside Copy and Read: a new
/// session that continues from this reply (codeg web's split icon). Greyed out
/// when the fork can't be taken now; a tap then says why.
private struct ForkReplyButton: View {
    let availability: ForkAvailability
    let perform: () -> Void
    let explain: (String) -> Void

    var body: some View {
        Button {
            if availability.isEnabled {
                perform()
            } else if let reason = availability.reason {
                explain(reason)
            }
        } label: {
            HStack(spacing: 4) {
                if availability == .forking {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.system(size: 10, weight: .semibold))
                }
                (availability == .forking ? Text("Forking…") : Text("Fork"))
                    .font(.system(size: 10, weight: .semibold))
            }
            .foregroundStyle(Theme.textTertiary)
            .opacity(availability.isEnabled || availability == .forking ? 1 : 0.45)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Fork from here"))
        .accessibilityHint(availability.reason.map { Text(verbatim: $0) }
            ?? Text("Opens a new session that continues from this reply"))
    }
}

/// What a reply's "Fork from here" does on the open session. Set by the
/// session screen; absent (no fork offered) anywhere else.
struct ReplyForkAction {
    /// Whether the reply ending at this turn can be forked now.
    let availability: (String) -> ForkAvailability
    /// Fork at this turn.
    let perform: (String) -> Void
    /// Say why a greyed-out fork can't be taken now.
    let explain: (String) -> Void
}

private struct ReplyForkKey: EnvironmentKey {
    static let defaultValue: ReplyForkAction? = nil
}

extension EnvironmentValues {
    var replyFork: ReplyForkAction? {
        get { self[ReplyForkKey.self] }
        set { self[ReplyForkKey.self] = newValue }
    }
}

/// "Scroll to the question" — jumps the viewport up to the user message that
/// prompted this reply, via the transcript's published scroll action.
private struct JumpToQuestionButton: View {
    let questionID: String
    @Environment(\.transcriptScroll) private var scroll

    var body: some View {
        Button {
            scroll(questionID, anchor: .top)
        } label: {
            Image(systemName: "arrow.up")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Theme.textTertiary)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Scroll to question")
    }
}

// MARK: - Live affordances (migrated from the old LiveTurnView)

/// A subtle three-dot shimmer shown before the first token lands. Static under
/// Reduce Motion.
struct ThinkingShimmer: View {
    @State private var phase = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<3, id: \.self) { i in
                Circle()
                    .fill(Theme.textTertiary)
                    .frame(width: 6, height: 6)
                    .opacity(reduceMotion ? 0.6 : (phase ? 1 : 0.3))
                    .animation(
                        reduceMotion ? nil :
                            .easeInOut(duration: 0.6).repeatForever().delay(Double(i) * 0.18),
                        value: phase
                    )
            }
        }
        .padding(.vertical, 4)
        .onAppear { if !reduceMotion { phase = true } }
    }
}

/// Inline error banner shown at the tail of a turn that errored or was cancelled.
/// The context-compaction boundary: a hairline running the content width with a
/// small archive glyph + label centered on it. Deliberately chrome-less (no card,
/// no border) — it marks "the conversation's context was compacted here", it is
/// not something the agent *did*.
///
/// Grok and Claude Code give the before/after token counts; codex sends none, Pi
/// only the count before, and a no-op delta (before == after) would read as a
/// bug, so all of those fall back to the plain label. How long it took follows,
/// when the agent says (codeg web's card).
struct ContextCompactionDivider: View {
    let mark: CompactionMark

    private static let formatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        return f
    }()

    private func format(_ value: Int) -> String {
        Self.formatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    private var label: Text {
        if mark.running { return Text("Compacting context…") }
        if mark.error != nil { return Text("Context compaction failed") }
        let base: Text
        if let before = mark.before, let after = mark.after, before != after {
            base = Text("Context compacted · \(format(before)) → \(format(after)) tokens")
        } else {
            base = Text("Context compacted")
        }
        guard let duration = Self.duration(mark.durationMs) else { return base }
        return base + Text(verbatim: " · \(duration)")
    }

    /// `durationMs` as codeg web spells it: `0.9s`, `45s`.
    static func duration(_ ms: Int?) -> String? {
        guard let ms, ms > 0 else { return nil }
        let seconds = Double(ms) / 1000
        return seconds >= 10 ? "\(Int(seconds.rounded()))s" : String(format: "%.1fs", seconds)
    }

    var body: some View {
        HStack(spacing: 10) {
            hairline
            HStack(spacing: 5) {
                Image(systemName: "archivebox")
                    .font(.system(size: 11, weight: .medium))
                label
                    .font(Theme.Typography.metaLabel)
            }
            .foregroundStyle(mark.error != nil ? Theme.danger : Theme.textTertiary)
            .opacity(mark.running ? 0.65 : 1)
            .fixedSize()
            hairline
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private var hairline: some View {
        Rectangle()
            .fill(Theme.hairline)
            .frame(height: 1)
            .frame(maxWidth: .infinity)
    }
}

/// "▶ Continued": a user turn that only asked the agent to keep going, drawn
/// as a hairline divider like the desktop's, not as a message card. A resume
/// after a restart that lists what the restart stopped (sub-agents, background
/// shells, monitors) opens on a tap to show that list, under the hint the
/// desktop gives as its tooltip.
struct ContinuationDivider: View {
    let divider: ContinuePrompt.Divider
    @State private var expanded: Bool

    /// `expanded`: open from the start (screenshots).
    init(divider: ContinuePrompt.Divider, expanded: Bool = false) {
        self.divider = divider
        _expanded = State(initialValue: expanded)
    }

    private var variant: ContinuePrompt.Variant { divider.variant }
    private var expandable: Bool { !divider.stopped.isEmpty }

    private var symbol: String {
        switch variant {
        case .continued: return "play.fill"
        case .resumed, .resumedBackground: return "arrow.clockwise"
        case .limit: return "clock.arrow.circlepath"
        }
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 10) {
                hairline
                if expandable {
                    Button {
                        withAnimation(Theme.Motion.expand) { expanded.toggle() }
                    } label: {
                        label
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .layoutPriority(1)
                    .accessibilityHint(expanded ? Text("Hides what the restart stopped")
                                                : Text("Shows what the restart stopped"))
                    .accessibilityIdentifier("resume-divider")
                } else {
                    label
                        .layoutPriority(1)
                        .accessibilityElement(children: .combine)
                        .accessibilityHint(Text(LocalizedStringKey(variant.hint)))
                }
                hairline
            }
            if expanded, expandable {
                stoppedList
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 2)
    }

    /// On one line where it fits; the background resume's long label wraps
    /// on a narrow screen instead of pushing the hairlines out.
    private var label: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .bold))
                .accessibilityHidden(true)
            Text(LocalizedStringKey(variant.label))
                .font(Theme.Typography.metaLabel)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if expandable {
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .rotationEffect(.degrees(expanded ? 180 : 0))
                    .accessibilityHidden(true)
            }
        }
        .foregroundStyle(Theme.textTertiary)
    }

    /// The hint, then one bullet per stopped item, as the server wrote it.
    private var stoppedList: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(LocalizedStringKey(variant.hint))
                .font(.caption2)
                .foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(Array(divider.stopped.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: "•")
                    Text(verbatim: item)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous))
        .hairlineBorder(Theme.Radius.sm)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("resume-stopped-list")
    }

    private var hairline: some View {
        Rectangle()
            .fill(Theme.hairline)
            .frame(height: 1)
            .frame(minWidth: 16, maxWidth: .infinity)
    }
}

struct InlineTurnError: View {
    let message: String

    var body: some View {
        // The turn stopped at the model provider (a usage-policy block, a rate
        // limit, …): the same compact state as a sub-agent's card.
        if let providerError = ProviderError.detect(message) {
            ProviderErrorNotice(error: providerError, scope: .turn)
        } else {
            plain
        }
    }

    private var plain: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.danger)
            Text(message)
                .font(.caption)
                .foregroundStyle(Theme.danger)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Theme.danger.opacity(0.1), in: RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous))
        .hairlineBorder(Theme.Radius.sm, color: Theme.danger.opacity(0.4))
    }
}
