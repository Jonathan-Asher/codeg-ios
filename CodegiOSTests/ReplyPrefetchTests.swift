import XCTest
@testable import Codeg

/// Reply prefetch, against a mock server with the turn-window protocol and
/// scripted event sockets: a push that wakes the app in the background
/// brings a finished turn's reply into the kept session screen, or into the
/// session's saved transcript when no screen keeps it, reading only what
/// changed; the screen then shows it on return without "Updating…". What
/// it can't do safely (a turn the server still runs, a locked phone's saved
/// copy, an older server, a push in the foreground or of another kind) is
/// left as it was. And the app's first moments in the background finish a
/// turn that streams on screen.
@MainActor
final class ReplyPrefetchTests: XCTestCase {
    private var server: MockCodegServer!
    private var transcript: WindowedTranscriptServer!
    private var models: [SessionDetailViewModel] = []
    private var cacheRoot: URL!
    private let profile = ServerProfile(name: "Box", urlString: "http://box.test")
    private static let serverID = "srv-box"
    private static let reply = "The reset handler kept the old token; it is cleared now."

    override func setUp() async throws {
        server = MockCodegServer()
        cacheRoot = FileManager.default.temporaryDirectory.appendingPathComponent("rp-\(UUID().uuidString)")
        OutboxStore.rootOverride = FileManager.default.temporaryDirectory
            .appendingPathComponent("outbox-\(UUID().uuidString)", isDirectory: true)
        AttentionStore.shared.set(nil, for: Fixtures.conversationID)
        UserDefaults.standard.removeObject(forKey: ReplyPrefetch.enabledKey)
    }

    override func tearDown() async throws {
        models.forEach { $0.teardown() }
        models = []
        server = nil
        transcript = nil
        try? FileManager.default.removeItem(at: cacheRoot)
        if let root = OutboxStore.rootOverride { try? FileManager.default.removeItem(at: root) }
        OutboxStore.rootOverride = nil
        UserDefaults.standard.removeObject(forKey: ReplyPrefetch.enabledKey)
    }

    // MARK: - Helpers

    private func online() -> ConnectivityMonitor {
        let monitor = ConnectivityMonitor(source: nil)
        monitor.apply(NetworkPath(status: .satisfied, interfaces: ["wifi"]))
        return monitor
    }

    /// The window's store, whose models take their sockets from `factory`.
    private func makeStore(_ factory: StreamFactory, cache: TranscriptCache? = nil) -> SessionModelStore {
        let store = SessionModelStore()
        store.transcriptCache = cache
        let monitor = online()
        store.makeModel = { [weak self] client, id, cache in
            let model = SessionDetailViewModel(client: client, conversationID: id,
                                               makeEventStream: { _ in factory.make() }, transcriptCache: cache,
                                               connectivity: monitor)
            self?.models.append(model)
            return model
        }
        return store
    }

    private func makePrefetch(stores: [SessionModelStore], cache: TranscriptCache? = nil,
                              locked: Bool = false) -> ReplyPrefetch {
        let prefetch = ReplyPrefetch()
        prefetch.stores = { stores }
        prefetch.cache = cache
        prefetch.protectedDataAvailable = { !locked }
        let profile = self.profile
        prefetch.savedServers = { [profile, ServerProfile(name: "Mac", urlString: "http://mac.test")] }
        prefetch.recordedServerIDs = { [profile.id: Self.serverID] }
        let client = server.client
        prefetch.makeClient = { _ in client }
        return prefetch
    }

    private func push(_ kind: String = "turn_finished", server serverID: String = ReplyPrefetchTests.serverID,
                      conversation: Int? = Fixtures.conversationID) -> PushPayload? {
        var info: [AnyHashable: Any] = ["kind": kind, "server_id": serverID, "alert_id": "a1",
                                        "aps": ["content-available": 1]]
        if let conversation { info["conversation_id"] = conversation }
        return PushPayload(userInfo: info)
    }

