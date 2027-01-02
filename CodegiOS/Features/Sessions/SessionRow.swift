import SwiftUI
import UIKit

/// One session in a list: the Chats folder cards, a folder's full list,
/// Activity and Search. Each session is a separate tap target with a clear
/// hierarchy:
///
/// - the agent's avatar, with a corner dot for the review status;
/// - the title, prominent and up to two lines, with the relative time on the
///   right;
/// - a details line: the agent, the folder, and what the session is doing
///   (Working, Needs you, Interrupted, Paused…) whenever it is doing something.
///   An idle session shows no status tag.
///
/// ``SessionRowStyle/card`` draws the row on its own rounded surface (the
/// standalone lists); ``SessionRowStyle/inset`` sits inside an enclosing card
/// (the Chats folder cards), between inset dividers. A press highlights the
/// surface, and `isSelected` marks the session that is open (iPad) or the one
/// you just came back from (iPhone).
struct SessionRow: View {
    let conversation: ConversationSummary
    /// The session open in the detail column (iPad), or the one opened last
    /// from a list (iPhone). Drawn with an accent outline.
    let isSelected: Bool
    /// The session's folder, or `nil` to omit it (e.g. inside a Chats folder
    /// card, where the folder is already the header).
    var folderName: String?
    /// Tap handler. When `nil`, the row is display-only (no Button, no context
    /// menu).
    var onTap: (() -> Void)? = nil
    /// The list's own Pin/Unpin for the long-press menu (and a VoiceOver
    /// action); without it the app's ``SessionActions`` pins. The label
    /// follows `conversation.isPinned`.
    var onTogglePin: (() -> Void)?
    var style: SessionRowStyle = .card
    /// Activity's All Servers feed: the server the session is on, as a
    /// caption under the details line. Nil in a list of one server.
    var serverName: String?
    /// Where the row reads what waits on the user.
    var attention: SessionRowAttention = .shared
    /// The long-press actions (Fork Session, Pin, Move, Archive…) work on
    /// the selected server. A row of another server (All Servers) offers
    /// Open and Copy Title only.
    var offersSessionActions = true
    /// A space page's items: Move to Space…, Add to Space…, Remove from
    /// the space.
    var spaceMenu: SpaceRowMenu?

    @ScaledMetric(relativeTo: .headline) private var avatarSize: CGFloat = 34
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// The app's session actions (Fork Session, Pin, Archive Folder); absent
    /// in previews and the screenshot tests.
    @Environment(SessionActions.self) private var environmentActions: SessionActions?

    /// The session actions, when this row's server is the one they work on.
    private var actions: SessionActions? { offersSessionActions ? environmentActions : nil }

