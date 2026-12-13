import SwiftUI

/// One page of the Sessions pager.
///
/// - A space: what waits on you there, its pinned tabs, then its other tabs,
///   each a session row with its live status; tabs that aren't sessions are
///   left out.
/// - The Default space: its own tabs, then every session no space holds,
///   grouped by folder as the list was before spaces, so every session
///   stays reachable. Those aren't written to the server (that would open
///   them all as tabs on the computer).
/// - A server without spaces: its whole list, as before.
///
/// Rendered from memory only (the server's spaces and list in
/// ``SpacesModel``), so it's complete in its first frame.
struct SpacePageView: View {
    let page: SpacePage
    let app: AppModel
    var cardNamespace: Namespace.ID?
    /// The safe area the page keeps clear of itself (the tab bar below, the
    /// sides in landscape).
    var insets = EdgeInsets()

    @Environment(\.colorScheme) private var colorScheme

    private var spaces: SpacesModel { app.spaces }
    private var serverID: UUID { page.server.id }
    private var isSelected: Bool { serverID == app.selectedServerID }

    var body: some View {
        Group {
            if let list = spaces.listModel(for: page.server) {
                content(list)
            } else {
                ColumnPlaceholder(
                    icon: "key.slash",
                    title: "Server Unavailable",
                    message: "This server's token is missing. Edit the server to re-enter it.",
                    actionTitle: "Manage Servers",
                    action: { app.serversSheetPresented = true }
                )
                .background(Color.clear)
            }
        }
        .tint(SpaceAccent.color(page, scheme: colorScheme))
    }

    @ViewBuilder
    private func content(_ list: SessionListViewModel) -> some View {
        let state = spaces.state(serverID)
        ScrollView {
            LazyVStack(spacing: 12) {
                if !list.hasLoaded {
                    loadingState(list)
                } else {
                    statusLines(list, state: state)
                    waiting
                    if let space = page.space {
                        spaceSections(space, list: list)
                    } else {
                        listSections(list, hidden: [])
                    }
                }
            }
            .padding(.top, Theme.Layout.screenTopInset)
            .padding(.bottom, Theme.Layout.screenBottomInset)
            .padding(.leading, insets.leading)
            .padding(.trailing, insets.trailing)
            .animation(Theme.Motion.content, value: list.hasLoaded)
        }
        .contentMargins(.bottom, insets.bottom, for: .scrollContent)
        .contentMargins(.bottom, insets.bottom, for: .scrollIndicators)
        .scrollContentBackground(.hidden)
        .refreshable { await spaces.pullToRefresh(serverID) }
    }

    // MARK: - States

    @ViewBuilder
    private func loadingState(_ list: SessionListViewModel) -> some View {
        if list.serverUnreachable {
            ServerUnreachableView(fallback: fallback, retry: list.isBusy ? nil : { Task { await list.load() } })
                .frame(maxWidth: .infinity, minHeight: 360)
        } else if let error = list.error {
            InlineErrorView(message: error) { Task { await list.load() } }
                .frame(maxWidth: .infinity, minHeight: 360)
        } else {
            DelayedLoadingView()
                .frame(maxWidth: .infinity, minHeight: 360)
        }
    }

    /// The saved copy's age, and the server not answering.
    @ViewBuilder
    private func statusLines(_ list: SessionListViewModel, state: SpacesModel.ServerState) -> some View {
        let unreachable = list.serverUnreachable || state.unreachable
        if let date = list.lastLoadedAt, list.savedCopyDate != nil || unreachable
            || (isSelected && LinkStatus.shared.display == .offline) {
            LastUpdatedLine(date: date)
        }
        if unreachable {
            ServerUnreachableBanner(fallback: fallback)
                .padding(.horizontal, Theme.Layout.screenHMargin)
        }
        if isSelected, let error = list.error, !list.conversations.isEmpty {
            RefreshErrorBanner(message: error, retry: { Task { await list.refresh() } },
                               dismiss: { list.dismissError() })
                .padding(.horizontal, Theme.Layout.screenHMargin)
        }
    }

    /// What the selected server says when it doesn't answer: the servers
    /// that do, one tap each. Another server's page only says it.
    private var fallback: ServerFallback {
        guard isSelected else {
            return ServerFallback(serverName: page.server.name, alternatives: [], switchTo: { _ in })
        }
        return ServerFallback(serverName: page.server.name, alternatives: app.reachableAlternatives,
                              switchTo: { app.selectedServerID = $0 })
    }

    /// "Waiting for you": the selected server's items for this page's
    /// sessions (the Default page also takes those no space holds).
    @ViewBuilder
    private var waiting: some View {
        let items = spaces.waitingItems(on: page)
        if !items.isEmpty {
            WaitingForYouCard(
                items: items,
                error: app.pending.answerError,
                onOpen: { app.openPendingFromSpace(page, item: $0) },
                onAnswer: { item, label in Task { await app.pending.answer(item, label: label) } },
                onDismissError: { app.pending.dismissAnswerError() }
            )
            .padding(.horizontal, Theme.Layout.screenHMargin)
            .transition(.opacity)
        }
    }

    // MARK: - A space

