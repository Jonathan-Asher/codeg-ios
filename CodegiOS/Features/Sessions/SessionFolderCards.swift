import SwiftUI

/// A server's sessions grouped by folder, as the Chats list showed them
/// before spaces: a "Pinned" card on top, one card per folder, an "Other"
/// catch-all, then the sessions archived on their own and the archived
/// folders' cards, each under a closed "Archived" heading. Each card
/// previews its rows, which open their session; its header (or "Show all")
/// opens the group's full list.
///
/// The Default space page shows it for the sessions no space holds
/// (`hidden`: the ones a space holds), and a server without spaces shows it
/// for all of its sessions.
struct SessionFolderCards: View {
    let viewModel: SessionListViewModel
    /// Sessions left out (listed with their space).
    var hidden: Set<Int> = []
    var markedID: Int?
    /// Where each row reads what waits on the user.
    var attention: (ConversationSummary) -> SessionRowAttention = { _ in .shared }
    var offersSessionActions = true
    /// The rows' space items ("Add to Space…").
    var spaceMenu: ((ConversationSummary) -> SpaceRowMenu?)?
    let onOpen: (Int) -> Void
    let onOpenGroup: (SessionGroup) -> Void
    /// Pairs each card with its pushed list for the zoom transition (nil:
    /// no zoom, e.g. a page of a server that isn't selected yet).
    var cardNamespace: Namespace.ID?

    private struct FolderCard: Identifiable {
        let folder: FolderDetail
        let conversations: [ConversationSummary]
        var id: Int { folder.id }
    }

    /// The archived folders' cards; closed until asked for.
    @AppStorage("codeg.chats.archivedExpanded") private var archivedExpanded = false
    /// The sessions archived on their own; closed until asked for.
    @AppStorage("codeg.chats.archivedSessionsExpanded") private var archivedSessionsExpanded = false

    /// Whether there's anything to show.
    static func isEmpty(_ viewModel: SessionListViewModel, hidden: Set<Int>) -> Bool {
        let keep: (ConversationSummary) -> Bool = { !hidden.contains($0.id) }
        return !viewModel.pinned(searchText: "").contains(where: keep)
            && !viewModel.ungrouped(searchText: "").contains(where: keep)
            && !(viewModel.folderGroups(searchText: "") + viewModel.folderGroups(searchText: "", archived: true))
                .contains { $0.conversations.contains(where: keep) }
            && !viewModel.archivedSessions(searchText: "").contains(where: keep)
    }

    var body: some View {
        let keep: (ConversationSummary) -> Bool = { !hidden.contains($0.id) }
        let pinned = viewModel.pinned(searchText: "").filter(keep)
        let groups = viewModel.folderGroups(searchText: "")
            .map { FolderCard(folder: $0.folder, conversations: $0.conversations.filter(keep)) }
            .filter { !$0.conversations.isEmpty }
        let archived = viewModel.folderGroups(searchText: "", archived: true)
            .map { FolderCard(folder: $0.folder, conversations: $0.conversations.filter(keep)) }
            .filter { !$0.conversations.isEmpty }
        let orphans = viewModel.ungrouped(searchText: "").filter(keep)
        let archivedSessions = viewModel.archivedSessions(searchText: "").filter(keep)
        // One "Archived" row each; named apart when both show.
        let both = !archived.isEmpty && !archivedSessions.isEmpty

        if !pinned.isEmpty {
            card(.pinned, title: "Pinned", tint: Theme.accent, conversations: pinned, showFolder: true)
        }
        ForEach(groups) { group in
            card(.folder(group.folder.id), title: group.folder.name,
                 tint: Color(hexString: group.folder.color) ?? Theme.accent,
                 conversations: group.conversations, showFolder: false)
        }
        if !orphans.isEmpty {
            card(.other, title: "Other", tint: Theme.textSecondary, conversations: orphans, showFolder: true)
        }
        if !archivedSessions.isEmpty {
            ArchivedSectionHeader(title: both ? "Archived Sessions" : "Archived", contents: .sessions,
                                  count: archivedSessions.count, expanded: $archivedSessionsExpanded)
                .padding(.horizontal, Theme.Layout.screenHMargin)
            if archivedSessionsExpanded {
                card(.archived, title: "Archived Sessions", tint: Theme.textSecondary,
                     conversations: archivedSessions, showFolder: true)
            }
        }
        if !archived.isEmpty {
            ArchivedSectionHeader(title: both ? "Archived Folders" : "Archived",
                                  count: archived.count, expanded: $archivedExpanded)
                .padding(.horizontal, Theme.Layout.screenHMargin)
            if archivedExpanded {
                ForEach(archived) { group in
                    card(.folder(group.folder.id), title: group.folder.name,
                         tint: Color(hexString: group.folder.color) ?? Theme.accent,
                         conversations: group.conversations, showFolder: false)
                }
            }
        }
    }

