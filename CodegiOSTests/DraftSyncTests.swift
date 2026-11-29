import XCTest
@testable import Codeg

/// Draft sync's rules (``DraftSyncController``) against a stand-in server that
/// keeps the draft as codeg's `conversation_draft_service` does, and the
/// routing of `conversation-draft://changed` (``DraftSyncCenter``).
@MainActor
final class DraftSyncTests: XCTestCase {
    private static let conv = 7

    /// The server's draft and every save it was asked for.
    @MainActor
    final class FakeServer {
        var draft: ConversationDraft?
        var saves: [SetConversationDraftBody] = []
        var failNextSave = false
        /// Holds the next save's answer until `release()`.
        var holdNextSave = false
        private var held: CheckedContinuation<Void, Never>?

        init(_ draft: ConversationDraft? = nil) { self.draft = draft }

        func load(_ id: Int) async throws -> ConversationDraft? { draft }

        func save(_ body: SetConversationDraftBody) async throws -> ConversationDraftSaveResult {
            if holdNextSave {
                holdNextSave = false
                await withCheckedContinuation { held = $0 }
            }
            if failNextSave {
                failNextSave = false
                throw URLError(.notConnectedToInternet)
            }
            saves.append(body)
            let shown = draft ?? ConversationDraft(conversationId: body.conversationId, text: "", rev: 0)
            if shown.text == body.text { return ConversationDraftSaveResult(status: "unchanged", draft: shown) }
            if !body.force, body.baseRev != shown.rev {
                return ConversationDraftSaveResult(status: "conflict", draft: shown)
            }
            let stored = ConversationDraft(conversationId: body.conversationId, text: body.text, rev: shown.rev + 1,
                                           clientId: body.clientId, deviceId: body.deviceId,
                                           deviceName: body.deviceName, deviceKind: body.deviceKind)
            draft = stored
            return ConversationDraftSaveResult(status: "saved", draft: stored)
        }

        func release() {
            held?.resume()
            held = nil
        }

        /// The desk saves, as its own client would.
        @discardableResult
        func deskSaves(_ text: String) -> ConversationDraft {
            let rev = (draft?.rev ?? 0) + 1
            let stored = ConversationDraft(conversationId: DraftSyncTests.conv, text: text, rev: rev,
                                           clientId: "desk.1", deviceId: "mac", deviceName: "Studio",
                                           deviceKind: "desktop")
            draft = stored
            return stored
        }
    }

    private var server: FakeServer!
    private var bar = ""
    private var readable = true
    private var notices: [DraftSyncController.Notice?] = []
    private var controller: DraftSyncController!

    private func make(_ server: FakeServer, bar text: String = "", deviceID: String = "phone") {
        self.server = server
        bar = text
        let controller = DraftSyncController(
            conversationID: Self.conv,
            identity: .init(clientID: "ios-1", deviceID: deviceID, deviceName: "iPhone"),
            load: { [server] id in try await server.load(id) },
            save: { [server] body in try await server.save(body) },
            readLocal: { [weak self] in
                guard let self, self.readable else { return nil }
                return self.bar
            },
            applyRemote: { [weak self] draft in self?.bar = draft.text }
        )
        controller.debounce = .milliseconds(20)
        controller.onNotice = { [weak self] in self?.notices.append($0) }
        self.controller = controller
    }

    private func type(_ text: String) {
        bar = text
        controller.localChanged()
    }

