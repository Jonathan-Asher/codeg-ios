import SwiftUI

/// The Sessions tab (the iPhone's Chats tab, and the iPad's content column
/// for Chats): one page per space of every saved server, side by side in
/// the servers' order, each server's spaces in their own order. A server
/// without spaces has one page with its whole list.
///
/// Swiping follows the finger 1:1 and settles on the next page past 35% of
/// the width or on a flick (``SpacePagingBehavior``); the backdrop takes
/// each space's color and blends between two while a swipe crosses. The
/// title names the space and its server and opens the space list; the dots
/// under it go to a page and carry a badge where a session waits for you.
/// Every page renders from memory (``SpacesModel``), so a swipe never shows
/// a loader: what changed arrives in the background.
struct SpacesHomeView: View {
    let app: AppModel
    /// Pairs a folder card with the group list it opens (zoom transition).
    let cardNamespace: Namespace.ID
    /// The iPad's content column: a filter field over the shown server's
    /// sessions.
    var showsFilter = false

    @State private var position: SpacePageKey?
    /// A page to scroll to that the finger didn't choose, for the scroll
    /// view's reader (with a counter, so the same page asked twice scrolls).
    @State private var placement: Placement?
    @State private var pager = SpacePagerState()
    @State private var tracker = SpaceSwipeTracker()
    @State private var searchText = ""
    /// The safe area the pages keep clear of themselves (they run under the
    /// tab bar and, in landscape, the sides).
    @State private var insets = EdgeInsets()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme

    init(app: AppModel, cardNamespace: Namespace.ID, showsFilter: Bool = false) {
        self.app = app
        self.cardNamespace = cardNamespace
        self.showsFilter = showsFilter
        // The scroll starts on the remembered page: set before the first
        // layout, so the pager never shows (and settles on) the first page
        // on its way there.
        let key = app.spaces.shownKey
        _position = State(initialValue: key)
        let index = key.flatMap { key in app.spaces.pages.firstIndex { $0.key == key } } ?? 0
        let pager = SpacePagerState()
        pager.place(at: index)
        _pager = State(initialValue: pager)
    }

    private var spaces: SpacesModel { app.spaces }

    var body: some View {
        if showsFilter {
            main.searchable(text: $searchText, prompt: "Filter sessions")
        } else {
            main
        }
    }