    @ViewBuilder
    private func spaceSections(_ space: SpaceInfo, list: SessionListViewModel) -> some View {
        let content = spaces.content(of: page)
        if !content.pinned.isEmpty {
            tabsCard(title: "Pinned Tabs", conversations: content.pinned, list: list)
        }
        if !content.tabs.isEmpty {
            tabsCard(title: content.pinned.isEmpty ? "Tabs" : "Other Tabs", conversations: content.tabs, list: list)
        }
        if content.isEmpty, !space.isDefault {
            EmptyStateView(
                icon: "rectangle.stack",
                title: "No Tabs in \(space.name)",
                message: "Sessions open in this space on the computer show here. A task you start from here joins it.",
                actionTitle: "Start a Task",
                action: { spaces.startNewSession(from: page) }
            )
            .frame(maxWidth: .infinity, minHeight: 320)
            .padding(.horizontal, Theme.Layout.screenHMargin)
        }
        if space.isDefault {
            let hidden = spaces.sessionsInAnySpace(serverID)
            if !SessionFolderCards.isEmpty(list, hidden: hidden) {
                SpaceSectionHeader(
                    title: "Not in Any Space",
                    detail: "Open on the computer in no space. Add one to a space from its menu."
                )
                .padding(.horizontal, Theme.Layout.screenHMargin)
                .padding(.top, content.isEmpty ? 0 : 6)
                listSections(list, hidden: hidden)
            } else if content.isEmpty {
                EmptyStateView(icon: "tray", title: "No Sessions",
                               message: "Start your first task and watch the agent work from here.",
                               actionTitle: "Start a Task", action: { spaces.startNewSession(from: page) })
                    .frame(maxWidth: .infinity, minHeight: 320)
                    .padding(.horizontal, Theme.Layout.screenHMargin)
            }
        }
    }

    private func tabsCard(title: LocalizedStringKey, conversations: [ConversationSummary],
                          list: SessionListViewModel) -> some View {
        SpaceTabsCard(
            title: title,
            conversations: conversations,
            folderName: { list.folderNames[$0.folderId] },
            markedID: app.markedConversationID,
            attention: { rowAttention($0) },
            offersSessionActions: isSelected,
            spaceMenu: { spaces.rowMenu(for: $0, on: page, inTabs: true) },
            onOpen: { app.openFromSpace(page, conversationID: $0) }
        )
        .padding(.horizontal, Theme.Layout.screenHMargin)
    }

    // MARK: - The list

    private func listSections(_ list: SessionListViewModel, hidden: Set<Int>) -> some View {
        SessionFolderCards(
            viewModel: list,
            hidden: hidden,
            markedID: app.markedConversationID,
            attention: { rowAttention($0) },
            offersSessionActions: isSelected,
            spaceMenu: page.space == nil ? nil : { spaces.rowMenu(for: $0, on: page, inTabs: false) },
            onOpen: { app.openFromSpace(page, conversationID: $0) },
            onOpenGroup: { app.openGroupFromSpace(page, group: $0) },
            cardNamespace: isSelected ? cardNamespace : nil
        )
    }

    private func rowAttention(_ conversation: ConversationSummary) -> SessionRowAttention {
        isSelected ? .shared : .given(spaces.attention(serverID, conversation.id))
    }
}

/// A space's tabs as one card: a small heading, then every row (a space
/// holds a handful of tabs, so nothing is folded away).
struct SpaceTabsCard: View {
    let title: LocalizedStringKey
    let conversations: [ConversationSummary]
    var folderName: (ConversationSummary) -> String? = { _ in nil }
    var markedID: Int?
    var attention: (ConversationSummary) -> SessionRowAttention = { _ in .shared }
    var offersSessionActions = true
    var spaceMenu: ((ConversationSummary) -> SpaceRowMenu?)?
    let onOpen: (Int) -> Void

    var body: some View {
        GlassCard(cornerRadius: Theme.Radius.lg, padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(title)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.tint)
                        .tracking(0.8)
                        .textCase(.uppercase)
                    Spacer()
                    Text(verbatim: "\(conversations.count)")
                        .font(.caption2.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(Theme.textTertiary)
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 4)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                ForEach(Array(conversations.enumerated()), id: \.element.id) { index, conv in
                    if index > 0 {
                        InsetDivider(leading: 62)
                            .padding(.trailing, 16)
                    }
                    SessionRow(
                        conversation: conv,
                        isSelected: conv.id == markedID,
                        folderName: folderName(conv),
                        onTap: { onOpen(conv.id) },
                        style: .inset,
                        attention: attention(conv),
                        offersSessionActions: offersSessionActions,
                        spaceMenu: spaceMenu?(conv)
                    )
                    .padding(.horizontal, 6)
                }
            }
            .padding(.bottom, 8)
        }
    }
}

/// A heading between a page's parts, with a line saying what's under it.
struct SpaceSectionHeader: View {
    let title: LocalizedStringKey
    var detail: LocalizedStringKey?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.headline)
                .foregroundStyle(Theme.textPrimary)
            if let detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 2)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// A spinner that shows only when loading takes a moment: a page whose
/// saved copy arrives within a few milliseconds never flashes one.
struct DelayedLoadingView: View {
    @State private var shown = false

    var body: some View {
        LoadingView(label: "Loading sessions…")
            .opacity(shown ? 1 : 0)
            .task {
                try? await Task.sleep(for: .milliseconds(450))
                withAnimation(Theme.Motion.content) { shown = true }
            }
    }
}