    /// A session of `count` turns whose last prompt the agent is answering,
    /// open on a screen that streams the reply.
    private func streamingSession(_ store: SessionModelStore, _ factory: StreamFactory) async -> SessionDetailViewModel {
        transcript = WindowedTranscriptServer(count: 20)
        transcript.write([(role: "user", text: "Why does the login fail after a password reset?")])
        transcript.status = "in_progress"
        transcript.install(on: server)
        server.on("acp_find_connection_for_conversation") { _ in .body(Fixtures.connectionInfo) }
        let model = store.model(server: profile, client: server.client, conversationID: Fixtures.conversationID)
        await model.load()
        let live = await eventually { model.isInFlight }
        XCTAssertTrue(live, "the reply streams on screen")
        return model
    }

    /// An idle session of `count` turns, open on a screen.
    private func idleSession(_ store: SessionModelStore, count: Int = 30) async -> SessionDetailViewModel {
        transcript = WindowedTranscriptServer(count: count)
        transcript.install(on: server)
        let model = store.model(server: profile, client: server.client, conversationID: Fixtures.conversationID)
        await model.load()
        XCTAssertEqual(model.phase, .loaded)
        return model
    }

    private func streamingFactory() -> StreamFactory {
        StreamFactory([.attach(Fixtures.snapshot(status: "prompting", liveText: "Looking at the reset handler."))],
                      fallback: .attach(Fixtures.snapshot(status: "connected")))
    }

    /// What was asked of the server, without the home directory: opening a
    /// session looks that up beside its load, so it can arrive at any time.
    private var reads: [String] { server.paths.filter { $0 != "get_home_directory" } }

    private func windowRequests() -> [[String: Any]] {
        server.calls("get_folder_conversation").map(\.body)
    }

    private static func text(_ turn: MessageTurn?) -> String? {
        turn.map { $0.blocks.compactMap { if case .text(let t) = $0 { return t } else { return nil } }.joined() }
    }

    // MARK: - A kept session screen

    func testAPushSettlesATurnTheScreenStillShowsRunningWithOneReadAndNoSocket() async {
        let factory = streamingFactory()
        let store = makeStore(factory)
        let model = await streamingSession(store, factory)
        let heldEnd = model.turnsOffset + model.turns.count
        XCTAssertEqual(heldEnd, 21)

        // While the app is away, the turn ends.
        transcript.write([(role: "assistant", text: Self.reply)])
        transcript.status = "pending_review"
        let reads = windowRequests().count
        let outcome = await makePrefetch(stores: [store]).handle(push(), appActive: false)

        XCTAssertEqual(outcome, .screen)
        XCTAssertFalse(model.isInFlight)
        XCTAssertNil(model.liveTurn)
        XCTAssertFalse(model.isReceivingReply)
        XCTAssertEqual(Self.text(model.turns.last), Self.reply)
        XCTAssertEqual(model.turnsOffset + model.turns.count, 22)
        let asked = Array(windowRequests().dropFirst(reads))
        XCTAssertEqual(asked.count, 1, "one read")
        XCTAssertEqual(asked.first?["fromIndex"] as? Int, heldEnd - TranscriptSync.liveOverlap, "only what changed")
        XCTAssertEqual(factory.opened.count, 1, "no new socket")

        // Back in the app: the reply is on screen in the first frame, and the
        // check with the server goes without "Updating…".
        let gate = ReplyGate()
        let transcript = self.transcript!
        server.on("get_folder_conversation") { call in
            .held(gate, .body(transcript.detail(call.body, id: Fixtures.conversationID)))
        }
        let back = Task { await model.refreshOnForeground() }
        let checking = await eventually { self.windowRequests().count > reads + 1 }
        XCTAssertTrue(checking)
        XCTAssertEqual(model.freshness, .current, "no Updating… over a copy read after the turn ended")
        XCTAssertEqual(Self.text(model.turns.last), Self.reply)
        gate.open()
        await back.value
        XCTAssertEqual(model.freshness, .current)
        XCTAssertEqual(Self.text(model.turns.last), Self.reply)

        // The next return checks as before.
        let gate2 = ReplyGate()
        server.on("get_folder_conversation") { call in
            .held(gate2, .body(transcript.detail(call.body, id: Fixtures.conversationID)))
        }
        let again = Task { await model.refreshOnForeground() }
        let updating = await eventually { model.freshness == .updating }
        XCTAssertTrue(updating, "only the return right after the catch-up is quiet")
        gate2.open()
        await again.value
    }