    var body: some View {
        if let onTap {
            Button(action: onTap) { rowContent }
                .buttonStyle(SessionRowButtonStyle(style: style, isSelected: isSelected))
                .contentShape(.contextMenuPreview, style.shape)
                .contextMenu { menuItems(open: onTap) }
                .accessibilityLabel(Text(verbatim: accessibilityText))
                .accessibilityHint(Text("Opens the session"))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityActions {
                    if let actions {
                        Button("Rename…") { actions.requestRename(conversation) }
                    }
                    if let actions, actions.forkAvailability(for: conversation).isEnabled {
                        Button("Fork Session") { actions.fork(conversation) }
                    }
                    if let actions, actions.offersMove(conversation) {
                        Button("Move to Project…") { actions.requestMove(conversation) }
                    }
                    if let move = spaceMenu?.move { Button("Move to Space…", action: move) }
                    if let add = spaceMenu?.add { Button("Add to Space…", action: add) }
                    if let remove = spaceMenu?.remove, let name = spaceMenu?.spaceName {
                        Button("Remove from “\(name)”", action: remove)
                    }
                    if let pin = pinAction {
                        Button(action: pin) { pinLabel }
                    }
                    if let actions, let critical = CriticalSessionRules.action(for: conversation) {
                        Button(critical.title) { actions.toggleCritical(conversation) }
                    }
                    if let actions, conversation.archiveReported {
                        Button(conversation.isArchived ? "Unarchive Session" : "Archive Session") {
                            actions.setSessionArchived(conversation, !conversation.isArchived)
                        }
                    }
                }
        } else {
            rowContent
                .background { SessionRowSurface(style: style, isSelected: isSelected, isPressed: false) }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: accessibilityText))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
        }
    }

    /// The long-press menu: Open, Rename, Fork Session (greyed out with the
    /// reason when it can't be taken now), Move to Project, the space items, Pin or
    /// Unpin, Mark as Critical, Notification Sound, Copy Title, Archive (or
    /// Unarchive) Session where the server can, and the session's folder's
    /// Archive items.
    @ViewBuilder
    private func menuItems(open: @escaping () -> Void) -> some View {
        Button(action: open) {
            Label("Open", systemImage: "arrow.up.forward.app")
        }
        if let actions {
            Button { actions.requestRename(conversation) } label: {
                Label("Rename…", systemImage: "pencil")
            }
            let fork = actions.forkAvailability(for: conversation)
            if fork != .hidden {
                ForkSessionMenuItem(availability: fork) { actions.fork(conversation) }
            }
            // Another project, with the agent's files; hidden on a server
            // without the move, and for a chat or a sub-session.
            if actions.offersMove(conversation) {
                MoveToProjectMenuItem { actions.requestMove(conversation) }
            }
        }
        if let spaceMenu {
            SpaceMenuItems(menu: spaceMenu)
        }
        if let pin = pinAction {
            Button(action: pin) { pinLabel }
        }
        if let actions, let critical = CriticalSessionRules.action(for: conversation) {
            Button { actions.toggleCritical(conversation) } label: {
                Label(critical.title, systemImage: critical.symbol)
            }
        }
        if let actions {
            NotificationSoundMenuItem { actions.chooseSound(for: conversation) }
        }
        if let title = conversation.trimmedTitle {
            Button {
                UIPasteboard.general.string = title
            } label: {
                Label("Copy Title", systemImage: "doc.on.doc")
            }
        }
        if let actions, conversation.archiveReported {
            Divider()
            SessionArchiveMenuItem(archived: conversation.isArchived) {
                actions.setSessionArchived(conversation, !conversation.isArchived)
            }
        }
        if let actions, let folder = actions.archiveFolder(for: conversation) {
            let state = actions.archiveState(of: folder)
            if state != .unsupported {
                if !conversation.archiveReported { Divider() }
                FolderArchiveMenuItems(
                    state: state,
                    group: actions.group(of: folder),
                    onSetArchived: { actions.setArchived(folder, $0) },
                    onSetGroupArchived: { actions.setGroupArchived($0, $1) }
                )
            }
        }
    }

    /// The list's own pin action, else the app's.
    private var pinAction: (() -> Void)? {
        if let onTogglePin { return onTogglePin }
        guard let actions else { return nil }
        let conversation = conversation
        return { actions.togglePin(conversation) }
    }

    private var pinLabel: some View {
        Label(conversation.isPinned ? "Unpin" : "Pin",
              systemImage: conversation.isPinned ? "pin.slash" : "pin")
    }

    // MARK: - Layout

    /// The row's content, shared by the interactive (Button) and display-only
    /// renderings. The surface behind it comes from the button style.
    private var rowContent: some View {
        HStack(alignment: .top, spacing: 12) {
            avatar
            VStack(alignment: .leading, spacing: 5) {
                titleLine
                detailsLine
                if let serverName { serverCaption(serverName) }
            }
        }
        .padding(.horizontal, style.contentInset)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(style.shape)
    }

    private var titleLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Group {
                if let title = conversation.trimmedTitle {
                    // A Hebrew title reads right to left from the right edge.
                    Text(verbatim: title)
                        .foregroundStyle(Theme.textPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .blockDirection(TextDirection.detect(title))
                } else {
                    Text("Untitled session")
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            .font(.headline)
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 4 : 2)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)

            if conversation.critical {
                CriticalFlag()
            }
            if conversation.isArchived {
                ArchivedFlag()
            }
            Text(verbatim: RelativeTime.compact(from: conversation.updatedAt))
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(Theme.textTertiary)
                .fixedSize()
        }
    }

    /// Agent · folder, then the status tag. At accessibility text sizes the
    /// pieces stack instead of squeezing onto one line.
    @ViewBuilder
    private var detailsLine: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                agentAndFolder
                if let tag = statusTag { SessionStatusTag(tag: tag) }
            }
        } else {
            HStack(spacing: 8) {
                agentAndFolder
                Spacer(minLength: 0)
                if let tag = statusTag { SessionStatusTag(tag: tag) }
            }
        }
    }

    private var agentAndFolder: some View {
        HStack(spacing: 5) {
            Text(verbatim: conversation.agentType.shortName)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
                .fixedSize()
            if let folderName {
                Text(verbatim: "·")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textTertiary)
                Image(systemName: "folder")
                    .font(.caption)
                    .foregroundStyle(Theme.textTertiary)
                Text(verbatim: folderName)
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
    }

    /// All Servers: which server the session is on.
    private func serverCaption(_ name: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "desktopcomputer")
                .font(.caption2)
            Text(verbatim: name)
                .font(.caption)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .foregroundStyle(Theme.textTertiary)
    }

    /// Agent avatar with a status-tinted dot in the corner.
    private var avatar: some View {
        AgentAvatar(agent: conversation.agentType, size: avatarSize)
            .overlay(alignment: .bottomTrailing) {
                Circle()
                    .fill(dotTint)
                    .frame(width: 10, height: 10)
                    .overlay(Circle().strokeBorder(style.dotRing, lineWidth: 2))
                    .offset(x: 2, y: 2)
            }
            .accessibilityHidden(true)
    }

    // MARK: - Status

    /// What the session is doing (fork `turn_state` / attention / limit pause),
    /// read from the shared attention snapshot so a row can say "Needs you".
    private var activity: SessionActivity {
        let kind: String?
        switch attention {
        case .shared: kind = AttentionStore.shared.kind(for: conversation.id)
        case .given(let given): kind = given
        }
        return SessionActivity.of(conversation, attention: kind)
    }

    /// The corner dot: the activity's colour when it says more than the review
    /// status (needs you, interrupted, paused), else the status tint.
    private var dotTint: Color {
        switch activity {
        case .needsYou: return Theme.warning
        case .interrupted, .connectFailed, .limitStopped: return Theme.danger
        case .limitPaused: return Color.secondary
        default: return conversation.status.tint
        }
    }

    /// The tag on the details line, or `nil` while the session is idle.
    private var statusTag: SessionStatusTag.Model? {
        switch activity {
        case .working:
            return .init(live: true, symbol: nil, text: "Working",
                         spoken: String(localized: "Working"), tint: Theme.accent)
        case .background(let count):
            // Idle while background work runs (codeg's "Background · N tasks"):
            // quieter than Working, and it says how much is still going.
            if count > 0 {
                return .init(symbol: "hourglass", text: "Background · \(count)",
                             spoken: String(localized: "Idle, \(count) background tasks running"),
                             tint: Theme.textSecondary)
            }
            return .init(symbol: "hourglass", text: "Background",
                         spoken: String(localized: "Idle, background work running"),
                         tint: Theme.textSecondary)
        case .needsYou:
            return .init(symbol: "hand.raised.fill", text: "Needs you",
                         spoken: String(localized: "Needs you"), tint: Theme.warning)
        case .interrupted:
            return .init(symbol: "exclamationmark.triangle.fill", text: "Interrupted",
                         spoken: String(localized: "Interrupted"), tint: Theme.danger)
        case .limitPaused(let pause):
            if pause.state == .claimed {
                return .init(symbol: "pause.circle.fill", text: "Continuing",
                             spoken: String(localized: "Continuing"), tint: Theme.textSecondary)
            }
            let time = LimitResetFormat.parts(resetsAt: pause.resetsAt).time
            if pause.isPool {
                // codeg's "Paused by usage limits — continues at 14:30": no
                // account behind the account pool can take the turn yet.
                return .init(symbol: "pause.circle.fill", text: "Paused · continues \(time)",
                             spoken: String(localized: "Paused by usage limits, continues at \(time)"),
                             tint: Theme.textSecondary)
            }
            return .init(symbol: "pause.circle.fill", text: "Paused · \(time)",
                         spoken: String(localized: "Paused until \(time)"), tint: Theme.textSecondary)
        case .limitStopped:
            return .init(symbol: "pause.circle", text: "Stopped by limits",
                         spoken: String(localized: "Stopped by usage limits"), tint: Theme.danger)
        case .connecting:
            return .init(symbol: "antenna.radiowaves.left.and.right", text: "Connecting",
                         spoken: String(localized: "Connecting"), tint: Theme.textSecondary)
        case .connectFailed:
            return .init(symbol: "wifi.exclamationmark", text: "Couldn't connect",
                         spoken: String(localized: "Couldn't connect"), tint: Theme.danger)
        case .idle:
            return nil
        }
    }

    /// VoiceOver reads the row as one element: title, status, agent, folder,
    /// time.
    private var accessibilityText: String {
        var parts = [conversation.trimmedTitle ?? String(localized: "Untitled session")]
        parts.append(statusTag?.spoken ?? String(localized: "Idle"))
        parts.append(conversation.agentType.displayName)
        if let folderName { parts.append(String(localized: "folder \(folderName)")) }
        if let serverName { parts.append(String(localized: "server \(serverName)")) }
        parts.append(RelativeTime.spoken(from: conversation.updatedAt))
        if conversation.isPinned { parts.append(String(localized: "pinned")) }
        if conversation.critical { parts.append(String(localized: "critical session")) }
        if conversation.isArchived { parts.append(String(localized: "archived")) }
        return parts.joined(separator: ", ")
    }
}

