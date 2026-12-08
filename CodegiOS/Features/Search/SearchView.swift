import SwiftUI

/// Root of the system search tab: server-side search, debounced as you type,
/// with locally stored recent searches when the field is empty. Two searches
/// run side by side on each server: session titles (`list_all_conversations`
/// with `search`) and the messages' text (`message_search`, the full-text
/// index codeg's ⌘K uses). A message hit opens its session at that message.
/// A query without a word of three characters searches titles only, and so
/// does a server without message search.
///
/// With two or more servers a switch above the results picks All Servers
/// (every saved server at once, the default) or the selected server alone.
/// Each server is searched on its own (``SearchModel``): what a fast server
/// finds shows at once, every result says which server it is on, a server
/// that doesn't answer in time gets a one-line note with Try Again, and a
/// result opens on its own server.
struct SearchView: View {
    @Bindable var model: SearchModel
    /// The servers searched: every saved server (All Servers) or the
    /// selected one. Empty: nothing to search.
    let targets: [SearchTarget]
    /// "All Servers | <server>", with two or more servers.
    var scopeSwitch: SearchScopeSwitch? = nil
    var selectedServerID: UUID? = nil
    /// The session opened last (or open, on iPad), on the selected server;
    /// its row is marked.
    var markedConversationID: Int? = nil
    /// Words to search for, sent from elsewhere (the Chats filter's "Search
    /// messages for …"): they replace the query.
    var request: SearchRequest? = nil
    /// The request was taken; the sender forgets it.
    var onRequestHandled: ((SearchRequest) -> Void)? = nil
    /// Opens a result on its own server: a title match as it is, a message
    /// hit at its message.
    let onOpen: (ServerSessionKey, TranscriptJumpRequest?) -> Void

