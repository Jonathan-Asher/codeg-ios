import SwiftUI
import UIKit
import XCTest
@testable import Codeg

/// Records what a session tells speech mode.
@MainActor
private final class SpeechModeSpy: SessionTalkObserver {
    private(set) var live: [String] = []
    private(set) var ended: [String?] = []
    private(set) var awaiting: [Bool] = []

    func talkLiveText(turnID: String, text: String, isStreaming: Bool) { live.append(text) }
    func talkTurnEnded(turnID: String, stopReason: String?) { ended.append(stopReason) }
    func talkAwaitingBackground(_ awaiting: Bool) { self.awaiting.append(awaiting) }
    func talkBackgroundTurns(_ turns: [MessageTurn]) {}
    func talkPendingChanged() {}
}

private enum SpeechWire {
    static func subAgentDelta(_ text: String) -> EventStream.Frame {
        Fixtures.event(#"{"seq": 20, "connection_id": "conn-1", "type": "content_delta", "text": "#
                       + Fixtures.quoted(text) + #", "parent_tool_use_id": "toolu_sub"}"#)
    }
}

/// Speech mode on the session screen's model, against a mock codeg server
/// and scripted event sockets: it hears what Talk hears (the agent's own
/// words, not its sub-agents' or its tools'), alongside Talk, and reads a
/// reply to a message sent from the message bar as it streams.
@MainActor
final class SpeechModeSessionTests: XCTestCase {
    private var server: MockCodegServer!
    private var models: [SessionDetailViewModel] = []

