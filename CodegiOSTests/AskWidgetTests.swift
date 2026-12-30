import XCTest
@testable import Codeg

/// The "Waiting for you" widget (docs/FORK.md, "Home Screen widget"): which
/// questions it answers itself, what it shows, and that an answer takes two
/// taps, reaches the question on the screen and is only called sent once the
/// server took it.
final class AskWidgetTests: XCTestCase {
    private var suite = ""
    private var store: AskMemoryStore!
    private var clock: Clock!
    private var service: FakeService!
    private var box: ProfileBox!

    /// A clock the test moves.
    private final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var date = Date(timeIntervalSince1970: 1_798_600_000)
        var now: Date { lock.withLock { date } }
        func advance(_ seconds: TimeInterval) { lock.withLock { date += seconds } }
    }

    private final class ProfileBox: @unchecked Sendable {
        var loaded: AskServersStore.Loaded
        init(_ loaded: AskServersStore.Loaded) { self.loaded = loaded }
    }

    /// A server with a waiting list. An answer takes its question off it, and
    /// answering one that is gone succeeds and does nothing, as codeg does.
    private final class FakeService: AskService, @unchecked Sendable {
        private let lock = NSLock()
        var items: [AskItem] = []
        var sent: [(requestID: String, option: String)] = []
        var lists = 0
        /// Runs before a list is returned, with how many were asked for.
        var onList: ((Int) throws -> Void)?
        /// Runs when an answer arrives, before it takes effect.
        var onAnswer: (() throws -> Void)?
        /// Runs after it took effect.
        var afterAnswer: (() throws -> Void)?
        /// The work status, or why there is none.
        var status: Result<AskStatusAnswer, AskFailure> = .failure(.tooOld)
        var statusReads = 0

        func workStatus() async throws -> AskStatusAnswer {
            try lock.withLock {
                statusReads += 1
                return try status.get()
            }
        }

        func waiting() async throws -> [AskItem] {
            try lock.withLock {
                lists += 1
                try onList?(lists)
                return items
            }
        }

        func answer(_ item: AskItem, with option: AskOption) async throws {
            try lock.withLock {
                try onAnswer?()
                sent.append((item.requestID, option.id))
                items.removeAll { $0.requestID == item.requestID }
                try afterAnswer?()
            }
        }
    }

    private let server = ServerProfile(name: "Box", urlString: "http://box.test:3080")
    private let other = ServerProfile(name: "Studio", urlString: "http://studio.test:3080")

    override func setUp() {
        suite = "ask-widget-\(UUID().uuidString)"
        store = AskMemoryStore(defaults: UserDefaults(suiteName: suite)!)
        clock = Clock()
        service = FakeService()
        box = ProfileBox(.servers(AskServers(servers: [server], selectedID: server.id)))
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
    }

    private func engine() -> AskEngine {
        let (clock, service, box) = (clock!, service!, box!)
        return AskEngine(store: store, servers: { box.loaded }, service: { _ in service }, now: { clock.now })
    }

    private func item(_ name: String, _ options: [String] = ["Yes (Recommended)", "No"], text: String? = nil) -> AskItem {
        AskItem(id: "question:\(name)", kind: "question", text: text ?? "Question \(name)?", session: "Garden",
                conversationID: 7, askedAt: clock.now.addingTimeInterval(-300), connectionID: "c-\(name)",
                requestID: name, questionID: "q-\(name)",
                options: options.map {
                    let label = RecommendedLabel.split($0)
                    return AskOption(id: $0, title: label.text, recommended: label.recommended)
                })
    }

    private func current(_ engine: AskEngine) async throws -> AskPage {
        let timeline = await engine.timeline()
        return try XCTUnwrap(timeline.pages.first?.page)
    }

    private struct NoQuestion: Error { let page: AskPage }

    /// The question on the page; the test fails when there is none.
    private func ask(_ engine: AskEngine) async throws -> AskPage.Ask {
        let page = try await current(engine)
        guard case .ask(let ask) = page else { throw NoQuestion(page: page) }
        return ask
    }

    // MARK: - Which questions it answers

    private func pending(options: [String] = ["Yes", "No"], source: String = "question", kind: String = "question",
                         multi: Bool = false, count: Int = 1, secret: Bool = false) -> PendingItem {
        PendingItem(id: "question:1", kind: kind, source: source, conversationId: 9, rootConversationId: 4,
                    connectionId: "c", requestId: "r", askedAt: clock.now, text: " Water it? \n",
                    options: options.map { PendingOption(id: $0, label: String($0.prefix(80))) },
                    question: PendingQuestionDetail(itemId: "q", multiSelect: multi, count: count, secret: secret),
                    title: "Garden")
    }

    func testAnswersOneQuestionWithTwoOptions() {
        let item = AskItem(pending(options: ["Water it (Recommended)", "Leave it"]))
        XCTAssertEqual(item.text, "Water it?")
        XCTAssertEqual(item.session, "Garden")
        XCTAssertEqual(item.conversationID, 4, "a sub-agent's question opens its parent")
        XCTAssertEqual(item.options.map(\.id), ["Water it (Recommended)", "Leave it"], "the answer is the full label")
        XCTAssertEqual(item.options.map(\.title), ["Water it", "Leave it"])
        XCTAssertEqual(item.options.map(\.recommended), [true, false])
        XCTAssertTrue(item.isAnswerable(on: .medium))
        XCTAssertTrue(item.isAnswerable(on: .large))
    }

    func testThreeOptionsAreForTheLargeSize() throws {
        let json = """
        [{"id": "Now (Recommended)", "label": "Now (Recommended)", "description": " Everyone gets it "},
         {"id": "Later", "label": "Later", "description": ""}, {"id": "Never", "label": "Never"}]
        """
        var question = pending()
        question.options = try CodegJSON.decoder.decode([PendingOption].self, from: Data(json.utf8))
        let item = AskItem(question)
        XCTAssertEqual(item.options.map(\.title), ["Now", "Later", "Never"])
        XCTAssertEqual(item.options.map(\.detail), ["Everyone gets it", nil, nil], "an older server sends none")
        XCTAssertFalse(item.isAnswerable(on: .medium), "no room for three")
        XCTAssertTrue(item.isAnswerable(on: .large))
    }

    func testEverythingElseOpensInTheApp() {
        XCTAssertFalse(AskItem(pending(options: ["A", "B", "C", "D"])).isAnswerable(on: .large), "more than three options")
        XCTAssertFalse(AskItem(pending(options: ["A", "B", "A (Recommended)"])).isAnswerable(on: .large), "two equal buttons")
        XCTAssertFalse(AskItem(pending(options: ["A"])).isAnswerable(on: .large))
        XCTAssertFalse(AskItem(pending(options: [])).isAnswerable(on: .large), "free text")
        XCTAssertFalse(AskItem(pending(multi: true)).isAnswerable(on: .large), "several choices")
        XCTAssertFalse(AskItem(pending(count: 2)).isAnswerable(on: .large), "a form of two questions")
        XCTAssertFalse(AskItem(pending(secret: true)).isAnswerable(on: .large))
        XCTAssertFalse(AskItem(pending(source: "permission", kind: "permission")).isAnswerable(on: .large))
        XCTAssertFalse(AskItem(pending(source: "plan_approval", kind: "plan")).isAnswerable(on: .large))
        XCTAssertFalse(AskItem(pending(options: ["Yes", "Yes (Recommended)"])).isAnswerable(on: .large), "two equal buttons")
        XCTAssertFalse(AskItem(pending(options: ["Yes", " "])).isAnswerable(on: .large))
        XCTAssertFalse(AskItem(pending(options: [String(repeating: "x", count: 61), "No"])).isAnswerable(on: .large),
                       "a label the second tap can't show in full")
        XCTAssertTrue(AskItem(pending(options: [String(repeating: "x", count: 60) + " (recommended)", "No"])).isAnswerable(on: .medium))
    }

    func testRecommendedLabels() {
        XCTAssertTrue(RecommendedLabel.split("Ship it (Recommended)") == ("Ship it", true))
        XCTAssertTrue(RecommendedLabel.split("Ship it(recommended) ") == ("Ship it", true))
        XCTAssertTrue(RecommendedLabel.split("Ship it") == ("Ship it", false))
        XCTAssertTrue(RecommendedLabel.split("(Recommended)") == ("(Recommended)", false))
        XCTAssertTrue(RecommendedLabel.split("(Recommended) first") == ("(Recommended) first", false))
    }

    // MARK: - What it shows

    func testShowsTheOldestAndTheArrowGoesAround() async throws {
        service.items = [item("a"), item("b"), item("c")]
        let engine = engine()
        var shown = try await ask(engine)
        XCTAssertEqual([shown.item.requestID, "\(shown.position)/\(shown.total)"], ["a", "1/3"])
        XCTAssertNil(shown.serverName, "one server needs no name")

        await engine.show(itemID: try XCTUnwrap(shown.nextID))
        shown = try await ask(engine)
        XCTAssertEqual([shown.item.requestID, "\(shown.position)/\(shown.total)"], ["b", "2/3"])
        await engine.show(itemID: try XCTUnwrap(shown.nextID))
        shown = try await ask(engine)
        XCTAssertEqual(shown.item.requestID, "c")
        await engine.show(itemID: try XCTUnwrap(shown.nextID))
        shown = try await ask(engine)
        XCTAssertEqual(shown.item.requestID, "a")
        XCTAssertEqual(service.lists, 1, "a tap on the arrow needs no request")
    }

    func testTheArrowsQuestionStaysWhenAnotherComesIn() async throws {
        service.items = [item("a"), item("b")]
        let engine = engine()
        _ = try await ask(engine)
        await engine.show(itemID: "question:b")
        clock.advance(10)
        service.items.append(item("c"))
        var shown = try await ask(engine)
        XCTAssertEqual([shown.item.requestID, "\(shown.position)/\(shown.total)"], ["b", "2/3"])
        // Answered on the desktop: back to the oldest.
        clock.advance(10)
        service.items = [item("a"), item("c")]
        shown = try await ask(engine)
        XCTAssertEqual(shown.item.requestID, "a")
    }

    func testOneQuestionHasNoArrow() async throws {
        service.items = [item("a")]
        let shown = try await ask(engine())
        XCTAssertNil(shown.nextID)
    }

    func testNothingWaits() async throws {
        let page = try await current(engine())
        guard case .nothing(let nothing) = page else { return XCTFail("\(page)") }
        XCTAssertFalse(nothing.isOld)
        XCTAssertNil(nothing.notice)
    }

    func testNamesTheSelectedServerWhenThereAreSeveral() async throws {
        service.items = [item("a")]
        box.loaded = .servers(AskServers(servers: [server, other], selectedID: other.id))
        let shown = try await ask(engine())
        XCTAssertEqual(shown.serverName, "Studio")
        XCTAssertEqual(shown.serverID, other.id)
    }

    func testAnotherSelectedServerStartsOver() async throws {
        service.items = [item("a"), item("b")]
        let engine = engine()
        _ = try await ask(engine)
        await engine.choose(serverID: server.id, requestID: "b", optionID: "No")
        box.loaded = .servers(AskServers(servers: [server, other], selectedID: other.id))
        let shown = try await ask(engine)
        XCTAssertEqual(shown.item.requestID, "a")
        XCTAssertNil(shown.chosen, "the first tap was for the other server's question")
        XCTAssertEqual(service.lists, 2)
    }

    func testWhatIsWrongIsSaid() async throws {
        func failing(_ failure: AskFailure) async throws -> AskPage {
            service.onList = { _ in throw failure }
            return try await current(engine())
        }
        box.loaded = .none
        var page = try await current(engine())
        XCTAssertEqual(page, .problem(.openApp))
        box.loaded = .locked
        page = try await current(engine())
        XCTAssertEqual(page, .problem(.locked))
        box.loaded = .servers(AskServers(servers: [], selectedID: nil))
        page = try await current(engine())
        XCTAssertEqual(page, .problem(.noServer))
        box.loaded = .servers(AskServers(servers: [server], selectedID: nil))
        page = try await failing(.unreachable)
        XCTAssertEqual(page, .problem(.unreachable(server: "Box")))
        page = try await failing(.signedOut)
        XCTAssertEqual(page, .problem(.signedOut(server: "Box")))
        page = try await failing(.tooOld)
        XCTAssertEqual(page, .problem(.tooOld(server: "Box")))
        page = try await failing(.refused)
        XCTAssertEqual(page, .problem(.refused(server: "Box")))
    }

    func testAQuestionStaysReadableWhenTheServerDropsOut() async throws {
        service.items = [item("a")]
        let engine = engine()
        _ = try await ask(engine)
        clock.advance(600)
        service.onList = { _ in throw AskFailure.unreachable }
        let shown = try await ask(engine)
        XCTAssertEqual(shown.warning, .unreachable(server: "Box"))
        let timeline = await engine.timeline()
        XCTAssertEqual(timeline.refreshAt, clock.now.addingTimeInterval(600), "it tries again sooner")
        // "Try again", and the server is back.
        service.onList = nil
        await engine.refresh()
        let again = try await ask(engine)
        XCTAssertNil(again.warning)
    }

    // MARK: - The state of the work

    private func work(_ asOf: Date, moving: Int = 3) -> AskStatus {
        AskStatus(asOf: asOf, moving: moving, stalled: 5, liveToday: 2,
                  livePerDay: [.init(date: "2026-12-29", count: 7), .init(date: "2026-12-30", count: 2)],
                  subjects: [.init(name: "Beds", moving: moving, stalled: 5, liveToday: 2)])
    }

    private func nothing(_ engine: AskEngine) async throws -> AskPage.Nothing {
        let page = try await current(engine)
        guard case .nothing(let nothing) = page else { throw NoQuestion(page: page) }
        return nothing
    }

    func testTheWorkStatusShowsOnlyWhileNothingWaits() async throws {
        service.status = .success(AskStatusAnswer(configured: true, status: work(clock.now)))
        service.items = [item("a")]
        let engine = engine()
        _ = try await ask(engine)
        XCTAssertEqual(service.statusReads, 0, "a question doesn't wait for it")

        service.items = []
        clock.advance(10)
        let calm = try await nothing(engine)
        XCTAssertEqual(calm.status?.moving, 3)
        XCTAssertNil(calm.statusHours)

        service.items = [item("b")]
        clock.advance(10)
        let asked = try await ask(engine)
        XCTAssertEqual(asked.item.requestID, "b")
        XCTAssertEqual(service.statusReads, 1)
    }

    func testAStatusThatCannotBeReadStaysAndSaysItsAge() async throws {
        let written = clock.now
        service.status = .success(AskStatusAnswer(configured: true, status: work(written)))
        let engine = engine()
        let timeline = await engine.timeline()
        XCTAssertTrue(timeline.pages.contains { $0.date == written.addingTimeInterval(AskMemory.listIsOld) })

        clock.advance(5.5 * 3600)
        for answer in [Result<AskStatusAnswer, AskFailure>.failure(.unreachable), .failure(.refused),
                       .success(AskStatusAnswer(configured: true, status: nil))] {
            service.status = answer
            let old = try await nothing(engine)
            XCTAssertEqual(old.status?.moving, 3)
            XCTAssertEqual(old.statusHours, 5)
        }
        // The program was taken away, or the server is an older one.
        service.status = .success(AskStatusAnswer(configured: false, status: nil))
        let without = try await nothing(engine)
        XCTAssertNil(without.status)
    }

    func testTheLastAnswerHasThePageToItselfFirst() async throws {
        service.status = .success(AskStatusAnswer(configured: true, status: work(clock.now)))
        service.items = [item("a")]
        let engine = engine()
        _ = try await ask(engine)
        await engine.choose(serverID: server.id, requestID: "a", optionID: "No")
        clock.advance(2)
        await engine.send(serverID: server.id, requestID: "a", optionID: "No")
        clock.advance(5)
        let after = try await nothing(engine)
        XCTAssertEqual(after.notice, .answered("No"))
        XCTAssertNil(after.status)
        clock.advance(AskMemory.noticeHolds)
        let later = try await nothing(engine)
        XCTAssertEqual(later.status?.moving, 3)
    }

    func testAnotherServersStatusIsNotShown() async throws {
        service.status = .success(AskStatusAnswer(configured: true, status: work(clock.now)))
        let engine = engine()
        let first = try await nothing(engine)
        XCTAssertNotNil(first.status)
        service.status = .failure(.unreachable)
        box.loaded = .servers(AskServers(servers: [server, other], selectedID: other.id))
        let second = try await nothing(engine)
        XCTAssertNil(second.status)
    }

    func testTheRowsAddUpAndTheBusiestComeFirst() throws {
        let subjects = (1...11).map {
            AskStatus.Subject(name: "S\($0)", moving: $0 % 4, stalled: $0, liveToday: $0 % 3)
        } + [AskStatus.Subject(name: "Idle", moving: 0, stalled: 0, liveToday: 0)]
        let status = AskStatus(asOf: clock.now, moving: 0, stalled: 0, liveToday: 0, livePerDay: [], subjects: subjects)
        let rows = status.rows(others: "Others")
        XCTAssertEqual(rows.count, AskStatus.maxRows)
        XCTAssertEqual(rows.last?.name, "Others")
        XCTAssertEqual(rows.first?.name, "S11", "3 moving and 2 live")
        for key in [\AskStatus.Subject.moving, \.stalled, \.liveToday] {
            XCTAssertEqual(rows.reduce(0) { $0 + $1[keyPath: key] }, subjects.reduce(0) { $0 + $1[keyPath: key] })
        }
        let few = AskStatus(asOf: clock.now, moving: 0, stalled: 0, liveToday: 0, livePerDay: [],
                            subjects: Array(subjects.prefix(8)))
        XCTAssertFalse(few.rows(others: "Others").contains { $0.name == "Others" })
    }

    func testReadsTheServersAnswer() throws {
        let json = """
        {"configured": true, "status": {"asOf": "2026-12-30T23:31:29+02:00", "moving": 19, "stalled": 46, "liveToday": 24,
         "liveWeek": 111, "livePerDay": [{"date": "2026-12-30", "count": 24}],
         "subjects": [{"name": "Beds", "moving": 7, "stalled": 9, "liveToday": 7, "liveWeek": 30}]}}
        """
        let answer = try CodegJSON.decoder.decode(AskStatusAnswer.self, from: Data(json.utf8))
        XCTAssertEqual(answer.status?.liveToday, 24)
        XCTAssertEqual(answer.status?.subjects.first?.open, 16)
        XCTAssertEqual(answer.status?.asOf, ISO8601.parse("2026-12-30T21:31:29Z"))
        let none = try CodegJSON.decoder.decode(AskStatusAnswer.self, from: Data(#"{"configured":false,"status":null}"#.utf8))
        XCTAssertNil(none.status)
    }

    func testAnOldListSaysSoOnTime() async throws {
        service.items = [item("a")]
        let engine = engine()
        let read = clock.now
        let timeline = await engine.timeline()
        XCTAssertEqual(timeline.refreshAt, read.addingTimeInterval(30 * 60))
        XCTAssertEqual(timeline.pages.map(\.date), [read, read.addingTimeInterval(60 * 60)])
        guard case .ask(let old)? = timeline.pages.last?.page else { return XCTFail() }
        XCTAssertEqual(old.warning, .old(since: read))
    }

    // MARK: - Two taps

    /// The first tap, and the moment a person needs for the second.
    private func choose(_ engine: AskEngine, _ requestID: String, _ option: String) async {
        await engine.choose(serverID: server.id, requestID: requestID, optionID: option)
        clock.advance(1.5)
    }

    private func send(_ engine: AskEngine, _ requestID: String, _ option: String) async {
        await engine.send(serverID: server.id, requestID: requestID, optionID: option)
    }

    func testOneTapSendsNothing() async throws {
        service.items = [item("a"), item("b")]
        let engine = engine()
        _ = try await ask(engine)
        await choose(engine, "a", "Yes (Recommended)")
        let shown = try await ask(engine)
        XCTAssertEqual(shown.chosen?.title, "Yes")
        XCTAssertEqual(service.sent.count, 0)

        await engine.back()
        let back = try await ask(engine)
        XCTAssertNil(back.chosen)
        XCTAssertEqual(back.item.requestID, "a")
        XCTAssertEqual(service.sent.count, 0)
        XCTAssertEqual(service.lists, 1)
    }

    func testTheFirstTapRunsOut() async throws {
        service.items = [item("a")]
        let engine = engine()
        _ = try await ask(engine)
        await choose(engine, "a", "No")
        let timeline = await engine.timeline()
        XCTAssertEqual(timeline.pages.count, 3)
        guard case .ask(let later) = timeline.pages[1].page else { return XCTFail() }
        XCTAssertEqual(timeline.pages[1].date, clock.now.addingTimeInterval(AskMemory.choiceHolds - 1.5))
        XCTAssertNil(later.chosen, "iOS shows the question again without waking the widget")
        // A tap on a page iOS had not replaced yet.
        clock.advance(AskMemory.choiceHolds + 60)
        await send(engine, "a", "No")
        XCTAssertEqual(service.sent.count, 0)
    }

    func testTheSecondTapSendsThatOptionAndTheNextQuestionIsThere() async throws {
        service.items = [item("a"), item("b"), item("c")]
        let engine = engine()
        _ = try await ask(engine)
        await engine.show(itemID: "question:b")
        await choose(engine, "b", "Yes (Recommended)")
        await send(engine, "b", "Yes (Recommended)")
        XCTAssertEqual(service.sent.map(\.requestID), ["b"])
        XCTAssertEqual(service.sent.map(\.option), ["Yes (Recommended)"], "the agent gets its own label back")
        let shown = try await ask(engine)
        XCTAssertEqual(shown.notice, .answered("Yes"))
        XCTAssertEqual(shown.item.requestID, "c", "the one after it, not the oldest again")
        XCTAssertEqual(shown.total, 2)

        // The notice goes by itself.
        let timeline = await engine.timeline()
        guard case .ask(let later) = timeline.pages[1].page else { return XCTFail() }
        XCTAssertEqual(timeline.pages[1].date, clock.now.addingTimeInterval(AskMemory.noticeHolds))
        XCTAssertNil(later.notice)
    }

    func testTheLastAnswerLeavesNothing() async throws {
        service.items = [item("a")]
        let engine = engine()
        _ = try await ask(engine)
        await choose(engine, "a", "No")
        await send(engine, "a", "No")
        let page = try await current(engine)
        guard case .nothing(let nothing) = page else { return XCTFail("\(page)") }
        XCTAssertEqual(nothing.notice, .answered("No"))
    }

    func testTheThirdAnswerOfTheLargeSizeIsTheOneSent() async throws {
        service.items = [item("a", ["Now (Recommended)", "Tomorrow", "Never"]), item("b")]
        let engine = engine()
        _ = try await ask(engine)
        await engine.choose(serverID: server.id, requestID: "a", optionID: "Never")
        let chosen = try await ask(engine)
        XCTAssertEqual(chosen.chosen?.title, "Never")
        clock.advance(2)
        await engine.send(serverID: server.id, requestID: "a", optionID: "Never")
        XCTAssertEqual(service.sent.map(\.option), ["Never"])
        let next = try await ask(engine)
        XCTAssertEqual(next.item.requestID, "b")
        XCTAssertEqual(next.notice, .answered("Never"))
    }

    /// The list kept by the version before has options without a detail.
    func testReadsWhatTheVersionBeforeKept() throws {
        let kept = AskOption(id: "Yes", title: "Yes", recommended: true, detail: "Does it")
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(kept)) as? [String: Any])
        XCTAssertNotNil(json.removeValue(forKey: "detail"))
        let read = try JSONDecoder().decode(AskOption.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(read, AskOption(id: "Yes", title: "Yes", recommended: true))
    }

    func testSendingNeedsTheFirstTap() async throws {
        service.items = [item("a"), item("b")]
        let engine = engine()
        _ = try await ask(engine)
        await send(engine, "a", "No")
        await choose(engine, "a", "No")
        await send(engine, "a", "Yes (Recommended)")
        XCTAssertEqual(service.sent.count, 0, "another option than the one chosen")
        await choose(engine, "a", "No")
        await send(engine, "b", "No")
        XCTAssertEqual(service.sent.count, 0, "another question than the one chosen")
        await choose(engine, "a", "Maybe")
        await send(engine, "a", "Maybe")
        XCTAssertEqual(service.sent.count, 0, "no such option")
    }

    /// "Send answer" comes up where the first option was.
    func testAnAccidentalDoubleTapSendsNothing() async throws {
        service.items = [item("a")]
        let engine = engine()
        _ = try await ask(engine)
        await engine.choose(serverID: server.id, requestID: "a", optionID: "No")
        clock.advance(0.3)
        await send(engine, "a", "No")
        XCTAssertEqual(service.sent.count, 0)
        XCTAssertEqual(service.lists, 1)
        let shown = try await ask(engine)
        XCTAssertEqual(shown.chosen?.id, "No", "the second tap is still asked for")
        clock.advance(0.9)
        await send(engine, "a", "No")
        XCTAssertEqual(service.sent.map(\.option), ["No"])
    }

    /// A push's refresh that asked for the list before the answer, and got it
    /// after.
    func testAnOldListDoesNotBringAnAnsweredQuestionBack() async throws {
        service.items = [item("a"), item("b")]
        let old = service.items
        let engine = engine()
        _ = try await ask(engine)
        await choose(engine, "a", "No")
        await send(engine, "a", "No")
        clock.advance(10)
        service.items = old
        let shown = try await ask(engine)
        XCTAssertEqual(shown.item.requestID, "b")
        XCTAssertEqual(shown.total, 1)
    }

    /// iOS may fold a push's refresh into the render after a tap, which reads
    /// nothing.
    func testItLooksAgainSoonAfterATap() async throws {
        service.items = [item("a"), item("b")]
        let engine = engine()
        _ = try await ask(engine)
        await engine.show(itemID: "question:b")
        let timeline = await engine.timeline()
        XCTAssertEqual(service.lists, 1)
        XCTAssertEqual(timeline.refreshAt, clock.now.addingTimeInterval(60))
    }

    func testAnErrorAfterTheServerTookItIsNotCalledUnsent() async throws {
        service.items = [item("a"), item("b")]
        let engine = engine()
        _ = try await ask(engine)
        await choose(engine, "a", "No")
        service.afterAnswer = { throw AskFailure.refused }
        await send(engine, "a", "No")
        let shown = try await ask(engine)
        XCTAssertEqual(shown.notice, .unsure)
        XCTAssertEqual(shown.item.requestID, "b")
    }

    func testTappingTwiceSendsOnce() async throws {
        service.items = [item("a"), item("b")]
        let engine = engine()
        _ = try await ask(engine)
        await choose(engine, "a", "No")
        async let first: Void = send(engine, "a", "No")
        async let second: Void = send(engine, "a", "No")
        _ = await (first, second)
        await send(engine, "a", "No")
        XCTAssertEqual(service.sent.map(\.requestID), ["a"])
        let shown = try await ask(engine)
        XCTAssertEqual(shown.notice, .answered("No"))
    }

    // MARK: - An answer that can't go out

    func testAnsweredElsewhereSendsNothing() async throws {
        service.items = [item("a"), item("b")]
        let engine = engine()
        _ = try await ask(engine)
        await choose(engine, "a", "No")
        // The desktop was faster, and the agent asked something new.
        service.items = [item("b"), item("d")]
        await send(engine, "a", "No")
        XCTAssertEqual(service.sent.count, 0)
        let shown = try await ask(engine)
        XCTAssertEqual(shown.notice, .handledElsewhere)
        XCTAssertEqual(shown.item.requestID, "b")
    }

    func testAChangedQuestionSendsNothing() async throws {
        service.items = [item("a")]
        let engine = engine()
        _ = try await ask(engine)
        await choose(engine, "a", "No")
        service.items = [item("a", text: "Something else?")]
        await send(engine, "a", "No")
        XCTAssertEqual(service.sent.count, 0)
        let shown = try await ask(engine)
        XCTAssertEqual(shown.item.text, "Something else?")
        XCTAssertNil(shown.chosen)
    }

    func testAServerThatIsDownKeepsTheQuestion() async throws {
        service.items = [item("a")]
        let engine = engine()
        _ = try await ask(engine)
        await choose(engine, "a", "No")
        service.onList = { _ in throw AskFailure.unreachable }
        await send(engine, "a", "No")
        XCTAssertEqual(service.sent.count, 0)
        let shown = try await ask(engine)
        XCTAssertEqual(shown.notice, .notSent(.unreachable))
        XCTAssertEqual(shown.item.requestID, "a")
        XCTAssertNil(shown.chosen)
    }

    func testARefusedAnswerIsNotCalledSent() async throws {
        service.items = [item("a")]
        let engine = engine()
        _ = try await ask(engine)
        await choose(engine, "a", "No")
        service.onAnswer = { throw AskFailure.signedOut }
        await send(engine, "a", "No")
        var shown = try await ask(engine)
        XCTAssertEqual(shown.notice, .notSent(.signedOut))
        XCTAssertEqual(shown.item.requestID, "a")

        // The connection broke before the server had it: it still waits.
        await choose(engine, "a", "No")
        service.onAnswer = { throw AskFailure.unreachable }
        await send(engine, "a", "No")
        shown = try await ask(engine)
        XCTAssertEqual(shown.notice, .notSent(.unreachable))
        XCTAssertEqual(service.sent.count, 0)
    }

    func testABrokenConnectionAfterSendingIsNotCalledSentEither() async throws {
        service.items = [item("a"), item("b")]
        let engine = engine()
        _ = try await ask(engine)
        await choose(engine, "a", "No")
        service.afterAnswer = { throw AskFailure.unreachable }
        await send(engine, "a", "No")
        XCTAssertEqual(service.sent.count, 1)
        let shown = try await ask(engine)
        XCTAssertEqual(shown.notice, .unsure)
        XCTAssertEqual(shown.item.requestID, "b")
        let timeline = await engine.timeline()
        XCTAssertEqual(timeline.refreshAt, clock.now.addingTimeInterval(60), "it looks again soon")
    }

    func testAnAcceptedAnswerCountsWhenTheNextListFails() async throws {
        service.items = [item("a"), item("b")]
        let engine = engine()
        _ = try await ask(engine)
        await choose(engine, "a", "No")
        service.onList = { if $0 == 3 { throw AskFailure.unreachable } }
        await send(engine, "a", "No")
        let shown = try await ask(engine)
        XCTAssertEqual(shown.notice, .answered("No"))
        XCTAssertEqual(shown.item.requestID, "b")
        XCTAssertEqual(shown.total, 1)
    }

    func testAnItemTheServerKeepsIsNotCalledSent() async throws {
        service.items = [item("a")]
        let engine = engine()
        _ = try await ask(engine)
        await choose(engine, "a", "No")
        let kept = service.items
        service.onList = { [service] in if $0 == 3 { service!.items = kept } }
        await send(engine, "a", "No")
        let shown = try await ask(engine)
        XCTAssertEqual(shown.notice, .notSent(.refused))
        XCTAssertEqual(shown.item.requestID, "a")
    }

    // MARK: - Links and storage

    func testLinksIntoTheApp() throws {
        let url = try XCTUnwrap(AskLink.url(conversationID: 42, serverID: server.id, scheme: "codegplus"))
        XCTAssertEqual(url.absoluteString, "codegplus://waiting/42?server=\(server.id.uuidString)")
        let parsed = try XCTUnwrap(AskLink.parse(url))
        XCTAssertEqual(parsed.conversationID, 42)
        XCTAssertEqual(parsed.serverID, server.id)
        for odd in ["codegplus://waiting/42", "codegplus://waiting/x?server=\(server.id)", "codegplus://waiting/42?server=box",
                    "codegplus://conversation/42?server=\(server.id)", "codegplus://waiting/-1?server=\(server.id)"] {
            XCTAssertNil(AskLink.parse(try XCTUnwrap(URL(string: odd))), odd)
        }
    }

    func testMemorySurvivesTheExtensionsRestart() async throws {
        service.items = [item("a"), item("b")]
        let first = engine()
        _ = try await ask(first)
        await choose(first, "a", "No")
        let again = engine()
        let shown = try await ask(again)
        XCTAssertEqual(shown.chosen?.id, "No")
        XCTAssertEqual(service.lists, 1)
    }
}