    @ViewBuilder
    private func card(_ group: SessionGroup, title: String, tint: Color,
                      conversations: [ConversationSummary], showFolder: Bool) -> some View {
        let card = SessionSectionCard(
            title: title,
            tint: tint,
            conversations: conversations,
            folderName: { showFolder ? viewModel.folderNames[$0.folderId] : nil },
            markedID: markedID,
            onOpen: onOpen,
            onTogglePin: offersSessionActions ? { togglePin($0) } : nil,
            attention: attention,
            offersSessionActions: offersSessionActions,
            spaceMenu: spaceMenu,
            onExpand: { onOpenGroup(group) }
        )
        .padding(.horizontal, Theme.Layout.screenHMargin)
        if let cardNamespace {
            card.matchedTransitionSource(id: group.transitionID, in: cardNamespace)
        } else {
            card
        }
    }

    private func togglePin(_ conversation: ConversationSummary) {
        Task { await viewModel.setPinned(conversation, pinned: !conversation.isPinned) }
    }
}

/// The iPad's filter over a server's sessions: a flat, directly-tappable
/// result list (capped preview cards would hide matches behind an extra
/// tap), with the server search for the same words.
struct SessionFilterResults: View {
    let viewModel: SessionListViewModel
    let searchText: String
    var markedID: Int?
    var attention: (ConversationSummary) -> SessionRowAttention = { _ in .shared }
    var offersSessionActions = true
    let onOpen: (Int) -> Void
    @Environment(\.openMessageSearch) private var openMessageSearch

    var body: some View {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = viewModel.pinned(searchText: query)
            + (viewModel.folderGroups(searchText: query) + viewModel.folderGroups(searchText: query, archived: true))
                .flatMap(\.conversations)
            + viewModel.ungrouped(searchText: query)
            + viewModel.archivedSessions(searchText: query)
        LazyVStack(spacing: 8) {
            if let openMessageSearch, MessageSearch.canSearchMessages(query) {
                SearchMessagesRow(query: query) { openMessageSearch(query) }
            }
            if matches.isEmpty {
                EmptyStateView(icon: "magnifyingglass", title: "No Matches",
                               message: "No sessions match \"\(query)\".")
                    .frame(maxWidth: .infinity, minHeight: 300)
            }
            ForEach(matches) { conv in
                SessionRow(
                    conversation: conv,
                    isSelected: conv.id == markedID,
                    folderName: viewModel.folderNames[conv.folderId],
                    onTap: { onOpen(conv.id) },
                    onTogglePin: offersSessionActions
                        ? { Task { await viewModel.setPinned(conv, pinned: !conv.isPinned) } } : nil,
                    attention: attention(conv),
                    offersSessionActions: offersSessionActions
                )
            }
        }
        .padding(.horizontal, Theme.Layout.screenHMargin)
    }
}

/// "Last updated 14:02" (with the day when it isn't today) above a list shown
/// from its saved copy or while the server can't be reached.
struct LastUpdatedLine: View {
    let date: Date

    var body: some View {
        Text("Last updated \(Self.text(for: date))")
            .font(.caption2)
            .foregroundStyle(Theme.textTertiary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 2)
    }

    static func text(for date: Date, now: Date = Date()) -> String {
        if Calendar.current.isDate(date, inSameDayAs: now) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        return date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }
}