    func testAPushWhileTheServerStillRunsTheTurnLeavesItStreaming() async {
        let factory = streamingFactory()
        let store = makeStore(factory)
        let model = await streamingSession(store, factory)

        // The agent wrote part of its reply; the turn goes on.
        transcript.write([(role: "assistant", text: "Looking at the reset handler.")])
        let outcome = await makePrefetch(stores: [store]).handle(push(), appActive: false)

        XCTAssertEqual(outcome, .nothing)
        XCTAssertTrue(model.isInFlight, "the turn still runs on screen")
        XCTAssertNotNil(model.liveTurn)
    }

    func testAPushBringsWhatChangedIntoAnIdleScreen() async {
        let store = makeStore(StreamFactory([]))
        let model = await idleSession(store)
        let reads = windowRequests().count

        // A turn ran from the desktop while the app was away.
        transcript.write([(role: "user", text: "And the logout?"), (role: "assistant", text: "Fixed as well.")])
        let outcome = await makePrefetch(stores: [store]).handle(push(), appActive: false)

        XCTAssertEqual(outcome, .screen)
        XCTAssertEqual(model.turnsOffset + model.turns.count, 32)
        XCTAssertEqual(Self.text(model.turns.last), "Fixed as well.")
        let asked = Array(windowRequests().dropFirst(reads))
        XCTAssertEqual(asked.count, 1)
        XCTAssertEqual(asked.first?["fromIndex"] as? Int, 30 - TranscriptSync.liveOverlap)
    }

    func testAPushSavesWhatTheKeptScreenNowShows() async {
        let cache = TranscriptCache(root: cacheRoot)
        let store = makeStore(StreamFactory([]), cache: cache)
        let model = await idleSession(store)
        transcript.write([(role: "user", text: "And the logout?"), (role: "assistant", text: "Fixed as well.")])

        let outcome = await makePrefetch(stores: [store], cache: cache).handle(push(), appActive: false)

        XCTAssertEqual(outcome, .screen)
        let key = TranscriptCache.serverKey(for: server.client)
        let saved = await cache.load(serverKey: key, conversationID: Fixtures.conversationID)
        XCTAssertEqual(Self.text(saved?.turns.last), "Fixed as well.", "saved before the push's time ends")
        XCTAssertEqual(saved?.window.end, model.turnsOffset + model.turns.count)
    }

    // MARK: - A saved transcript

    private func saveCopy(_ cache: TranscriptCache, legacy: Bool = false) async throws {
        transcript = WindowedTranscriptServer(count: 200)
        transcript.legacy = legacy
        transcript.install(on: server)
        let first = try await TranscriptSync.fetch(client: server.client, id: Fixtures.conversationID, held: nil,
                                                   overlap: 0)
        await cache.save(CachedTranscript(
            conversationID: Fixtures.conversationID, savedAt: Date(), summary: first.detail.summary,
            selectorState: first.detail.summary.selectorState, sessionStats: nil, folder: nil,
            turnsOffset: first.window.offset, prefixHash: first.window.prefixHash, turnsTotal: first.window.total,
            turns: first.window.turns
        ), serverKey: TranscriptCache.serverKey(for: server.client))
    }