    private var searching: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var main: some View {
        let pages = spaces.pages
        let badges = spaces.badges(for: pages)
        return ZStack {
            SpacePagerBackdrop(pages: pages, pager: pager)
            if searching, let page = shownPage(pages), let list = spaces.listModel(for: page.server) {
                ScrollView {
                    SessionFilterResults(
                        viewModel: list, searchText: searchText, markedID: app.markedConversationID,
                        attention: { conv in rowAttention(page.server.id, conv) },
                        offersSessionActions: page.server.id == app.selectedServerID,
                        onOpen: { app.openFromSpace(page, conversationID: $0) }
                    )
                    .padding(.vertical, Theme.Layout.screenTopInset)
                }
                .scrollDismissesKeyboard(.immediately)
            } else if pages.isEmpty {
                // No server saved (the last one was just removed): server
                // management lives in the space list, which needs one, so
                // it's offered right here.
                ColumnPlaceholder(
                    icon: "bubble.left.and.bubble.right",
                    title: "No Server",
                    message: "Add a codeg server to see its spaces and sessions.",
                    actionTitle: "Manage Servers",
                    action: { app.serversSheetPresented = true }
                )
            } else {
                pagerView(pages)
            }
        }
        .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { insets = $0 }
        .safeAreaInset(edge: .top, spacing: 0) {
            if pages.count > 1, !searching {
                SpaceDotsBar(pages: pages, pager: pager, badges: badges) { page in
                    spaces.show(page.key)
                }
            }
        }
        .connectionCapsule()
        .navigationTitle("")
        .toolbarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                SpaceTitleButton(pages: pages, pager: pager) { spaces.listPresented = true }
            }
            .sharedBackgroundVisibility(.hidden)
            ToolbarItem(placement: .topBarTrailing) {
                NewTaskButton(pages: pages, pager: pager) { page in spaces.startNewSession(from: page) }
            }
        }
        .task {
            spaces.loadLists()
            place(pages, at: spaces.shownKey, animated: false)
            if let key = spaces.shownKey { spaces.settle(on: key) }
            await spaces.refreshAll()
        }
        .task(id: scenePhase == .active) {
            guard scenePhase == .active else { return }
            await spaces.pulse()
        }
        .onChange(of: scenePhase) { old, phase in
            if phase == .active, old == .background { Task { await spaces.refreshAll() } }
        }
        .onChange(of: spaces.jumpRequest?.serial) { _, _ in
            guard let jump = spaces.jumpRequest else { return }
            place(spaces.pages, at: jump.key, animated: jump.animated)
        }
        .onChange(of: pages.map(\.key)) { _, keys in
            // A page came or went (spaces loaded, a space deleted): the one
            // shown stays; one that's gone gives way to where it went.
            if let position, keys.contains(position) { return }
            place(spaces.pages, at: spaces.shownKey, animated: false)
        }
        .modifier(SpaceSheets(app: app))
    }

    private func shownPage(_ pages: [SpacePage]) -> SpacePage? {
        let index = min(max(0, pager.visibleIndex), max(0, pages.count - 1))
        return pages.indices.contains(index) ? pages[index] : nil
    }

    private func rowAttention(_ server: UUID, _ conversation: ConversationSummary) -> SessionRowAttention {
        server == app.selectedServerID ? .shared : .given(spaces.attention(server, conversation.id))
    }

    /// Scroll to `key` (no finger: a dot, the space list, another server
    /// selected elsewhere).
    private func place(_ pages: [SpacePage], at key: SpacePageKey?, animated: Bool) {
        guard let key, let index = pages.firstIndex(where: { $0.key == key }) else { return }
        if animated {
            withAnimation(.smooth(duration: 0.38)) { position = key }
        } else {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { position = key }
            pager.place(at: index)
        }
        placement = Placement(key: key, animated: animated, serial: (placement?.serial ?? 0) + 1)
    }

    struct Placement: Equatable {
        let key: SpacePageKey
        let animated: Bool
        let serial: Int
    }

    /// Scroll the pager to `key` through its reader: what a dot, the space
    /// list, a server picked elsewhere and the page remembered at launch
    /// use. (The scroll position binding alone left the pager on its first
    /// page when it was set before the first layout.)
    private func scroll(_ proxy: ScrollViewProxy, to key: SpacePageKey, animated: Bool) {
        if animated {
            withAnimation(.smooth(duration: 0.38)) { proxy.scrollTo(key, anchor: .leading) }
        } else {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { proxy.scrollTo(key, anchor: .leading) }
        }
    }

    private func pagerView(_ pages: [SpacePage]) -> some View {
        ScrollViewReader { proxy in
            pagerScroll(pages)
                .onAppear {
                    guard let key = spaces.shownKey else { return }
                    scroll(proxy, to: key, animated: false)
                    // Once more after the first layout pass has sized the pages.
                    DispatchQueue.main.async { scroll(proxy, to: key, animated: false) }
                }
                .onChange(of: placement) { _, placement in
                    guard let placement else { return }
                    scroll(proxy, to: placement.key, animated: placement.animated)
                }
        }
    }

    private func pagerScroll(_ pages: [SpacePage]) -> some View {
        ScrollView(.horizontal) {
            // Every page is made up front (not lazily), so the neighbours of
            // the page shown are already laid out when a swipe reveals them.
            // A page's rows are lazy, so each builds only what its own screen
            // shows.
            HStack(spacing: 0) {
                ForEach(pages) { page in
                    SpacePageView(page: page, app: app, cardNamespace: cardNamespace, insets: insets)
                        .containerRelativeFrame(.horizontal)
                }
            }
            .scrollTargetLayout()
        }
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(SpacePagingBehavior(tracker: tracker, count: pages.count))
        .scrollPosition(id: $position)
        .scrollBounceBehavior(.always, axes: .horizontal)
        .ignoresSafeArea(.container, edges: [.bottom, .horizontal])
        .onScrollGeometryChange(for: SpaceScrollMetrics.self) { geo in
            SpaceScrollMetrics(offset: Double(geo.contentOffset.x + geo.contentInsets.leading),
                               width: Double(geo.containerSize.width))
        } action: { _, metrics in
            pager.update(offset: metrics.offset, width: metrics.width)
            tracker.moved(offset: metrics.offset)
        }
        .onScrollPhaseChange { old, phase, context in
            switch phase {
            case .tracking, .interacting:
                if old == .idle || old == .animating {
                    let geometry = context.geometry
                    tracker.began(offset: Double(geometry.contentOffset.x + geometry.contentInsets.leading),
                                  width: Double(geometry.containerSize.width))
                }
            case .idle:
                tracker.ended()
                // Where the scroll actually rests (not the last frame's
                // reading, which may predate a jump).
                let geometry = context.geometry
                let width = Double(geometry.containerSize.width)
                guard width > 0 else { return }
                let offset = Double(geometry.contentOffset.x + geometry.contentInsets.leading)
                pager.update(offset: offset, width: width)
                settle(pages)
            default:
                break
            }
        }
    }

    /// The scroll came to rest: the page it rests on is the one shown (and
    /// its server the selected one).
    private func settle(_ pages: [SpacePage]) {
        let index = min(max(0, pager.visibleIndex), max(0, pages.count - 1))
        guard pages.indices.contains(index) else { return }
        let key = pages[index].key
        if position != key { position = key }
        spaces.settle(on: key)
    }
}

/// The compose button, in the shown page's accent: a new task, added to
/// the shown space once it exists.
private struct NewTaskButton: View {
    let pages: [SpacePage]
    let pager: SpacePagerState
    let action: (SpacePage) -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let index = min(max(0, pager.visibleIndex), max(0, pages.count - 1))
        let page = pages.indices.contains(index) ? pages[index] : nil
        Button {
            if let page { action(page) }
        } label: {
            Image(systemName: "square.and.pencil")
        }
        .tint(SpaceAccent.color(page, scheme: colorScheme))
        .disabled(page == nil)
        .accessibilityLabel("New Task")
        .accessibilityHint(page?.space.map { Text("Adds it to \($0.name)") } ?? Text(""))
    }
}