    override func setUp() async throws {
        server = MockCodegServer()
        OutboxStore.rootOverride = FileManager.default.temporaryDirectory
            .appendingPathComponent("outbox-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() async throws {
        models.forEach { $0.teardown() }
        models = []
        server = nil
        if let root = OutboxStore.rootOverride { try? FileManager.default.removeItem(at: root) }
        OutboxStore.rootOverride = nil
    }

    private func openIdleSession(_ factory: StreamFactory) async -> SessionDetailViewModel {
        server.on("get_folder_conversation") { _ in .body(Fixtures.detail()) }
        server.on("acp_connect") { _ in .body(#""conn-1""#) }
        let model = SessionDetailViewModel(client: server.client, conversationID: Fixtures.conversationID) { _ in
            factory.make()
        }
        models.append(model)
        await model.load()
        XCTAssertEqual(model.phase, .loaded)
        return model
    }

    private func openLiveSession(_ factory: StreamFactory) async -> SessionDetailViewModel {
        server.on("get_folder_conversation") { _ in .body(Fixtures.detail(turnState: "running")) }
        server.on("acp_find_connection_for_conversation") { _ in .body(Fixtures.connectionInfo) }
        let model = SessionDetailViewModel(client: server.client, conversationID: Fixtures.conversationID) { _ in
            factory.make()
        }
        models.append(model)
        await model.load()
        let live = await eventually { model.isInFlight }
        XCTAssertTrue(live, "attached to the running turn")
        return model
    }

    func testSpeechModeHearsTheAgentsOwnWordsAlongsideTalk() async {
        let factory = StreamFactory([.attach(Fixtures.snapshot(status: "connected"))])
        let model = await openIdleSession(factory)
        let talk = SpeechModeSpy()
        let speech = SpeechModeSpy()
        model.talkObserver = talk
        model.speechModeObserver = speech
        model.draft = "Find the bug"
        model.sendFromComposer()
        let prompted = await eventually { self.server.calls("acp_prompt").count == 1 }
        XCTAssertTrue(prompted)
        let socket = factory.opened[0]

        socket.push(Wire.delta("Looking now."))
        socket.push(SpeechWire.subAgentDelta("sub-agent notes"))
        socket.push(Wire.toolCall("t1"))
        socket.push(Wire.delta("Found it."))
        let heard = await eventually { speech.live.last == "Looking now.\n\nFound it." }
        XCTAssertTrue(heard)
        XCTAssertFalse(speech.live.contains { $0.contains("sub-agent notes") })
        XCTAssertEqual(talk.live.last, speech.live.last, "Talk hears the same")

        server.on("get_folder_conversation") { _ in
            .body(Wire.detail([Wire.user(0, "Find the bug"), Wire.agent(1, Wire.text("Looking now. Found it."))]))
        }
        socket.push(Wire.turnComplete)
        let ended = await eventually { speech.ended.count == 1 }
        XCTAssertTrue(ended)
        XCTAssertEqual(speech.ended, ["end_turn"])
        XCTAssertEqual(talk.ended, ["end_turn"])
    }

    func testFollowingReplaysTheLiveTurnToSpeechModeOnly() async {
        let factory = StreamFactory([
            .attach(Fixtures.snapshot(status: "prompting", liveText: "Started the build.", awaitingBackground: true)),
        ])
        let model = await openLiveSession(factory)
        let talk = SpeechModeSpy()
        model.talkObserver = talk
        let talkHeard = talk.live.count
        let speech = SpeechModeSpy()
        model.speechModeObserver = speech
        XCTAssertEqual(speech.live, ["Started the build."], "the live turn, replayed")
        XCTAssertEqual(speech.awaiting.last, true, "and the background hold")
        XCTAssertEqual(talk.live.count, talkHeard, "Talk isn't told again")
    }

    func testAReplyToTheMessageBarIsReadAsItStreamsWithoutSubAgentsOrTools() async {
        let factory = StreamFactory([.attach(Fixtures.snapshot(status: "connected"))])
        let model = await openIdleSession(factory)
        let audio = SpeechModeFakeAudio()
        let voice = SpeechModeFakeVoice()
        let host = SpeechModeFakeHost()
        let controller = SpeechModeController(audio: audio, synthesizer: voice, host: host,
                                              timing: .init(releaseGrace: .zero, pauseLimit: .seconds(60)))
        controller.follow(model, title: "Find the bug")
        defer { controller.stopFollowing() }
        XCTAssertTrue(model.speechModeObserver === controller)
        controller.observeScreen(loaded: true, current: true, inFlight: false, serverRunning: false, suspended: false)

        model.draft = "Find the bug"
        model.sendFromComposer()
        controller.personSent(.prompt)
        let prompted = await eventually { self.server.calls("acp_prompt").count == 1 }
        XCTAssertTrue(prompted)
        let socket = factory.opened[0]
        socket.push(Wire.delta("I'll look at the **login** flow. Start"))
        socket.push(SpeechWire.subAgentDelta("Sub-agent says hello. "))
        socket.push(Wire.toolCall("t1"))
        socket.push(Wire.delta("Found it: a typo in `auth.ts`.\n\n```diff\n- old.\n+ new.\n```\n\nFixed."))
        let first = await eventually { voice.spoken.first == "I'll look at the login flow." }
        XCTAssertTrue(first, "\(voice.spoken)")
        XCTAssertTrue(audio.isHolding)
        server.on("get_folder_conversation") { _ in
            .body(Wire.detail([Wire.user(0, "Find the bug"), Wire.agent(1, Wire.text("Fixed."))]))
        }
        socket.push(Wire.turnComplete)
        let spoken = await eventually {
            audio.playOne()
            return voice.spoken.last == "Fixed."
        }
        XCTAssertTrue(spoken, "\(voice.spoken)")
        XCTAssertEqual(voice.spoken, ["I'll look at the login flow.", "Start.", "Found it: a typo in auth.ts.", "Fixed."])
    }

    // MARK: - Screenshots

    /// The session's navigation bar with speech mode off, on, and on while
    /// reading, in `$COMPOSE_SHOTS_DIR` as `speech-mode-{off,on,speaking}-*.png`.
    func testTheSpeechModeButtonScreenshots() throws {
        func screen(on: Bool, speaking: Bool) -> some View {
            NavigationStack {
                ZStack {
                    CodegBackground()
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Run the end-to-end suite and fix what fails")
                            .padding(12)
                            .background(Theme.accent.opacity(0.15), in: RoundedRectangle(cornerRadius: 14))
                            .frame(maxWidth: .infinity, alignment: .trailing)
                        Text("I started the suite. Two tests fail in the login flow; I'm fixing the first one now.")
                            .foregroundStyle(Theme.textPrimary)
                        Spacer()
                    }
                    .padding(20)
                }
                .navigationTitle("Fix the build")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) { TalkToolbarButton(isActive: false) {} }
                    ToolbarItem(placement: .topBarTrailing) {
                        SpeechModeSymbol(isOn: on, isSpeaking: speaking) {}
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Image(systemName: "ellipsis.circle").foregroundStyle(Theme.textSecondary)
                    }
                }
            }
        }
        for style in Shot.styles {
            try Shot.capture("speech-mode-off", style, in: Shot.composeDirectory) { screen(on: false, speaking: false) }
            try Shot.capture("speech-mode-on", style, in: Shot.composeDirectory) { screen(on: true, speaking: false) }
            try Shot.capture("speech-mode-speaking", style, in: Shot.composeDirectory, settle: 0.6) {
                screen(on: true, speaking: true)
            }
        }
    }
}