/// Where a ``SessionRow`` reads what waits on the user ("Needs you").
enum SessionRowAttention: Equatable, Sendable {
    /// The selected server's app-wide store (``AttentionStore``), which an
    /// open session also updates.
    case shared
    /// The snapshot of the row's own server, for another server's row (All
    /// Servers): conversation ids are only unique on one server.
    case given(String?)
}

// MARK: - Style

/// How a ``SessionRow`` draws its surface.
enum SessionRowStyle {
    /// Its own rounded card with a hairline: rows in a standalone list.
    case card
    /// No surface of its own (it sits inside an enclosing card); only the
    /// pressed and selected highlights are drawn.
    case inset

    var cornerRadius: CGFloat {
        switch self {
        case .card: return Theme.Radius.md
        case .inset: return Theme.Radius.sm
        }
    }

    var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    }

    /// Horizontal padding inside the row.
    var contentInset: CGFloat {
        switch self {
        case .card: return 14
        case .inset: return 10
        }
    }

    /// The ring around the avatar's status dot: the colour behind the row, so
    /// the dot reads as cut out of the avatar.
    var dotRing: Color {
        switch self {
        case .card: return Theme.bgElevated
        case .inset: return Theme.bg
        }
    }
}

/// The row's surface: a flat card (or nothing, inset), a press highlight, and
/// the accent outline for the selected session. Flat on purpose: a Liquid Glass
/// plate per row reads as a stack of shadowed plates on the light backdrop and
/// costs a backdrop pass per cell; glass stays on the cards and bars around
/// the rows.
struct SessionRowSurface: View {
    let style: SessionRowStyle
    let isSelected: Bool
    let isPressed: Bool

