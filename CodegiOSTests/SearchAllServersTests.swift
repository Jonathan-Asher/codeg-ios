import SwiftUI
import XCTest
@testable import Codeg

/// Search on every saved server: the scope and its default, remembered;
/// title matches merged most recent first and message hits best first, each
/// with its server; ids that collide across servers; each server under its
/// own deadline, a fast one's results showing while a slow one is still
/// searched, a server that doesn't answer getting a note with Try Again; and
/// a result opening on its own server.
@MainActor
final class SearchAllServersTests: XCTestCase {
    private let now = Date()
    private let box = ServerProfile(name: "johnnysclawd", urlString: "http://box.test")
    private let mac = ServerProfile(name: "jonathanashurov", urlString: "http://mac.test")
    private var suite: String!
    private var defaults: UserDefaults!

    /// Short deadlines, no debounce.
    private let quick = SearchTiming(debounce: .zero, titles: .seconds(1), messages: .seconds(1))

    override func setUp() async throws {
        suite = "search-all-servers-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        AttentionStore.shared.clear()
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        AttentionStore.shared.clear()
    }

    // MARK: - Helpers

    private func session(_ id: Int, folder: Int = 1, minutesAgo: Double, title: String? = nil) -> ConversationSummary {
        SampleSessions.decode(SampleSessions.Spec(id: id, folder: folder, title: title ?? "Session \(id)",
                                                  minutesAgo: minutesAgo), now: now)
    }

    private func hit(_ conversation: Int, turn: Int = 1, rank: Double, title: String? = nil) -> MessageSearchHit {
        MessageSearchHit(conversationId: conversation, folderId: 1, agentType: .claudeCode,
                         title: title ?? "Session \(conversation)", turnIdx: turn, role: .assistant,
                         snippet: "the [[mark]]voice[[/mark]] fix", rank: rank)
    }

    /// `list_all_conversations`' answer: these sessions.
    private func conversationsJSON(_ sessions: [(id: Int, minutesAgo: Double)]) -> String {
        let items = sessions.map { item -> String in
            let updated = TranscriptTime.string(date: now.addingTimeInterval(-item.minutesAgo * 60))
            return """
            {"id": \(item.id), "folder_id": 1, "title": "Session \(item.id)", "agent_type": "claude_code",
             "status": "completed", "message_count": 4, "created_at": "2026-11-01T08:00:00Z",
             "updated_at": "\(updated)", "turn_state": null}
            """
        }
        return "[" + items.joined(separator: ", ") + "]"
    }

    /// `message_search`'s answer: a hit in each of these sessions.
    private func hitsJSON(_ hits: [(conversation: Int, rank: Double)]) -> String {
        let items = hits.map { item in
            """
            {"conversation_id": \(item.conversation), "folder_id": 1, "agent_type": "claude_code",
             "title": "Session \(item.conversation)", "turn_idx": 3, "role": "assistant",
             "snippet": "the [[mark]]voice[[/mark]] fix", "rank": \(item.rank)}
            """
        }
        return "[" + items.joined(separator: ", ") + "]"
    }

