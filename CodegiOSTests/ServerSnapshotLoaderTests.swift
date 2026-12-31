import XCTest
@testable import Codeg

/// Holds a fake load until the test releases it.
@MainActor
private final class LoadHold {
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private(set) var released = false

    func wait() async {
        if released { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        released = true
        let waiting = waiters
        waiters = []
        waiting.forEach { $0.resume() }
    }
}

@MainActor
private final class Counter {
    var value = 0
}

/// The lists of a server loaded once for everyone who asks at the same time
/// (``ServerSnapshotLoader``): loads on their way are joined, a recent one is
/// reused only when asked, observers see every load of their server, a
/// waiter that goes away leaves the load to the others, and a server that
/// doesn't answer is said within seconds. Also the event sockets' word that
/// nothing changed (``ServerChangeFeed``), which lets the Activity pulse skip
/// a reload, and the Chats list taking what the pulse loaded.
@MainActor
final class ServerSnapshotLoaderTests: XCTestCase {
    private let laptop = CodegClient(baseURL: URL(string: "http://laptop.test")!, token: "t",
                                     session: MockCodegServer.session)
    private let studio = CodegClient(baseURL: URL(string: "http://studio.test")!, token: "t",
                                     session: MockCodegServer.session)

    private static let loaded = ServerSnapshotLoad(folders: [], openFolders: [], conversations: [], message: nil,
                                                   cancelled: false)

    private func makeLoader(hold: LoadHold? = nil, calls: Counter, probe: Bool = true,
                            stallAfter: Duration = .seconds(3)) -> ServerSnapshotLoader {
        let result = ServerSnapshotLoaderTests.loaded
        return ServerSnapshotLoader(fetch: { _ in
            calls.value += 1
            await hold?.wait()
            return result
        }, probe: { _ in probe }, stallAfter: stallAfter)
    }

    // MARK: - Coalescing

    func testLoadsAtTheSameTimeShareOneRead() async {
        let hold = LoadHold()
        let calls = Counter()
        let loader = makeLoader(hold: hold, calls: calls)

        async let first = loader.load(client: laptop)
        async let second = loader.load(client: laptop)
        async let third = loader.load(client: laptop)
        let started = await eventually { calls.value == 1 }
        XCTAssertTrue(started)
        XCTAssertTrue(loader.isLoading(client: laptop))
        hold.release()
        let results = await [first, second, third]

        XCTAssertEqual(calls.value, 1, "one read for all three")
        XCTAssertTrue(results.allSatisfy { $0.anySucceeded && !$0.cancelled })
        XCTAssertFalse(loader.isLoading(client: laptop))
    }

    func testDifferentServersAreNeverShared() async {
        let calls = Counter()
        let loader = makeLoader(calls: calls)
        _ = await loader.load(client: laptop)
        _ = await loader.load(client: studio)
        XCTAssertEqual(calls.value, 2)
    }

    func testAFinishedLoadIsReusedOnlyWhenAskedAndRecent() async {
        let calls = Counter()
        let loader = makeLoader(calls: calls)
        _ = await loader.load(client: laptop)
        XCTAssertEqual(calls.value, 1)

        let reused = await loader.load(client: laptop, maxAge: 10)
        XCTAssertTrue(reused.anySucceeded)
        XCTAssertEqual(calls.value, 1, "a load a moment ago is taken as it is")

        _ = await loader.load(client: laptop)
        XCTAssertEqual(calls.value, 2, "without a max age the lists are read again")
        XCTAssertNotNil(loader.lastLoad(client: laptop))
    }

    func testAWaiterThatGoesAwayLeavesTheLoadToTheOthers() async {
        let hold = LoadHold()
        let calls = Counter()
        let loader = makeLoader(hold: hold, calls: calls)

        let leaving = Task { await loader.load(client: laptop) }
        let staying = Task { await loader.load(client: laptop) }
        _ = await eventually { calls.value == 1 }
        leaving.cancel()
        let left = await leaving.value
        XCTAssertTrue(left.cancelled, "the one that went away returns at once")

        hold.release()
        let stayed = await staying.value
        XCTAssertFalse(stayed.cancelled)
        XCTAssertTrue(stayed.anySucceeded)
        XCTAssertEqual(calls.value, 1)
    }