    @State private var recents: [String] = RecentSearches.load()

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        ZStack {
            CodegBackground()
            VStack(spacing: 0) {
                if let scopeSwitch {
                    SearchScopePicker(scopeSwitch: scopeSwitch)
                        .padding(.horizontal, Theme.Layout.screenHMargin)
                        .padding(.top, 6)
                        .padding(.bottom, 4)
                }
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .screenTitle("Search", compact: horizontalSizeClass == .compact)
        .searchable(text: $model.query, prompt: "Search sessions")
        // The words, the scope or the servers changed: search again after
        // the debounce. The screen built again (a result opened on another
        // server) finds its search done and keeps the results.
        .onChange(of: searchKey, initial: true) { _, _ in
            model.update(targets: targets)
        }
        .onChange(of: request, initial: true) { _, request in
            guard let request else { return }
            model.query = request.query
            onRequestHandled?(request)
        }
    }

    private var searchKey: String {
        model.trimmedQuery + "|" + targets.map(\.key).joined(separator: ",")
    }

    // MARK: - Content states

    @ViewBuilder
    private var content: some View {
        let results = model.results(selectedServerID: selectedServerID)
        if targets.isEmpty {
            EmptyStateView(
                icon: "server.rack",
                title: "No Server Selected",
                message: "Pick a server in the Chats tab to search its sessions."
            )
        } else if model.trimmedQuery.isEmpty {
            recentsList
        } else if results.allFailed {
            InlineErrorView(message: failureMessage(results)) {
                model.retry(nil, targets: targets)
            }
        } else if !results.hasAnswered {
            LoadingView(label: "Searching…")
        } else if results.isEmpty, results.notes.isEmpty {
            EmptyStateView(
                icon: "magnifyingglass",
                title: "No Matches",
                message: noMatchesMessage(results)
            )
        } else {
            resultsList(results)
        }
    }

    /// Every server failed: what each one did.
    private func failureMessage(_ results: SearchResults) -> String {
        if !results.labelled, let note = results.notes.first {
            switch note.failure {
            case .unreachable: return String(localized: "\(note.serverName) not reachable")
            case .refused(let message): return message
            }
        }
        return results.notes.map(Self.noteText).joined(separator: "\n")
    }

    /// A server's note: "Mac not reachable", or "Couldn't search Mac".
    static func noteText(_ note: SearchServerNote) -> String {
        switch note.failure {
        case .unreachable: return String(localized: "\(note.serverName) not reachable")
        case .refused: return String(localized: "Couldn’t search \(note.serverName)")
        }
    }

    private func noMatchesMessage(_ results: SearchResults) -> LocalizedStringKey {
        let term = model.shownTerm
        if results.messagesTooShort {
            return "No sessions match \"\(term)\". Message search needs a word of at least 3 characters."
        }
        if results.showsMessages {
            return "No sessions or messages match \"\(term)\"."
        }
        return "No sessions match \"\(term)\"."
    }

    /// Title matches shown before "Show all", while messages follow them.
    private static let sessionPreview = 5

    private func visibleSessions(_ results: SearchResults) -> ArraySlice<SearchSessionResult> {
        let sessions = results.sessions
        guard results.showsMessages, !model.showAllSessions, sessions.count > Self.sessionPreview + 1 else {
            return sessions[...]
        }
        return sessions.prefix(Self.sessionPreview)
    }

    /// The marked row: the session opened last, on the selected server.
    private var markedKey: ServerSessionKey? {
        guard let selectedServerID, let markedConversationID else { return nil }
        return ServerSessionKey(server: selectedServerID, conversationID: markedConversationID)
    }

    private func resultsList(_ results: SearchResults) -> some View {
        let visible = visibleSessions(results)
        let settled = results.pending.isEmpty && !results.messagesPending
        let nothingFound = results.sessions.isEmpty && results.messageGroups.isEmpty
        return ScrollView {
            LazyVStack(spacing: 8) {
                SearchServerStatus(results: results, retry: { model.retry($0, targets: targets) })
                if results.messagesTooShort {
                    SearchNoteRow(text: "Message search needs a word of at least 3 characters.",
                                  symbol: "info.circle")
                }
                if nothingFound, settled, results.messageNotes.isEmpty {
                    // A server failed and the others found nothing.
                    SearchNoteRow(text: noMatchesMessage(results))
                } else {
                    if results.showsMessages, !results.sessions.isEmpty {
                        SearchSectionHeader(title: "Sessions")
                    }
                    ForEach(visible) { row in
                        SessionRow(
                            conversation: row.conversation,
                            isSelected: row.id == markedKey,
                            folderName: row.folderName,
                            onTap: { open(row) },
                            serverName: row.serverName,
                            attention: row.attention,
                            // The long-press actions act on the selected server.
                            offersSessionActions: row.isOnSelectedServer
                        )
                    }
                    if visible.count < results.sessions.count {
                        Button {
                            withAnimation(Theme.Motion.expand) { model.showAllSessions = true }
                        } label: {
                            Text("Show all \(results.sessions.count) sessions")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(Theme.accent)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 2)
                                .padding(.vertical, 4)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    if results.showsMessages {
                        messagesSection(results)
                    }
                }
            }
            .padding(.horizontal, Theme.Layout.screenHMargin)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.immediately)
    }

    private var recentsMessage: LocalizedStringKey {
        targets.count > 1
            ? "Find sessions by their titles and messages on all your servers."
            : "Find sessions by their titles and messages across all of this server's folders."
    }

    @ViewBuilder
    private var recentsList: some View {
        if recents.isEmpty {
            EmptyStateView(
                icon: "magnifyingglass",
                title: "Search Sessions",
                message: recentsMessage
            )
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Recent")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.textSecondary)
                        Spacer()
                        Button("Clear") {
                            recents = []
                            RecentSearches.save([])
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.accent)
                    }
                    .padding(.horizontal, 2)
                    .padding(.bottom, 6)

                    ForEach(recents, id: \.self) { term in
                        Button {
                            model.query = term
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "clock.arrow.circlepath")
                                    .font(.caption)
                                    .foregroundStyle(Theme.textTertiary)
                                Text(term)
                                    .font(.body)
                                    .foregroundStyle(Theme.textPrimary)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Divider().overlay(Theme.hairline)
                    }
                }
                .padding(.horizontal, Theme.Layout.screenHMargin)
                .padding(.top, 8)
            }
            .scrollContentBackground(.hidden)
        }
    }

    // MARK: - Messages

    @ViewBuilder
    private func messagesSection(_ results: SearchResults) -> some View {
        SearchSectionHeader(title: "Messages")
        ForEach(results.messageGroups) { result in
            MessageHitCard(
                group: result.group,
                folderName: result.folderName,
                serverName: result.serverName,
                isSelected: result.id == markedKey,
                isExpanded: Binding(
                    get: { model.expandedGroups.contains(result.id) },
                    set: { expanded in
                        if expanded {
                            model.expandedGroups.insert(result.id)
                        } else {
                            model.expandedGroups.remove(result.id)
                        }
                    }
                ),
                onOpen: { open($0, on: result.server) }
            )
        }
        if results.messageGroups.isEmpty, !results.messagesPending, results.messageNotes.isEmpty {
            SearchNoteRow(text: "No messages match.")
        }
        ForEach(results.messageNotes) { note in
            SearchNoteRow(text: messagesFailedText(note, labelled: results.labelled),
                          symbol: "exclamationmark.triangle",
                          actionTitle: "Try Again") {
                model.retry(note.server, targets: targets)
            }
        }
        if results.messagesPending {
            SearchProgressRow(text: "Searching messages…")
        }
    }

    /// A server's message search failed while its titles came.
    private func messagesFailedText(_ note: SearchServerNote, labelled: Bool) -> LocalizedStringKey {
        labelled ? "Couldn’t search messages on \(note.serverName)." : "Couldn't search messages."
    }

    // MARK: - Opening

    private func open(_ row: SearchSessionResult) {
        recents = RecentSearches.record(model.shownTerm, in: recents)
        onOpen(row.id, nil)
    }

    /// A message hit: its session on its server, at that message.
    private func open(_ hit: MessageSearchHit, on server: UUID) {
        let term = model.shownTerm
        recents = RecentSearches.record(term, in: recents)
        onOpen(ServerSessionKey(server: server, conversationID: hit.conversationId),
               MessageSearch.jumpRequest(for: hit, query: term))
    }
}