    private func until(_ condition: () -> Bool, timeout: TimeInterval = 3) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline { return false }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }

    /// Long enough for a debounce and a save to have happened, had they.
    private func settle() async {
        try? await Task.sleep(for: .milliseconds(80))
    }

    // MARK: - Opening a session

    func testOpeningSavesTheBarsDraftWhenTheServerHasNone() async {
        make(FakeServer(), bar: "half a thought")
        await controller.attach()
        let saved = await until { self.server.saves.count == 1 }
        XCTAssertTrue(saved)
        XCTAssertEqual(server.saves.first, SetConversationDraftBody(
            conversationId: Self.conv, text: "half a thought", baseRev: 0, force: false, clientId: "ios-1",
            deviceId: "phone", deviceName: "iPhone", deviceKind: "ios"))
        XCTAssertEqual(server.draft?.rev, 1)
    }

    func testOpeningPutsTheServersDraftIntoAnEmptyBar() async {
        make(FakeServer(ConversationDraft(conversationId: Self.conv, text: "from the desk", rev: 4,
                                          deviceId: "mac", deviceName: "Studio")))
        await controller.attach()
        XCTAssertEqual(bar, "from the desk")
        await settle()
        XCTAssertTrue(server.saves.isEmpty, "nothing to save back")
        XCTAssertTrue(notices.isEmpty)
    }

    func testOpeningAsksWhenTheDesksDraftDiffersFromThisOne() async {
        make(FakeServer(ConversationDraft(conversationId: Self.conv, text: "desk's", rev: 2, deviceId: "mac",
                                          deviceName: "Studio", deviceKind: "desktop")), bar: "phone's")
        await controller.attach()
        await settle()
        XCTAssertEqual(bar, "phone's")
        XCTAssertTrue(server.saves.isEmpty)
        XCTAssertEqual(notices.last ?? nil, DraftSyncController.Notice(deviceName: "Studio", deviceKind: "desktop",
                                                                     cleared: false, rev: 2))
    }

    func testOpeningPrefersThisBarOverAnOlderCopyThisPhoneSaved() async {
        make(FakeServer(ConversationDraft(conversationId: Self.conv, text: "fix th", rev: 5, deviceId: "phone")),
             bar: "fix the build")
        await controller.attach()
        let saved = await until { self.server.draft?.text == "fix the build" }
        XCTAssertTrue(saved)
        XCTAssertEqual(server.saves.last?.baseRev, 5)
        XCTAssertTrue(notices.isEmpty)
    }

    // MARK: - Typing

    func testTypingSavesOnceItPausesWithTheLatestText() async {
        make(FakeServer())
        await controller.attach()
        type("r")
        type("re")
        type("ref")
        let saved = await until { self.server.saves.count == 1 }
        XCTAssertTrue(saved)
        XCTAssertEqual(server.saves.map(\.text), ["ref"])
        type("refactor")
        let again = await until { self.server.saves.count == 2 }
        XCTAssertTrue(again)
        XCTAssertEqual(server.saves.map(\.baseRev), [0, 1])
    }

    func testTypingDuringASaveSavesAgainAfterIt() async {
        make(FakeServer())
        await controller.attach()
        server.holdNextSave = true
        type("one")
        let saving = await until { self.controller.isSaving }
        XCTAssertTrue(saving)
        type("one two")
        await settle()
        server.release()
        let done = await until { self.server.draft?.text == "one two" }
        XCTAssertTrue(done)
        XCTAssertEqual(server.draft?.rev, 2)
    }

    // MARK: - Another device's draft

    func testADesksChangeLandsLiveWhileTheBarIsInSync() async {
        make(FakeServer())
        await controller.attach()
        type("check the")
        _ = await until { self.server.saves.count == 1 }
        controller.receive(server.deskSaves("check the logs"))
        XCTAssertEqual(bar, "check the logs")
        XCTAssertTrue(notices.isEmpty)
    }

    func testUnsavedEditsAreNeverOverwrittenTheBarAsksAndSavesNothing() async {
        make(FakeServer())
        await controller.attach()
        type("check the")
        _ = await until { self.server.saves.count == 1 }
        type("check the build")
        controller.receive(server.deskSaves("check the logs"))
        XCTAssertEqual(bar, "check the build")
        XCTAssertEqual((notices.last ?? nil)?.deviceName, "Studio")
        XCTAssertNotNil(controller.notice)
        type("check the build now")
        await settle()
        XCTAssertEqual(server.saves.map(\.text), ["check the"])
    }

    func testUseItTakesTheDesksDraft() async {
        make(FakeServer())
        await controller.attach()
        type("mine")
        controller.receive(server.deskSaves("theirs"))
        controller.takeRemote()
        XCTAssertEqual(bar, "theirs")
        XCTAssertNil(notices.last ?? nil)
        controller.receive(server.deskSaves("theirs, again"))
        XCTAssertEqual(bar, "theirs, again", "in sync again")
    }

    func testKeepMineSavesTheBarOverIt() async {
        make(FakeServer())
        await controller.attach()
        type("mine")
        let theirs = server.deskSaves("theirs")
        controller.receive(theirs)
        controller.keepLocal()
        let saved = await until { self.server.draft?.text == "mine" }
        XCTAssertTrue(saved)
        XCTAssertEqual(server.saves.last?.baseRev, theirs.rev)
        XCTAssertNil(controller.notice)
        XCTAssertEqual(bar, "mine")
    }

    func testARefusedSaveAsksAboutTheNewerDraft() async {
        make(FakeServer())
        await controller.attach()
        type("phone")
        server.deskSaves("desk") // its event never reached this phone
        let asked = await until { self.controller.notice != nil }
        XCTAssertTrue(asked)
        XCTAssertEqual(server.saves.last?.text, "phone")
        XCTAssertEqual(server.draft?.text, "desk")
        XCTAssertEqual(controller.notice?.rev, 1)
    }

    func testItsOwnEchoAndOlderRevisionsAreIgnored() async {
        make(FakeServer())
        await controller.attach()
        type("mine")
        _ = await until { self.server.saves.count == 1 }
        let own = server.draft!
        controller.receive(ConversationDraft(conversationId: Self.conv, text: "other", rev: own.rev, clientId: "desk.1"))
        XCTAssertEqual(bar, "mine")
        controller.receive(ConversationDraft(conversationId: Self.conv + 1, text: "elsewhere", rev: 99,
                                             clientId: "desk.1"))
        XCTAssertEqual(bar, "mine")
    }

    func testASendOnTheDeskEmptiesABarThatWasInSync() async {
        make(FakeServer(ConversationDraft(conversationId: Self.conv, text: "ship it", rev: 1, deviceId: "mac")))
        await controller.attach()
        XCTAssertEqual(bar, "ship it")
        controller.receive(server.deskSaves(""))
        XCTAssertEqual(bar, "")
        XCTAssertTrue(notices.isEmpty)
    }

    func testASendOnTheDeskAsksBeforeEmptyingUnsavedEdits() async {
        make(FakeServer(ConversationDraft(conversationId: Self.conv, text: "ship it", rev: 1, deviceId: "mac")))
        await controller.attach()
        type("ship it now")
        controller.receive(server.deskSaves(""))
        XCTAssertEqual(bar, "ship it now")
        XCTAssertEqual(controller.notice?.cleared, true)
    }

    // MARK: - Sending

    func testSendingClearsTheDraftEverywhereWhateverTheRevision() async {
        make(FakeServer())
        await controller.attach()
        type("go")
        _ = await until { self.server.saves.count == 1 }
        type("go now")
        controller.receive(server.deskSaves("go later"))
        bar = ""
        controller.sent()
        XCTAssertNil(controller.notice)
        let cleared = await until { self.server.draft?.text == "" }
        XCTAssertTrue(cleared)
        XCTAssertEqual(server.saves.last?.force, true)
        type("next")
        let next = await until { self.server.draft?.text == "next" }
        XCTAssertTrue(next)
        XCTAssertEqual(server.draft?.rev, 4)
    }

    func testSendingDuringASaveClearsAfterIt() async {
        make(FakeServer())
        await controller.attach()
        server.holdNextSave = true
        type("almost")
        let saving = await until { self.controller.isSaving }
        XCTAssertTrue(saving)
        bar = ""
        controller.sent()
        server.release()
        let cleared = await until { self.server.saves.count == 2 }
        XCTAssertTrue(cleared)
        XCTAssertEqual(server.saves.map(\.text), ["almost", ""])
        XCTAssertEqual(server.saves.map(\.force), [false, true])
        XCTAssertEqual(server.draft?.text, "")
    }

    // MARK: - Paused, unreadable, back after a while

    func testNothingIsSavedOrAppliedWhilePaused() async {
        make(FakeServer())
        await controller.attach()
        controller.setPaused(true)
        type("not yet")
        controller.sent()
        controller.receive(server.deskSaves("theirs"))
        await settle()
        XCTAssertTrue(server.saves.isEmpty)
        XCTAssertEqual(bar, "not yet")
        bar = ""
        controller.setPaused(false)
        XCTAssertEqual(bar, "theirs")
    }

    func testABarThatCantBeReadYetWaitsForTheNextLook() async {
        make(FakeServer(ConversationDraft(conversationId: Self.conv, text: "from the desk", rev: 4, deviceId: "mac")))
        readable = false
        await controller.attach()
        XCTAssertEqual(bar, "")
        readable = true
        controller.receive(server.deskSaves("from the desk, more"))
        XCTAssertEqual(bar, "from the desk, more")
    }

    func testAttachingAgainCatchesUpWithADraftSavedMeanwhile() async {
        make(FakeServer())
        await controller.attach()
        type("before")
        _ = await until { self.server.saves.count == 1 }
        server.deskSaves("while away")
        await controller.attach()
        XCTAssertEqual(bar, "while away")
    }

    func testAttachingAgainSavesWhatWasTypedOffline() async {
        make(FakeServer())
        await controller.attach()
        type("before")
        _ = await until { self.server.saves.count == 1 }
        server.failNextSave = true
        type("before and during")
        await settle()
        XCTAssertEqual(server.draft?.text, "before")
        await controller.attach()
        let saved = await until { self.server.draft?.text == "before and during" }
        XCTAssertTrue(saved)
    }

    // MARK: - Routing the event

    func testTheCenterHandsTheEventToThatServersSessionOnly() async {
        make(FakeServer())
        await controller.attach()
        let center = DraftSyncCenter()
        let url = URL(string: "https://box.example/codeg/")!
        center.register(controller, baseURL: url)
        let payload = Data(#"""
        {"conversationId": 7, "text": "from the desk", "doc": {"type": "doc"}, "rev": 1,
         "updatedAt": "2026-11-29T10:00:00Z", "clientId": "desk.1", "deviceId": "mac",
         "deviceName": "Studio", "deviceKind": "desktop"}
        """#.utf8)
        center.receive(channel: DraftSyncCenter.channel, payload: payload,
                       from: URL(string: "https://other.example")!)
        XCTAssertEqual(bar, "", "another server's conversation 7")
        center.receive(channel: "app://pending-items", payload: payload, from: url)
        XCTAssertEqual(bar, "")
        center.receive(channel: DraftSyncCenter.channel, payload: payload,
                       from: URL(string: "https://box.example/codeg")!)
        XCTAssertEqual(bar, "from the desk")
        center.unregister(controller, baseURL: url)
        center.receive(channel: DraftSyncCenter.channel, payload: Data(#"""
        {"conversationId": 7, "text": "gone", "rev": 2}
        """#.utf8), from: url)
        XCTAssertEqual(bar, "from the desk", "no longer followed")
    }

    func testThePreferenceIsOnUntilTurnedOffAndTheDeviceIDStays() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "draft-sync-\(UUID().uuidString)"))
        XCTAssertTrue(DraftSyncPreferences.isEnabled(defaults))
        defaults.set(false, forKey: DraftSyncPreferences.enabledKey)
        XCTAssertFalse(DraftSyncPreferences.isEnabled(defaults))
        let id = DraftSyncPreferences.deviceID(defaults)
        XCTAssertFalse(id.isEmpty)
        XCTAssertEqual(DraftSyncPreferences.deviceID(defaults), id)
    }
}