    // MARK: - Observers

    func testObserversSeeEveryLoadOfTheirServerOnly() async {
        let calls = Counter()
        let loader = makeLoader(calls: calls)
        var seen = 0
        let observation = loader.observe(laptop) { event in
            if case .loaded = event { seen += 1 }
        }
        _ = await loader.load(client: studio)
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(seen, 0)
        _ = await loader.load(client: laptop)
        let got = await eventually { seen == 1 }
        XCTAssertTrue(got)
        withExtendedLifetime(observation) {}
    }

    // MARK: - A server that doesn't answer

    /// Told after the caller had its lists, the caller took the news for a load
    /// of someone else's and put them over what the user had done since.
    func testObserversHearOfALoadBeforeItsCallerHasIt() async {
        let loader = makeLoader(calls: Counter())
        var order: [String] = []
        let observation = loader.observe(laptop) { _ in order.append("announced") }
        for _ in 0..<20 {
            order = []
            _ = await loader.load(client: laptop)
            order.append("returned")
            for _ in 0..<5 { await Task.yield() }
            XCTAssertEqual(order, ["announced", "returned"])
        }
        withExtendedLifetime(observation) {}
    }

    func testAServerThatDoesNotAnswerIsSaidWithinSecondsWhileTheLoadGoesOn() async {
        let hold = LoadHold()
        let calls = Counter()
        let loader = makeLoader(hold: hold, calls: calls, probe: false, stallAfter: .milliseconds(50))
        var unanswered = false
        var loaded = false
        let observation = loader.observe(laptop) { event in
            switch event {
            case .unanswered: unanswered = true
            case .loaded: loaded = true
            }
        }
        let load = Task { await loader.load(client: laptop) }

        let said = await eventually(timeout: 2) { unanswered }
        XCTAssertTrue(said)
        XCTAssertFalse(loaded, "the load itself is still on its way")
        hold.release()
        _ = await load.value
        let done = await eventually { loaded }
        XCTAssertTrue(done)
        withExtendedLifetime(observation) {}
    }

    func testAServerThatAnswersItsProbeIsNotCalledUnreachable() async {
        let hold = LoadHold()
        let calls = Counter()
        let loader = makeLoader(hold: hold, calls: calls, probe: true, stallAfter: .milliseconds(20))
        var unanswered = false
        let observation = loader.observe(laptop) { event in
            if case .unanswered = event { unanswered = true }
        }
        let load = Task { await loader.load(client: laptop) }
        try? await Task.sleep(for: .milliseconds(200))
        hold.release()
        _ = await load.value
        XCTAssertFalse(unanswered, "slow but there")
        withExtendedLifetime(observation) {}
    }

    // MARK: - What the sockets say changed

    func testTheFeedVouchesOnlyForAStretchASocketCoveredWithoutAChange() {
        var now: TimeInterval = 0
        let feed = ServerChangeFeed(clock: { now })
        let url = laptop.baseURL
        let socket = ObjectIdentifier(NSObject())
        XCTAssertFalse(feed.quiet(since: 0, baseURL: url), "no socket, no word")

        feed.socketReady(socket, baseURL: url)
        now = 1
        XCTAssertTrue(feed.quiet(since: 1, baseURL: url))

        now = 2
        feed.received(channel: "conversation://changed", from: url)
        XCTAssertFalse(feed.quiet(since: 1, baseURL: url), "a session changed after that")
        XCTAssertTrue(feed.quiet(since: 3, baseURL: url))

        feed.received(channel: "app://pending-items", from: url)
        XCTAssertTrue(feed.quiet(since: 3, baseURL: url), "not something the lists show")

        now = 4
        feed.socketGone(socket, baseURL: url)
        XCTAssertFalse(feed.quiet(since: 3, baseURL: url), "nothing listens now")

        now = 5
        feed.socketReady(socket, baseURL: url)
        XCTAssertFalse(feed.quiet(since: 3, baseURL: url), "a gap in between")
        XCTAssertTrue(feed.quiet(since: 5, baseURL: url))

        now = 6
        feed.received(channel: "__resync__", from: url)
        XCTAssertFalse(feed.quiet(since: 5, baseURL: url), "a socket that fell behind")
    }