    /// A server answering the search with these sessions and hits.
    private func searchServer(_ sessions: [(id: Int, minutesAgo: Double)],
                              hits: [(conversation: Int, rank: Double)] = []) -> MockCodegServer {
        let server = MockCodegServer()
        let titles = conversationsJSON(sessions)
        let messages = hitsJSON(hits)
        server.on("list_all_conversations") { _ in .body(titles) }
        server.on("message_search") { _ in .body(messages) }
        server.on("list_all_folder_details") { _ in
            .body(#"[{"id": 1, "name": "codeg", "path": "/w/codeg", "last_opened_at": "2026-11-10T08:00:00Z", "sort_order": 0, "color": "blue"}]"#)
        }
        return server
    }

    /// Every request fails as an unreachable host would (a laptop asleep).
    private func goDown(_ server: MockCodegServer) {
        for path in ["list_all_conversations", "list_all_folder_details", "message_search"] {
            server.on(path) { _ in .fail(.cannotConnectToHost) }
        }
    }

    private func target(_ profile: ServerProfile, _ server: MockCodegServer) -> SearchTarget {
        SearchTarget(server: profile, client: server.client)
    }

    private func makeModel(timing: SearchTiming? = nil) -> SearchModel {
        SearchModel(defaults: defaults, timing: timing ?? quick)
    }

    // MARK: - The scope

    func testAllServersIsTheDefaultWithTwoServersAndTheChoiceIsRemembered() {
        XCTAssertEqual(SearchScope.resolve(saved: nil, serverCount: 1), .selectedServer, "one server: nothing to combine")
        XCTAssertEqual(SearchScope.resolve(saved: "all", serverCount: 1), .selectedServer)
        XCTAssertEqual(SearchScope.resolve(saved: nil, serverCount: 2), .allServers)
        XCTAssertEqual(SearchScope.resolve(saved: "server", serverCount: 2), .selectedServer)
        XCTAssertEqual(SearchScope.resolve(saved: "nonsense", serverCount: 3), .allServers)

        let first = makeModel()
        XCTAssertEqual(first.scope(serverCount: 2), .allServers)
        first.choose(.selectedServer)
        XCTAssertEqual(first.scope(serverCount: 2), .selectedServer)
        XCTAssertEqual(defaults.string(forKey: SearchScope.defaultsKey), "server")
        XCTAssertEqual(makeModel().scope(serverCount: 2), .selectedServer, "remembered across launches")
    }

    func testTheSearchGoesToEveryServerOrTheSelectedOne() {
        let app = makeApp(servers: [box, mac])
        XCTAssertEqual(app.searchScope, .allServers)
        XCTAssertEqual(app.searchTargets().map(\.server.id), [box.id, mac.id], "in the saved servers' order")

        app.searchScope = .selectedServer
        XCTAssertEqual(app.searchTargets().map(\.server.id), [box.id])
        app.selectedServerID = mac.id
        XCTAssertEqual(app.searchTargets().map(\.server.id), [mac.id])

        // Remembered.
        let again = makeApp(servers: [box, mac])
        XCTAssertEqual(again.searchScope, .selectedServer)

        // One server: just that one, whatever was chosen.
        let single = makeApp(servers: [box])
        single.searchScope = .allServers
        XCTAssertEqual(single.searchScope, .selectedServer)
        XCTAssertEqual(single.searchTargets().map(\.server.id), [box.id])
    }

    // MARK: - Merging

    func testTitleMatchesFromEveryServerMergeMostRecentFirst() {
        let boxPart = ServerSearchPart(server: box.id, serverName: box.name,
                                       titles: .found([session(1, minutesAgo: 5), session(2, minutesAgo: 300),
                                                       session(3, minutesAgo: 3_000)]),
                                       folderNames: [1: "codeg"], messages: .found([]))
        let macPart = ServerSearchPart(server: mac.id, serverName: mac.name,
                                       titles: .found([session(10, minutesAgo: 60), session(11, minutesAgo: 1_000)]),
                                       folderNames: [1: "stalkrr"], messages: .found([]))
        let results = SearchResults.merge([boxPart, macPart], selectedServerID: box.id, labelled: true)

        XCTAssertEqual(results.sessions.map(\.conversation.id), [1, 10, 2, 11, 3], "most recent first, not server first")
        let times = results.sessions.map(\.conversation.recency)
        XCTAssertEqual(times, times.sorted(by: >))
        XCTAssertEqual(results.sessions.map(\.serverName), [box.name, mac.name, box.name, mac.name, box.name])
        XCTAssertEqual(results.sessions[1].folderName, "stalkrr", "a folder name from the row's own server")
        XCTAssertEqual(results.sessions.map(\.isOnSelectedServer), [true, false, true, false, true])
        XCTAssertTrue(results.labelled)
        XCTAssertTrue(results.hasAnswered)
        XCTAssertTrue(results.notes.isEmpty)
        XCTAssertFalse(results.allFailed)

        // The same parts once the Mac is the selected server.
        let afterSwitch = SearchResults.merge([boxPart, macPart], selectedServerID: mac.id, labelled: true)
        XCTAssertEqual(afterSwitch.sessions.map(\.isOnSelectedServer), [false, true, false, true, false])

        // One server: no captions.
        let single = SearchResults.merge([boxPart], selectedServerID: box.id, labelled: false)
        XCTAssertEqual(single.sessions.map(\.conversation.id), [1, 2, 3])
        XCTAssertEqual(single.sessions.compactMap(\.serverName), [])
        XCTAssertFalse(single.labelled)
    }

    func testCollidingConversationIDsStayApartByServer() {
        let boxPart = ServerSearchPart(server: box.id, serverName: box.name,
                                       titles: .found([session(302, minutesAgo: 20, title: "Box's 302")]),
                                       messages: .found(MessageSearch.group([hit(302, rank: -5, title: "Box's 302")])))
        let macPart = ServerSearchPart(server: mac.id, serverName: mac.name,
                                       titles: .found([session(302, minutesAgo: 40, title: "Mac's 302")]),
                                       messages: .found(MessageSearch.group([hit(302, rank: -4, title: "Mac's 302")])))
        let results = SearchResults.merge([boxPart, macPart], selectedServerID: box.id, labelled: true)
        XCTAssertEqual(results.sessions.map(\.id), [ServerSessionKey(server: box.id, conversationID: 302),
                                                    ServerSessionKey(server: mac.id, conversationID: 302)])
        XCTAssertEqual(results.sessions.map(\.conversation.title), ["Box's 302", "Mac's 302"])
        XCTAssertEqual(results.messageGroups.map(\.id), [ServerSessionKey(server: box.id, conversationID: 302),
                                                         ServerSessionKey(server: mac.id, conversationID: 302)])
        XCTAssertEqual(Set(results.messageGroups.map(\.id)).count, 2, "each card unfolds on its own")
    }

    func testMessageHitsMergeBestFirstKeepingEachServersOrder() {
        // The box sends 1 (-9), 2 (-3), 3 (-4): its own order stays, even
        // where its ranks don't fall in it.
        let boxPart = ServerSearchPart(server: box.id, serverName: box.name, titles: .found([]),
                                       messages: .found(MessageSearch.group([hit(1, rank: -9), hit(2, rank: -3),
                                                                             hit(3, rank: -4)])))
        let macPart = ServerSearchPart(server: mac.id, serverName: mac.name, titles: .found([]),
                                       messages: .found(MessageSearch.group([hit(10, rank: -7), hit(11, rank: -3),
                                                                             hit(12, rank: -1)])))
        let results = SearchResults.merge([boxPart, macPart], selectedServerID: box.id, labelled: true)
        XCTAssertEqual(results.messageGroups.map(\.group.conversationID), [1, 10, 2, 3, 11, 12])
        XCTAssertEqual(results.messageGroups.map(\.server), [box.id, mac.id, box.id, box.id, mac.id, mac.id])
        XCTAssertEqual(results.messageGroups.first?.serverName, box.name)
        XCTAssertTrue(results.showsMessages)
        XCTAssertFalse(results.messagesPending)
    }

    func testAServerThatFailedGetsANoteAndTheOthersStillShow() {
        let boxPart = ServerSearchPart(server: box.id, serverName: box.name,
                                       titles: .found([session(1, minutesAgo: 5)]),
                                       messages: .found(MessageSearch.group([hit(1, rank: -2)])))
        // The Mac didn't answer; whatever its message search had is dropped.
        let macPart = ServerSearchPart(server: mac.id, serverName: mac.name, titles: .failed(.unreachable),
                                       messages: .found(MessageSearch.group([hit(9, rank: -9)])))
        let results = SearchResults.merge([boxPart, macPart], selectedServerID: box.id, labelled: true)
        XCTAssertEqual(results.notes, [SearchServerNote(server: mac.id, serverName: mac.name, failure: .unreachable)])
        XCTAssertEqual(results.sessions.map(\.conversation.id), [1])
        XCTAssertEqual(results.messageGroups.map(\.group.conversationID), [1])
        XCTAssertTrue(results.hasAnswered)
        XCTAssertFalse(results.allFailed)
        XCTAssertFalse(results.isEmpty)
        XCTAssertEqual(SearchView.noteText(results.notes[0]), "jonathanashurov not reachable")

        // A refusal reads differently.
        let refused = SearchServerNote(server: mac.id, serverName: mac.name,
                                       failure: .refused("Authentication failed. Check the server token."))
        XCTAssertEqual(SearchView.noteText(refused), "Couldn’t search jonathanashurov")

        // Titles came but the message search failed: a note of its own.
        let halfPart = ServerSearchPart(server: mac.id, serverName: mac.name, titles: .found([]),
                                        messages: .failed("database is locked"))
        let half = SearchResults.merge([boxPart, halfPart], selectedServerID: box.id, labelled: true)
        XCTAssertTrue(half.notes.isEmpty)
        XCTAssertEqual(half.messageNotes.map(\.server), [mac.id])

        // Every server down.
        let down = SearchResults.merge([
            ServerSearchPart(server: box.id, serverName: box.name, titles: .failed(.unreachable)),
            ServerSearchPart(server: mac.id, serverName: mac.name, titles: .failed(.refused("HTTP 500"))),
        ], selectedServerID: box.id, labelled: true)
        XCTAssertTrue(down.allFailed)
        XCTAssertFalse(down.hasAnswered)
        XCTAssertEqual(down.notes.count, 2)
    }

    func testWhatTheListSaysWhileServersAreSearched() {
        // The Mac is still searched; the box answered.
        let boxPart = ServerSearchPart(server: box.id, serverName: box.name,
                                       titles: .found([session(1, minutesAgo: 5)]), messages: nil)
        let macPart = ServerSearchPart(server: mac.id, serverName: mac.name)
        let searching = SearchResults.merge([boxPart, macPart], selectedServerID: box.id, labelled: true)
        XCTAssertEqual(searching.pending, [mac.name])
        XCTAssertTrue(searching.messagesPending)
        XCTAssertTrue(searching.showsMessages)
        XCTAssertTrue(searching.hasAnswered)
        XCTAssertFalse(searching.isEmpty)

        // Nothing answered yet: no results to show.
        let nothing = SearchResults.merge([macPart], selectedServerID: box.id, labelled: false)
        XCTAssertFalse(nothing.hasAnswered)
        XCTAssertFalse(nothing.allFailed)

        // Message hits that come before the titles show at once.
        let hitsFirst = ServerSearchPart(server: mac.id, serverName: mac.name,
                                         messages: .found(MessageSearch.group([hit(4, rank: -1)])))
        XCTAssertTrue(SearchResults.merge([hitsFirst], selectedServerID: nil, labelled: false).hasAnswered)

        // A short query: titles only, said once.
        let short = SearchResults.merge([
            ServerSearchPart(server: box.id, serverName: box.name, titles: .found([]), messages: .tooShort),
            ServerSearchPart(server: mac.id, serverName: mac.name, titles: .found([]), messages: .tooShort),
        ], selectedServerID: box.id, labelled: true)
        XCTAssertTrue(short.messagesTooShort)
        XCTAssertFalse(short.showsMessages)
        XCTAssertTrue(short.isEmpty)

        // No server has message search: no Messages section.
        let old = SearchResults.merge([
            ServerSearchPart(server: box.id, serverName: box.name, titles: .found([]), messages: .unsupported),
        ], selectedServerID: box.id, labelled: false)
        XCTAssertFalse(old.showsMessages)
        XCTAssertFalse(old.messagesTooShort)

        // One with, one without: the section shows.
        let mixed = SearchResults.merge([
            ServerSearchPart(server: box.id, serverName: box.name, titles: .found([]), messages: .unsupported),
            ServerSearchPart(server: mac.id, serverName: mac.name, titles: .found([]), messages: .found([])),
        ], selectedServerID: box.id, labelled: true)
        XCTAssertTrue(mixed.showsMessages)
    }

    // MARK: - The deadline

    func testTheDeadlineGivesUpOnASlowOperationAndCancelsIt() async throws {
        let fast = try await SearchDeadline.run(within: .seconds(5)) { 42 }
        XCTAssertEqual(fast, 42)

        let cancelled = CancelFlag()
        let started = Date()
        do {
            _ = try await SearchDeadline.run(within: .milliseconds(200)) { () -> Int in
                do {
                    try await Task.sleep(for: .seconds(30))
                } catch {
                    cancelled.set()
                    throw error
                }
                return 1
            }
            XCTFail("a slow operation times out")
        } catch {
            XCTAssertTrue(error is SearchTimedOut, "timed out, not \(error)")
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
        XCTAssertTrue(cancelled.isSet, "the slow operation is cancelled")

        // A failure that comes first is the failure.
        do {
            _ = try await SearchDeadline.run(within: .seconds(5)) { () -> Int in throw APIError.unauthorized }
            XCTFail("the operation's error")
        } catch {
            XCTAssertEqual(ServerSearchFailure.from(error), .refused("Authentication failed. Check the server token."))
        }
    }

    func testFailuresReadAsUnreachableOrRefused() {
        XCTAssertEqual(ServerSearchFailure.from(SearchTimedOut()), .unreachable)
        XCTAssertEqual(ServerSearchFailure.from(APIError.transport("Could not connect to the server.")), .unreachable)
        XCTAssertEqual(ServerSearchFailure.from(URLError(.timedOut)), .unreachable)
        XCTAssertEqual(ServerSearchFailure.from(APIError.server(status: 500, code: nil, message: "boom")),
                       .refused("boom (HTTP 500)"))
    }

    // MARK: - Against servers

    func testAFastServersResultsShowWhileASlowOneIsStillSearched() async {
        let fast = searchServer([(1, 5), (2, 50)], hits: [(1, -3)])
        let slow = MockCodegServer()
        let gate = ReplyGate()
        slow.on("list_all_conversations") { _ in .held(gate, .body("[]")) }
        slow.on("message_search") { _ in .held(gate, .body("[]")) }
        defer { gate.open() }

        let model = makeModel(timing: SearchTiming(debounce: .zero, titles: .seconds(3), messages: .seconds(3)))
        model.query = "voice"
        let targets = [target(box, fast), target(mac, slow)]
        let started = Date()
        let search = Task { await model.search("voice", targets: targets) }

        // The box's results show while the Mac says nothing.
        let shown = await eventually(timeout: 2.5) {
            let results = model.results(selectedServerID: self.box.id)
            return results.sessions.count == 2 && results.messageGroups.count == 1
        }
        XCTAssertTrue(shown, "the fast server's results show before the slow one's deadline")
        let during = model.results(selectedServerID: box.id)
        XCTAssertEqual(during.pending, [mac.name], "the Mac is still searched")
        XCTAssertTrue(during.notes.isEmpty)
        XCTAssertEqual(during.sessions.map(\.server), [box.id, box.id])
        XCTAssertEqual(during.sessions.map(\.serverName), [box.name, box.name])

        // The Mac's own deadline ends it.
        await search.value
        XCTAssertLessThan(Date().timeIntervalSince(started), 10)
        let after = model.results(selectedServerID: box.id)
        XCTAssertEqual(after.notes, [SearchServerNote(server: mac.id, serverName: mac.name, failure: .unreachable)])
        XCTAssertTrue(after.pending.isEmpty)
        XCTAssertFalse(after.messagesPending, "its message search went with it")
        XCTAssertEqual(after.sessions.count, 2, "the box's results stay")
        XCTAssertEqual(after.messageGroups.count, 1)
    }

    func testAnUnreachableServerComesBackOnTryAgain() async {
        let boxServer = searchServer([(1, 5)])
        let macServer = MockCodegServer()
        goDown(macServer)
        let model = makeModel()
        model.query = "voice"
        let targets = [target(box, boxServer), target(mac, macServer)]
        await model.search("voice", targets: targets)

        let down = model.results(selectedServerID: box.id)
        XCTAssertEqual(down.notes.map(\.server), [mac.id])
        XCTAssertEqual(down.notes.first?.failure, .unreachable)
        XCTAssertEqual(down.sessions.map(\.conversation.id), [1])

        // The Mac wakes up; Try Again on its note.
        let awake = conversationsJSON([(7, 1)])
        macServer.on("list_all_conversations") { _ in .body(awake) }
        macServer.on("message_search") { _ in .body("[]") }
        macServer.on("list_all_folder_details") { _ in .body("[]") }
        model.retry(mac.id, targets: targets)
        XCTAssertEqual(model.results(selectedServerID: box.id).pending, [mac.name], "searched again")
        XCTAssertTrue(model.results(selectedServerID: box.id).notes.isEmpty)

        let back = await eventually {
            let results = model.results(selectedServerID: self.box.id)
            return results.sessions.count == 2 && !results.messagesPending
        }
        XCTAssertTrue(back)
        let results = model.results(selectedServerID: box.id)
        XCTAssertEqual(results.sessions.map(\.id), [ServerSessionKey(server: mac.id, conversationID: 7),
                                                    ServerSessionKey(server: box.id, conversationID: 1)])
        XCTAssertTrue(results.notes.isEmpty)
        XCTAssertEqual(boxServer.calls("list_all_conversations").count, 1, "the box isn't asked again")
    }

    func testARefusalIsNotUnreachableAndOneServerFailingAloneIsAnError() async {
        let boxServer = MockCodegServer()
        boxServer.on("list_all_conversations") { _ in .status(401, #"{"message": "unauthorized"}"#) }
        boxServer.on("message_search") { _ in .status(401, #"{"message": "unauthorized"}"#) }
        let model = makeModel()
        model.query = "voice"
        await model.search("voice", targets: [target(box, boxServer)])
        let results = model.results(selectedServerID: box.id)
        XCTAssertTrue(results.allFailed)
        XCTAssertEqual(results.notes.first?.failure, .refused("Authentication failed. Check the server token."))
        XCTAssertFalse(results.labelled)
    }

    func testOnlyTheFailedMessageSearchIsAskedAgain() async {
        let boxServer = searchServer([(1, 5)])
        boxServer.on("message_search") { _ in .status(500, #"{"message": "database is locked"}"#) }
        let macServer = searchServer([(2, 9)])
        let model = makeModel()
        model.query = "voice"
        let targets = [target(box, boxServer), target(mac, macServer)]
        await model.search("voice", targets: targets)
        XCTAssertEqual(model.results(selectedServerID: box.id).messageNotes.map(\.server), [box.id])

        let hits = hitsJSON([(1, -2)])
        boxServer.on("message_search") { _ in .body(hits) }
        model.retry(box.id, targets: targets)
        let fixed = await eventually {
            let results = model.results(selectedServerID: self.box.id)
            return results.messageNotes.isEmpty && results.messageGroups.count == 1
        }
        XCTAssertTrue(fixed)
        XCTAssertEqual(boxServer.calls("message_search").count, 2)
        XCTAssertEqual(boxServer.calls("list_all_conversations").count, 1, "its titles stay as they came")
        XCTAssertEqual(model.results(selectedServerID: box.id).sessions.count, 2)
    }

    func testTheSameSearchIsNotSentAgainWhenTheScreenIsBuiltAgain() async {
        let boxServer = searchServer([(1, 5)])
        let macServer = searchServer([(2, 9)])
        let model = makeModel()
        let both = [target(box, boxServer), target(mac, macServer)]
        model.query = "voice"
        model.update(targets: both)
        let done = await eventually {
            let results = model.results(selectedServerID: self.box.id)
            return results.sessions.count == 2 && results.pending.isEmpty && !results.messagesPending
        }
        XCTAssertTrue(done)
        XCTAssertEqual(boxServer.calls("list_all_conversations").last?.body["search"] as? String, "voice")

        // A result on the Mac opened: the screen is built again and asks
        // for the same search.
        model.update(targets: both)
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(boxServer.calls("list_all_conversations").count, 1)
        XCTAssertEqual(macServer.calls("list_all_conversations").count, 1)
        XCTAssertEqual(model.results(selectedServerID: mac.id).sessions.count, 2)

        // The selected server alone is another search.
        model.update(targets: [target(mac, macServer)])
        let again = await eventually { macServer.calls("list_all_conversations").count == 2 }
        XCTAssertTrue(again)

        // An empty field clears it.
        model.query = "  "
        model.update(targets: both)
        XCTAssertTrue(model.parts.isEmpty)
    }

    func testNewWordsKeepTheResultsUntilAServerAnswersThem() async {
        let boxServer = MockCodegServer()
        let gate = ReplyGate()
        let voice = conversationsJSON([(1, 5)])
        let typing = conversationsJSON([(2, 5), (3, 6)])
        boxServer.on("list_all_conversations") { call in
            call.body["search"] as? String == "voice" ? .body(voice) : .held(gate, .body(typing))
        }
        boxServer.on("message_search") { _ in .body("[]") }
        let model = makeModel(timing: SearchTiming(debounce: .zero, titles: .seconds(5), messages: .seconds(5)))
        let targets = [target(box, boxServer)]
        model.query = "voice"
        await model.search("voice", targets: targets)
        XCTAssertEqual(model.results(selectedServerID: box.id).sessions.map(\.conversation.id), [1])

        model.query = "voice typing"
        let search = Task { await model.search("voice typing", targets: targets) }
        let asked = await eventually { boxServer.calls("list_all_conversations").count == 2 }
        XCTAssertTrue(asked)
        XCTAssertEqual(model.results(selectedServerID: box.id).sessions.map(\.conversation.id), [1],
                       "the last results stay while the server is asked")
        XCTAssertEqual(model.shownTerm, "voice")

        gate.open()
        await search.value
        XCTAssertEqual(model.results(selectedServerID: box.id).sessions.map(\.conversation.id), [2, 3])
        XCTAssertEqual(model.shownTerm, "voice typing")
        XCTAssertNil(model.heldParts)
    }

    // MARK: - Opening a result

    func testAResultOnAnotherServerSelectsItAndBackReturnsToTheResults() {
        let app = makeApp(servers: [box, mac])
        app.selectedTab = .search
        app.search.query = "voice"
        XCTAssertEqual(app.selectedServerID, box.id)

        app.openSearchResult(ServerSessionKey(server: mac.id, conversationID: 302))
        XCTAssertEqual(app.selectedServerID, mac.id, "its server is selected first")
        XCTAssertEqual(app.selectedTab, .search)
        XCTAssertEqual(app.paths[.search], [.conversation(302)])
        XCTAssertEqual(app.markedConversationID, 302)

        // Back: the same search, still on every server.
        app.paths[.search]?.removeLast()
        XCTAssertEqual(app.search.query, "voice")
        XCTAssertEqual(app.searchScope, .allServers)

        // A result on the selected server just opens.
        app.openSearchResult(ServerSessionKey(server: mac.id, conversationID: 5))
        XCTAssertEqual(app.selectedServerID, mac.id)
        XCTAssertEqual(app.paths[.search], [.conversation(5)])

        // A server no longer saved opens nothing.
        app.paths[.search] = []
        app.openSearchResult(ServerSessionKey(server: UUID(), conversationID: 9))
        XCTAssertEqual(app.selectedServerID, mac.id)
        XCTAssertEqual(app.paths[.search], [])
    }

    func testAMessageHitOnAnotherServerOpensThereAtItsMessage() throws {
        let app = makeApp(servers: [box, mac])
        app.selectedTab = .search
        let jump = MessageSearch.jumpRequest(for: hit(42, turn: 17, rank: -3), query: "voice fix")
        app.openSearchResult(ServerSessionKey(server: mac.id, conversationID: 42), jump: jump)
        XCTAssertEqual(app.selectedServerID, mac.id)
        XCTAssertEqual(app.paths[.search], [.conversation(42)])
        let server = try XCTUnwrap(app.selectedServer)
        let model = app.sessions.model(server: server, client: try XCTUnwrap(app.selectedClient()),
                                       conversationID: 42)
        XCTAssertEqual(model.jumpRequest, jump, "the session on the Mac opens at the message")
        app.sessions.removeAll()
    }

    func testOnIPadTheSearchStaysWhileTheResultFillsTheDetailColumn() {
        let app = makeApp(servers: [box, mac], compact: false)
        app.openSearch(query: "voice")
        app.search.query = "voice"
        XCTAssertEqual(app.contentPath, [.search("voice")])

        app.openSearchResult(ServerSessionKey(server: mac.id, conversationID: 302))
        XCTAssertEqual(app.selectedServerID, mac.id)
        XCTAssertEqual(app.selectedConversationID, 302)
        XCTAssertEqual(app.sidebarSection, .chats)
        XCTAssertEqual(app.contentPath, [.search("voice")], "the search is still there")
    }

    private func makeApp(servers: [ServerProfile], compact: Bool = true) -> AppModel {
        defaults.set(try? JSONEncoder().encode(servers), forKey: ServerStore.storageKey)
        let store = ServerStore(defaults: defaults)
        var mocks: [UUID: MockCodegServer] = [:]
        for server in servers { mocks[server.id] = MockCodegServer() }
        store.clientFactory = { profile in mocks[profile.id]?.client }
        let app = AppModel(serverStore: store, defaults: defaults, transcriptCache: nil,
                           readingPositions: ReadingPositionStore(defaults: defaults))
        app.setLayout(compact: compact, initial: true)
        retained.append(contentsOf: mocks.values)
        return app
    }

    /// The mock servers behind the apps' clients (each routes by its host
    /// while it lives).
    private var retained: [MockCodegServer] = []

    // MARK: - Screenshots

    /// The Search tab over two servers (`search-all-servers-light.png`,
    /// `-dark`), and with the Mac asleep (`search-all-servers-unreachable`),
    /// in the session list screenshots.
    func testRenderAllServersSearch() throws {
        let boxServer = MockCodegServer()
        let macServer = MockCodegServer()
        let targets = [target(box, boxServer), target(mac, macServer)]
        let folders = SampleSessions.folders
        let boxPart = ServerSearchPart(
            server: box.id, serverName: box.name,
            titles: .found([
                SampleSessions.decode(.init(id: 201, folder: 2, title: "Voice typing: keep the first words",
                                            minutesAgo: 12), now: now),
                SampleSessions.decode(.init(id: 205, folder: 1, title: "Voice mode for Talk", minutesAgo: 600), now: now),
            ]),
            folderNames: folders,
            messages: .found(MessageSearch.group([
                MessageSearchHit(conversationId: 201, folderId: 2, agentType: .claudeCode,
                                 title: "Voice typing: keep the first words", turnIdx: 41, role: .assistant,
                                 snippet: "…the pre-roll keeps the first [[mark]]voice[[/mark]] frames, so the start of a sentence isn't lost…",
                                 rank: -6),
            ]))
        )
        let macPart = ServerSearchPart(
            server: mac.id, serverName: mac.name,
            titles: .found([
                SampleSessions.decode(.init(id: 201, folder: 3, title: "Voice notes for the hearing", agent: "codex",
                                            minutesAgo: 95), now: now),
            ]),
            folderNames: folders,
            messages: .found(MessageSearch.group([
                MessageSearchHit(conversationId: 88, folderId: 3, agentType: .codex, title: "Transcribe the call",
                                 turnIdx: 7, role: .user,
                                 snippet: "use the [[mark]]voice[[/mark]] memo from this morning", rank: -5),
            ]))
        )
        let model = SearchModel(defaults: defaults, timing: quick)
        let scope = Binding<SearchScope>(get: { .allServers }, set: { _ in })
        func screen() -> some View {
            Shot.tabs(selected: 3) {
                SearchView(model: model, targets: targets,
                           scopeSwitch: SearchScopeSwitch(selectedServerName: box.name, scope: scope),
                           selectedServerID: box.id, markedConversationID: 201, onOpen: { _, _ in })
            }
        }
        model.show([boxPart, macPart], term: "voice", targets: targets)
        for style in Shot.styles {
            try Shot.capture("search-all-servers", style) { screen() }
        }
        model.show([boxPart, ServerSearchPart(server: mac.id, serverName: mac.name, titles: .failed(.unreachable))],
                   term: "voice", targets: targets)
        try Shot.capture("search-all-servers-unreachable", .light) { screen() }
        model.cancel()
    }
}

/// Set once, read from any thread.
private final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set() { lock.withLock { value = true } }
    var isSet: Bool { lock.withLock { value } }
}