    var body: some View {
        let shape = style.shape
        ZStack {
            if style == .card {
                shape.fill(Theme.bgElevated)
            }
            if isSelected {
                shape.fill(Theme.accent.opacity(style == .card ? 0.10 : 0.14))
            }
            if isPressed {
                shape.fill(Theme.pressed)
            }
            if isSelected {
                shape.strokeBorder(Theme.accent.opacity(0.65), lineWidth: 1.5)
            } else if style == .card {
                shape.strokeBorder(Theme.surfaceStroke, lineWidth: 0.75)
            }
        }
    }
}

/// Press feedback for a session row: the surface darkens (or lightens, in
/// dark mode) and the row shrinks a touch, so a tap visibly lands on the row
/// you touched.
struct SessionRowButtonStyle: ButtonStyle {
    let style: SessionRowStyle
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                SessionRowSurface(style: style, isSelected: isSelected, isPressed: configuration.isPressed)
            }
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(Theme.Motion.press, value: configuration.isPressed)
    }
}

/// The status tag on a row's details line: a tinted capsule with an icon (or
/// the live pulse while working) and one or two words.
struct SessionStatusTag: View {
    struct Model {
        var live = false
        var symbol: String?
        var text: LocalizedStringKey
        /// The same words for VoiceOver.
        var spoken: String
        var tint: Color
    }

    let tag: Model

