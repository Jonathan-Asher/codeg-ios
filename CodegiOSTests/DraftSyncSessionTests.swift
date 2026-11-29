import XCTest
@testable import Codeg

/// Draft sync on a session screen, against a mock codeg server: the draft
/// typed on the desk shows in the message bar, what is typed here goes to the
/// server, a send clears it everywhere, and the event reaches the screen from
/// the app's sockets. The rules themselves are in ``DraftSyncTests``.
@MainActor
final class DraftSyncSessionTests: XCTestCase {
    private var server: MockCodegServer!
    private var models: [SessionDetailViewModel] = []

    override func setUp() async throws {
        server = MockCodegServer()
    }

    override func tearDown() async throws {
        models.forEach { $0.teardown() }
        models = []
        server = nil
    }

    private static func draftJSON(_ text: String, rev: Int, client: String = "desk.1") -> String {
        """
        {"conversationId": \(Fixtures.conversationID), "text": \(Fixtures.quoted(text)), "doc": null,
         "rev": \(rev), "updatedAt": "2026-11-29T10:00:00Z", "clientId": "\(client)", "deviceId": "mac",
         "deviceName": "Studio", "deviceKind": "desktop"}
        """
    }

    /// The server's answer to a save, as `conversation_draft_service` gives it.
    private func serveSaves() {
        var rev = 0
        server.on("set_conversation_draft") { call in
            rev += 1
            let text = call.body["text"] as? String ?? ""
            return .body(#"{"status": "saved", "draft": \#(Self.draftJSON(text, rev: rev, client: "ios-test"))}"#)
        }
    }

    private func openSession(draft: String? = nil, enabled: Bool = true) async -> SessionDetailViewModel {
        server.on("get_folder_conversation") { _ in .body(Fixtures.detail()) }
        server.on("acp_connect") { _ in .body(#""conn-1""#) }
        server.on("get_conversation_draft") { _ in .body(draft.map { Self.draftJSON($0, rev: 3) } ?? "null") }
        serveSaves()
        let model = SessionDetailViewModel(client: server.client, conversationID: Fixtures.conversationID) { _ in
            StreamFactory([]).make()
        }
        model.draftSyncEnabled = { enabled }
        model.draftSyncIdentity = {
            DraftSyncController.Identity(clientID: "ios-test", deviceID: "phone-1", deviceName: "iPhone")
        }
        models.append(model)
        await model.load()
        XCTAssertEqual(model.phase, .loaded)
        return model
    }

    func testOpeningASessionShowsTheDraftTypedOnTheDesk() async {
        let model = await openSession(draft: "half typed on the desk")
        let shown = await eventually { model.draft == "half typed on the desk" }
        XCTAssertTrue(shown)
        XCTAssertEqual(server.calls("get_conversation_draft").first?.body["conversationId"] as? Int,
                       Fixtures.conversationID)
    }

    func testWhatIsTypedHereGoesToTheServer() async {
        let model = await openSession()
        _ = await eventually { model.draftSync?.isAttached == true }
        model.draft = "check the logs"
        let saved = await eventually { !self.server.calls("set_conversation_draft").isEmpty }
        XCTAssertTrue(saved)
        let body = server.calls("set_conversation_draft").last?.body ?? [:]
        XCTAssertEqual(body["text"] as? String, "check the logs")
        XCTAssertEqual(body["baseRev"] as? Int, 0)
        XCTAssertEqual(body["force"] as? Bool, false)
        XCTAssertEqual(body["clientId"] as? String, "ios-test")
        XCTAssertEqual(body["deviceId"] as? String, "phone-1")
        XCTAssertEqual(body["deviceName"] as? String, "iPhone")
        XCTAssertEqual(body["deviceKind"] as? String, "ios")
        XCTAssertNil(body["doc"], "the iPhone sends text only")
    }

    func testQueueingTheDraftClearsItEverywhere() async {
        let model = await openSession(draft: "ship it")
        _ = await eventually { model.draft == "ship it" }
        model.queueDraft()
        let cleared = await eventually {
            self.server.calls("set_conversation_draft").contains {
                $0.body["text"] as? String == "" && $0.body["force"] as? Bool == true
            }
        }
        XCTAssertTrue(cleared)
    }

    func testTheDesksEventReachesTheScreenFromTheAppsSockets() async {
        let model = await openSession()
        _ = await eventually { model.draftSync?.isAttached == true }
        let frame = #"{"channel": "conversation-draft://changed", "payload": \#(Self.draftJSON("from the desk", rev: 1))}"#
        let routed = EventStream.route(Data(frame.utf8))
        XCTAssertTrue(routed.frames.isEmpty)
        guard let global = routed.global else { return XCTFail("forwarded") }
        XCTAssertEqual(global.channel, DraftSyncCenter.channel)
        DraftSyncCenter.shared.receive(channel: global.channel, payload: global.payload,
                                       from: server.client.baseURL)
        XCTAssertEqual(model.draft, "from the desk")
        XCTAssertNil(model.draftSyncNotice)
    }

    func testUnsavedEditsAreAskedAboutNotOverwritten() async {
        let model = await openSession()
        _ = await eventually { model.draftSync?.isAttached == true }
        model.draft = "mine"
        DraftSyncCenter.shared.receive(channel: DraftSyncCenter.channel,
                                       payload: Data(Self.draftJSON("theirs", rev: 1).utf8),
                                       from: server.client.baseURL)
        XCTAssertEqual(model.draft, "mine")
        XCTAssertEqual(model.draftSyncNotice?.deviceName, "Studio")
        XCTAssertEqual(DraftChangedBanner.title(model.draftSyncNotice!), "Draft changed on Studio")
        model.takeRemoteDraft()
        XCTAssertEqual(model.draft, "theirs")
        XCTAssertNil(model.draftSyncNotice)
    }

    func testWithTheSettingOffNothingIsSentOrTaken() async {
        let model = await openSession(draft: "from the desk", enabled: false)
        model.draft = "kept here"
        try? await Task.sleep(for: .milliseconds(900))
        XCTAssertTrue(server.calls("get_conversation_draft").isEmpty)
        XCTAssertTrue(server.calls("set_conversation_draft").isEmpty)
        DraftSyncCenter.shared.receive(channel: DraftSyncCenter.channel,
                                       payload: Data(Self.draftJSON("theirs", rev: 9).utf8),
                                       from: server.client.baseURL)
        XCTAssertEqual(model.draft, "kept here")
    }

    func testTheBannerNamesTheDevice() {
        XCTAssertEqual(DraftChangedBanner.deviceLabel(.init(deviceName: " Studio ", deviceKind: "desktop",
                                                            cleared: false, rev: 1)), "Studio")
        XCTAssertEqual(DraftChangedBanner.deviceLabel(.init(deviceName: nil, deviceKind: "web",
                                                            cleared: false, rev: 1)), "a browser")
        XCTAssertEqual(DraftChangedBanner.title(.init(deviceName: "Studio", deviceKind: "desktop",
                                                      cleared: true, rev: 1)), "Draft cleared on Studio")
    }
}