    func testListChangesAreRoutedOffTheSocketWithoutTheirPayload() {
        let frame = #"{"channel": "conversation://changed", "payload": {"kind": "status", "id": 7, "status": "in_progress"}}"#
        let routed = EventStream.route(Data(frame.utf8))
        XCTAssertTrue(routed.frames.isEmpty)
        XCTAssertEqual(routed.global?.channel, "conversation://changed")

        let other = #"{"channel": "terminal://exit", "payload": {}}"#
        XCTAssertNil(EventStream.route(Data(other.utf8)).global)
    }

    // MARK: - The Activity pulse and the Chats list

    private func listServer(_ titles: [String]) -> MockCodegServer {
        let server = MockCodegServer()
        setSessions(titles, on: server)
        server.on("list_open_folder_details") { _ in .body("[]") }
        server.on("list_conversation_attention") { _ in .body("[]") }
        server.on("list_folder_groups") { _ in .body("[]") }
        return server
    }

    private func setSessions(_ titles: [String], on server: MockCodegServer) {
        let items = titles.enumerated().map { index, title in
            """
            {"id": \(index + 1), "folder_id": 1, "title": "\(title)", "agent_type": "claude_code",
             "status": "completed", "message_count": 4, "created_at": "2026-11-01T08:00:00Z",
             "updated_at": "2026-11-01T09:00:00Z", "turn_state": null}
            """
        }
        let body = "[" + items.joined(separator: ", ") + "]"
        server.on("list_all_conversations") { _ in .body(body) }
    }

    func testThePulseSkipsAReloadWhileTheSocketSaysNothingChanged() async {
        let server = listServer(["Fix the build"])
        var now: TimeInterval = 0
        let feed = ServerChangeFeed(clock: { now })
        let activity = ActivityModel()
        activity.loader = ServerSnapshotLoader()
        activity.changeFeed = feed
        let client = server.client

        feed.socketReady(ObjectIdentifier(activity), baseURL: client.baseURL)
        now = 1
        await activity.refresh(client: client)
        XCTAssertTrue(activity.hasLoaded)
        XCTAssertTrue(activity.reloadCanWait(client: client), "a socket has been open since, and said nothing")
        XCTAssertFalse(activity.reloadCanWait(client: client, now: Date().addingTimeInterval(200)),
                       "not for longer than a couple of minutes")

        now = 2
        feed.received(channel: "conversation://changed", from: client.baseURL)
        XCTAssertFalse(activity.reloadCanWait(client: client), "a session changed")

        now = 3
        await activity.refresh(client: client)
        XCTAssertTrue(activity.reloadCanWait(client: client))
        feed.socketGone(ObjectIdentifier(activity), baseURL: client.baseURL)
        XCTAssertFalse(activity.reloadCanWait(client: client), "no socket to say")
    }

    func testThePulseLoopReadsTheListsOnceWhileNothingChanges() async {
        let server = listServer(["Fix the build"])
        let feed = ServerChangeFeed()
        let activity = ActivityModel()
        activity.loader = ServerSnapshotLoader()
        activity.changeFeed = feed
        let client = server.client
        feed.socketReady(ObjectIdentifier(activity), baseURL: client.baseURL)

        let pulse = Task { await activity.autoRefresh(client: client, interval: .milliseconds(40)) }
        let skipped = await eventually { activity.skippedReloads >= 3 }
        XCTAssertTrue(skipped)
        XCTAssertEqual(server.calls("list_all_conversations").count, 1, "read once")

        setSessions(["Fix the build", "Ship it"], on: server)
        feed.received(channel: "conversation://changed", from: client.baseURL)
        let reloaded = await eventually { activity.conversations.count == 2 }
        XCTAssertTrue(reloaded, "a change reloads at the next tick")
        pulse.cancel()
    }