    func testAPushRefreshesTheSavedCopyOfASessionNoScreenKeeps() async throws {
        let cache = TranscriptCache(root: cacheRoot)
        try await saveCopy(cache)
        let key = TranscriptCache.serverKey(for: server.client)
        transcript.write([(role: "user", text: "And the logout?"), (role: "assistant", text: "Fixed as well.")])
        let reads = windowRequests().count

        let outcome = await makePrefetch(stores: [makeStore(StreamFactory([]))], cache: cache)
            .handle(push(), appActive: false)

        XCTAssertEqual(outcome, .saved)
        let saved = await cache.load(serverKey: key, conversationID: Fixtures.conversationID)
        XCTAssertEqual(saved?.window.end, 202)
        XCTAssertEqual(Self.text(saved?.turns.last), "Fixed as well.")
        let asked = Array(windowRequests().dropFirst(reads))
        XCTAssertEqual(asked.count, 1)
        XCTAssertEqual(asked.first?["fromIndex"] as? Int, 200 - TranscriptSync.liveOverlap, "only what changed")

        // The screen opened later draws the reply from it at once.
        let model = SessionDetailViewModel(client: server.client, conversationID: Fixtures.conversationID,
                                           makeEventStream: { _ in StreamFactory([]).make() }, transcriptCache: cache)
        models.append(model)
        server.on("get_folder_conversation") { _ in .fail(.notConnectedToInternet) }
        await model.load()
        XCTAssertTrue(model.openedFromCache)
        XCTAssertEqual(Self.text(model.turns.last), "Fixed as well.")
    }

    func testALockedPhoneLeavesTheSavedCopyAlone() async throws {
        let cache = TranscriptCache(root: cacheRoot)
        try await saveCopy(cache)
        transcript.write([(role: "assistant", text: "Fixed as well.")])
        let reads = self.reads.count

        let outcome = await makePrefetch(stores: [], cache: cache, locked: true).handle(push(), appActive: false)

        XCTAssertEqual(outcome, .nothing)
        XCTAssertEqual(self.reads.count, reads, "nothing read while the saved copy can't be")
        let saved = await cache.load(serverKey: TranscriptCache.serverKey(for: server.client),
                                     conversationID: Fixtures.conversationID)
        XCTAssertEqual(saved?.window.end, 200)
    }

    func testAnOlderServersSavedCopyIsLeftToTheOpen() async throws {
        // A server without windows would send the whole transcript.
        let cache = TranscriptCache(root: cacheRoot)
        try await saveCopy(cache, legacy: true)
        transcript.write([(role: "assistant", text: "Fixed as well.")])
        let reads = windowRequests().count

        let outcome = await makePrefetch(stores: [], cache: cache).handle(push(), appActive: false)

        XCTAssertEqual(outcome, .nothing)
        XCTAssertEqual(windowRequests().count, reads)
    }

    // MARK: - What it leaves alone

    func testOnlyAReplyPushFromAKnownServerInTheBackgroundIsRead() async {
        let store = makeStore(StreamFactory([]))
        _ = await idleSession(store)
        transcript.write([(role: "assistant", text: "Fixed as well.")])
        let prefetch = makePrefetch(stores: [store])
        let reads = self.reads.count

        let foreground = await prefetch.handle(push(), appActive: true)
        let needsYou = await prefetch.handle(push("needs_you"), appActive: false)
        let badge = await prefetch.handle(push("badge"), appActive: false)
        let noSession = await prefetch.handle(push(conversation: nil), appActive: false)
        let otherServer = await prefetch.handle(push(server: "srv-elsewhere"), appActive: false)
        let notCodeg = await prefetch.handle(PushPayload(userInfo: ["aps": ["content-available": 1]]),
                                             appActive: false)
        UserDefaults.standard.set(false, forKey: ReplyPrefetch.enabledKey)
        let switchedOff = await prefetch.handle(push(), appActive: false)

        for outcome in [foreground, needsYou, badge, noSession, otherServer, notCodeg, switchedOff] {
            XCTAssertEqual(outcome, .nothing)
        }
        XCTAssertEqual(self.reads.count, reads, "nothing read: \(self.reads.dropFirst(reads))")
    }