extension SearchSessionResult {
    /// Where the row reads what waits on the user: the selected server's
    /// app-wide store, or nothing for another server's row (conversation
    /// ids are only unique on one server).
    var attention: SessionRowAttention { isOnSelectedServer ? .shared : .given(nil) }
}

// MARK: - The scope switch

/// "All Servers | <selected server>" above the search, with two or more
/// servers.
struct SearchScopeSwitch {
    let selectedServerName: String
    /// The chosen scope; setting it is remembered.
    let scope: Binding<SearchScope>
}

struct SearchScopePicker: View {
    let scopeSwitch: SearchScopeSwitch

    var body: some View {
        Picker("Search in", selection: scopeSwitch.scope) {
            Text("All Servers").tag(SearchScope.allServers)
            Text(verbatim: ActivitySwitcher.short(scopeSwitch.selectedServerName, limit: 20))
                .tag(SearchScope.selectedServer)
        }
        .pickerStyle(.segmented)
    }
}

// MARK: - Each server's state

/// Over the results: a note for each server whose search failed ("Mac not
/// reachable", with Try Again) and, while the others' results show, which
/// servers are still searched.
struct SearchServerStatus: View {
    let results: SearchResults
    let retry: (UUID) -> Void

    var body: some View {
        ForEach(results.notes) { note in
            SearchNoteRow(verbatim: SearchView.noteText(note),
                          symbol: note.failure == .unreachable ? "wifi.exclamationmark" : "exclamationmark.triangle",
                          actionTitle: "Try Again") {
                retry(note.server)
            }
        }
        if !results.pending.isEmpty {
            SearchProgressRow(text: "Searching \(results.pending.formatted(.list(type: .and)))…")
        }
    }
}

/// A quiet line with a small spinner: "Searching messages…", "Searching Mac…".
struct SearchProgressRow: View {
    let text: LocalizedStringKey

    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(text)
                .font(.footnote)
                .foregroundStyle(Theme.textTertiary)
        }
        .padding(.horizontal, 2)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Tiny local store for recent search terms (most recent first, capped).
enum RecentSearches {
    private static let key = "codeg.recentSearches.v1"
    private static let cap = 10

    static func load() -> [String] {
        UserDefaults.standard.stringArray(forKey: key) ?? []
    }

    static func save(_ terms: [String]) {
        UserDefaults.standard.set(terms, forKey: key)
    }

    /// Prepend a term (deduplicated, capped) and persist; returns the new list.
    static func record(_ term: String, in current: [String]) -> [String] {
        guard !term.isEmpty else { return current }
        var next = current.filter { $0.localizedCaseInsensitiveCompare(term) != .orderedSame }
        next.insert(term, at: 0)
        next = Array(next.prefix(cap))
        save(next)
        return next
    }
}