    var body: some View {
        HStack(spacing: 5) {
            if tag.live {
                LivePulse()
                    .scaleEffect(0.8)
            } else if let symbol = tag.symbol {
                Image(systemName: symbol)
                    .font(.caption2.weight(.semibold))
            }
            Text(tag.text)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
        }
        .foregroundStyle(tag.tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(tag.tint.opacity(0.13), in: Capsule())
        .fixedSize()
    }
}

// MARK: - Relative time

/// Compact relative-time formatting shared by rows.
///
/// `RelativeDateTimeFormatter` is not `Sendable`, so the shared instance is
/// pinned to the main actor — every caller here renders from a SwiftUI view
/// body, which is already main-actor isolated.
@MainActor
enum RelativeTime {
    private static let formatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        f.dateTimeStyle = .numeric
        return f
    }()

    private static let spokenFormatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .full
        f.dateTimeStyle = .numeric
        return f
    }()

    /// Phrased relative time ("2h ago", "now", "in 5m") for prose contexts.
    static func string(from date: Date, relativeTo reference: Date = Date()) -> String {
        let interval = reference.timeIntervalSince(date)
        if interval >= 0, interval < 45 { return "now" }
        return formatter.localizedString(for: date, relativeTo: reference)
    }

    /// Ultra-compact magnitude for dense list rows: "now", "5m", "2h", "6d",
    /// then a short date ("Mar 5") past a week. No "ago"/"in" suffix.
    static func compact(from date: Date, relativeTo reference: Date = Date()) -> String {
        let interval = reference.timeIntervalSince(date)
        if interval < 60 { return "now" }
        let minutes = Int(interval / 60)
        if minutes < 60 { return "\(minutes)m" }
        let hours = minutes / 60
        if hours < 24 { return "\(hours)h" }
        let days = hours / 24
        if days < 7 { return "\(days)d" }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }

    /// What ``compact(from:relativeTo:)`` says, in words for VoiceOver:
    /// "just now", "5 minutes ago", "2 days ago", then the date.
    static func spoken(from date: Date, relativeTo reference: Date = Date()) -> String {
        let interval = reference.timeIntervalSince(date)
        if interval < 60 { return String(localized: "just now") }
        if interval >= 7 * 24 * 3600 { return date.formatted(.dateTime.month(.wide).day()) }
        return spokenFormatter.localizedString(for: date, relativeTo: reference)
    }
}

/// The red flag on a critical session (its row, its title): the backend
/// alerts when it sits idle. The desktop's `CriticalFlag`.
struct CriticalFlag: View {
    var size: CGFloat = 11

    var body: some View {
        Image(systemName: "flag.fill")
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(Theme.danger)
            .accessibilityLabel(Text("Critical session"))
    }
}

/// The mark on a session archived on its own (found through search or a
/// link, or listed under "Archived").
struct ArchivedFlag: View {
    var size: CGFloat = 11

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "archivebox")
                .font(.system(size: size, weight: .semibold))
            Text("Archived")
                .font(.caption2.weight(.semibold))
        }
        .foregroundStyle(Theme.textSecondary)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(Theme.textSecondary.opacity(0.12), in: Capsule())
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Archived session"))
    }
}

/// "Archive Session" / "Unarchive Session" in a session's long-press and
/// detail menus. Offered only by a server that archives single sessions.
struct SessionArchiveMenuItem: View {
    let archived: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            if archived {
                Label("Unarchive Session", systemImage: "arrow.up.bin")
            } else {
                Label("Archive Session", systemImage: "archivebox")
            }
        }
    }
}

/// A session row's space items: "Move to Space…" and "Remove from …" on a
/// space page, "Add to Space…" for a session no space holds.
struct SpaceMenuItems: View {
    let menu: SpaceRowMenu

    var body: some View {
        if let move = menu.move {
            Button(action: move) {
                Label("Move to Space…", systemImage: "rectangle.stack")
            }
        }
        if let add = menu.add {
            Button(action: add) {
                Label("Add to Space…", systemImage: "rectangle.stack.badge.plus")
            }
        }
        if let remove = menu.remove, let name = menu.spaceName {
            Button(role: .destructive, action: remove) {
                Label("Remove from “\(name)”", systemImage: "rectangle.stack.badge.minus")
            }
        }
    }
}