    func testTheSilentPushAndTheTurnAlertBothBringAReply() throws {
        let silent = try XCTUnwrap(PushPayload(userInfo: [
            "aps": ["content-available": 1], "server_id": "srv-box", "kind": "prefetch", "alert_id": "p1",
            "conversation_id": 42, "folder_id": 7, "agent_type": "claude_code",
        ]))
        XCTAssertEqual(silent.kind, "prefetch")
        XCTAssertEqual(silent.conversationID, 42)
        XCTAssertEqual(silent.serverID, "srv-box")
        XCTAssertFalse(silent.isBadgeOnly)
        XCTAssertTrue(ReplyPrefetch.bringsReply(silent))
        XCTAssertTrue(ReplyPrefetch.bringsReply(PushPayload(kind: "turn_finished")))
        XCTAssertFalse(ReplyPrefetch.bringsReply(PushPayload(kind: "needs_you")))
        XCTAssertEqual(ReplyPrefetch.Outcome.screen.fetchResult, .newData)
        XCTAssertEqual(ReplyPrefetch.Outcome.saved.fetchResult, .newData)
        XCTAssertEqual(ReplyPrefetch.Outcome.nothing.fetchResult, .noData)
        XCTAssertEqual(ReplyPrefetch.Outcome.timedOut.fetchResult, .failed)
    }

    func testTheRegistrationTellsTheServerTheAppPrefetches() async {
        _ = try? await server.client.registerPushDevice(token: "abcd", environment: "sandbox", bundleId: "b",
                                                        name: "iPhone", prefetch: true)
        _ = try? await server.client.registerPushDevice(token: "abcd", environment: "sandbox", bundleId: "b",
                                                        name: "iPhone")
        let bodies = server.calls("register_push_device").map(\.body)
        XCTAssertEqual(bodies.first?["prefetch"] as? Bool, true)
        XCTAssertNil(bodies.last?["prefetch"], "said only when known")
    }

    // MARK: - The first moments in the background

    func testLeavingWhileATurnStreamsHoldsTimeUntilItsReplyIsIn() async {
        let factory = streamingFactory()
        let store = makeStore(factory)
        let model = await streamingSession(store, factory)
        let finishing = ReplyFinishingTime()
        finishing.models = { [model] }
        finishing.poll = .milliseconds(20)
        var begun = 0
        finishing.beginTime = { name in
            begun += 1
            return BackgroundTime(name: name)
        }

        finishing.appLeft()
        XCTAssertEqual(begun, 1)
        XCTAssertEqual(finishing.waitingFor.count, 1)

        // The socket keeps receiving: the turn ends, and the reply is reconciled.
        transcript.write([(role: "assistant", text: Self.reply)])
        transcript.status = "pending_review"
        factory.opened[0].push(Wire.turnComplete)
        let done = await eventually { finishing.waitingFor.isEmpty }
        XCTAssertTrue(done, "lets go once the reply is in")
        XCTAssertNil(model.liveTurn)
        XCTAssertEqual(Self.text(model.turns.last), Self.reply)
    }

    func testLeavingWithNothingStreamingHoldsNothingAndComingBackLetsGo() async {
        let store = makeStore(StreamFactory([]))
        let idle = await idleSession(store)
        let finishing = ReplyFinishingTime()
        var begun = 0
        finishing.beginTime = { name in
            begun += 1
            return BackgroundTime(name: name)
        }
        finishing.models = { [idle] }
        finishing.appLeft()
        XCTAssertEqual(begun, 0)
        XCTAssertTrue(finishing.waitingFor.isEmpty)

        server = MockCodegServer()
        let factory = streamingFactory()
        let streaming = await streamingSession(makeStore(factory), factory)
        finishing.models = { [streaming] }
        finishing.appLeft()
        XCTAssertEqual(begun, 1)
        finishing.appCameBack()
        XCTAssertTrue(finishing.waitingFor.isEmpty)
        XCTAssertTrue(streaming.isInFlight, "the screen takes over")
    }
}