    func testWithoutAFeedThePulseReloadsEveryTime() async {
        let server = listServer(["Fix the build"])
        let activity = ActivityModel()
        activity.loader = ServerSnapshotLoader()
        let pulse = Task { await activity.autoRefresh(client: server.client, interval: .milliseconds(30)) }
        let reloaded = await eventually { server.calls("list_all_conversations").count >= 3 }
        XCTAssertTrue(reloaded)
        XCTAssertEqual(activity.skippedReloads, 0)
        pulse.cancel()
    }

    func testThePulseAndTheChatsListShareOneLoad() async {
        let server = listServer(["Fix the build"])
        let gate = ReplyGate()
        server.on("list_all_conversations") { _ in
            .held(gate, .body(#"[{"id": 1, "folder_id": 1, "title": "Fix the build", "agent_type": "claude_code", "status": "completed", "message_count": 4, "created_at": "2026-11-01T08:00:00Z", "updated_at": "2026-11-01T09:00:00Z", "turn_state": null}]"#))
        }
        let shared = ServerSnapshotLoader()
        let activity = ActivityModel()
        activity.loader = shared
        let list = SessionListViewModel(client: server.client)
        list.loader = shared
        let client = server.client

        async let pulse: Void = activity.refresh(client: client)
        async let chats: Void = list.refresh()
        _ = await eventually { server.calls("list_all_conversations").count == 1 }
        try? await Task.sleep(for: .milliseconds(100))
        gate.open()
        _ = await (pulse, chats)

        XCTAssertEqual(server.calls("list_all_conversations").count, 1, "one read for both")
        XCTAssertEqual(server.calls("list_folder_groups").count, 1)
        XCTAssertEqual(activity.conversations.count, 1)
        XCTAssertEqual(list.conversations.count, 1)
    }

    func testTheChatsListShowsWhatThePulseLoadedWithoutReadingItself() async {
        let server = listServer(["Fix the build"])
        let shared = ServerSnapshotLoader()
        let activity = ActivityModel()
        activity.loader = shared
        let list = SessionListViewModel(client: server.client)
        list.loader = shared
        let client = server.client

        await list.reload(client: client)
        XCTAssertEqual(list.conversations.map(\.id), [1])
        XCTAssertEqual(server.calls("list_all_conversations").count, 1)

        setSessions(["Fix the build", "Ship it"], on: server)
        await activity.refresh(client: client)
        let followed = await eventually { list.conversations.count == 2 }
        XCTAssertTrue(followed, "the list took the pulse's load")
        XCTAssertEqual(server.calls("list_all_conversations").count, 2, "and read nothing itself")

        // Shown again a moment later: the recent load is taken as it is.
        await list.reload(client: client)
        XCTAssertEqual(server.calls("list_all_conversations").count, 2)
    }

    func testAnUnansweringServerIsShownAsSuchInsteadOfASpinner() async {
        let hold = LoadHold()
        let calls = Counter()
        let shared = makeLoader(hold: hold, calls: calls, probe: false, stallAfter: .milliseconds(50))
        let activity = ActivityModel()
        activity.loader = shared
        let list = SessionListViewModel(client: laptop)
        list.loader = shared

        let pulse = Task { await activity.refresh(client: laptop) }
        let chats = Task { await list.load() }
        let said = await eventually(timeout: 2) { activity.serverUnreachable && list.serverUnreachable }
        XCTAssertTrue(said)
        XCTAssertFalse(activity.hasLoaded)
        XCTAssertNotNil(activity.error, "said in place of the spinner")
        XCTAssertNotNil(activity.failingSince)

        hold.release()
        _ = await (pulse.value, chats.value)
        XCTAssertFalse(activity.serverUnreachable, "it answered after all")
        XCTAssertFalse(list.serverUnreachable)
        XCTAssertTrue(list.hasLoaded)
    }
}

/// All Servers' pull to refresh waits for the selected server and only a few
/// seconds for the others, which update when they answer; a selected server
/// that doesn't answer brings up the servers that do, to switch to with a
/// tap, and the app never switches by itself.
@MainActor
final class ServerFallbackTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!
    private let box = ServerProfile(name: "Box", urlString: "http://box.test")
    private let mac = ServerProfile(name: "Mac", urlString: "http://mac.test")
    private let studio = ServerProfile(name: "Studio", urlString: "http://studio.test")

    override func setUp() async throws {
        suite = "server-fallback-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        AttentionStore.shared.clear()
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        AttentionStore.shared.clear()
    }

    private func listServer() -> MockCodegServer {
        let server = MockCodegServer()
        server.on("list_all_conversations") { _ in
            .body(#"[{"id": 1, "folder_id": 1, "title": "Fix the build", "agent_type": "claude_code", "status": "completed", "message_count": 4, "created_at": "2026-11-01T08:00:00Z", "updated_at": "2026-11-01T09:00:00Z", "turn_state": null}]"#)
        }
        server.on("list_open_folder_details") { _ in .body("[]") }
        server.on("list_conversation_attention") { _ in .body("[]") }
        server.on("list_folder_groups") { _ in .body("[]") }
        return server
    }

    private func makeApp(_ mocks: [UUID: MockCodegServer], selected: ServerProfile) -> AppModel {
        defaults.set(try? JSONEncoder().encode([box, mac, studio]), forKey: ServerStore.storageKey)
        defaults.set(selected.id.uuidString, forKey: "codeg.lastSelectedServerID")
        let store = ServerStore(defaults: defaults)
        store.clientFactory = { profile in mocks[profile.id]?.client }
        let app = AppModel(serverStore: store, defaults: defaults, transcriptCache: nil)
        app.setLayout(compact: true, initial: true)
        return app
    }

    func testThePullWaitsOnlyAFewSecondsForTheOtherServers() async {
        let selected = listServer()
        let asleep = listServer()
        let gate = ReplyGate()
        for path in ["list_all_conversations", "list_open_folder_details", "list_all_folder_details",
                     "list_conversation_attention", "list_folder_groups"] {
            asleep.on(path) { _ in .held(gate, .body("[]")) }
        }
        let quick = listServer()
        let app = makeApp([box.id: selected, mac.id: asleep, studio.id: quick], selected: box)
        app.otherServersRefreshCap = .seconds(1)

        let start = Date()
        await app.refreshAllServersActivity()
        let took = Date().timeIntervalSince(start)

        XCTAssertLessThan(took, 5, "the pull didn't wait for the server that is asleep")
        XCTAssertTrue(app.activity.hasLoaded, "the selected server was waited for")
        XCTAssertTrue(app.allServers.model(for: studio.id).hasLoaded, "a quick one made it in time")
        XCTAssertFalse(app.allServers.model(for: mac.id).hasLoaded)

        gate.open()
        let late = await eventually { app.allServers.model(for: self.mac.id).hasLoaded }
        XCTAssertTrue(late, "its rows come when it answers")
    }

    func testAnUnansweringSelectedServerOffersTheServersThatAnswerWithoutSwitching() async {
        let mocks = [box.id: listServer(), mac.id: listServer(), studio.id: listServer()]
        let app = makeApp(mocks, selected: mac)
        let studioHost = mocks[studio.id]!.host
        app.serverAnswers = { client in client.baseURL.host == studioHost }
        let hold = LoadHold()
        app.activity.loader = ServerSnapshotLoader(fetch: { _ in
            await hold.wait()
            return ServerSnapshotLoad(folders: nil, openFolders: nil, conversations: nil, message: "down",
                                      cancelled: false, unreachable: true)
        }, probe: { _ in false }, stallAfter: .milliseconds(50))

        let pulse = Task { await app.activity.refresh(client: app.selectedClient()) }
        let offered = await eventually(timeout: 3) { app.reachableAlternatives.map(\.id) == [self.studio.id] }
        XCTAssertTrue(offered, "the server that answers is offered")
        XCTAssertTrue(app.activity.serverUnreachable)
        XCTAssertEqual(app.selectedServerID, mac.id, "never switched by itself")

        hold.release()
        _ = await pulse.value
        // Switching is the user's tap.
        app.selectedServerID = studio.id
        XCTAssertTrue(app.reachableAlternatives.isEmpty)
    }
}
