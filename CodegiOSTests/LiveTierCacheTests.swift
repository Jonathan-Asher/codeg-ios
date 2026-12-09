import XCTest
@testable import Codeg

/// The live turn's tool cards are derived once per change of each card, not
/// on every redraw: the transcript's body runs on every streamed token, and
/// deriving every card (parsing its input, diffing an edit) each time kept a
/// long streaming turn busy on the main thread.
@MainActor
final class LiveTierCacheTests: XCTestCase {
    private static let editInput = #"{"file_path": "/repo/a.swift", "old_string": "let a = 1\nlet b = 2", "new_string": "let a = 1\nlet b = 3"}"#

    private func liveTurn() -> LiveTurn {
        let live = LiveTurn()
        live.appendText("Fixing it.")
        live.upsertToolCall(id: "edit-1", title: "Edit", kind: "edit", status: "in_progress",
                            rawInput: Self.editInput, rawOutput: nil, content: nil)
        live.upsertToolCall(id: "bash-1", title: "Bash", kind: "execute", status: "in_progress",
                            rawInput: #"{"command": "swift test"}"#, rawOutput: nil, content: nil)
        return live
    }

    private func tools(_ nodes: [TimelineNode]) -> [ToolCallVM] {
        nodes.flatMap { node -> [ToolCallVM] in
            switch node.content {
            case .tool(let vm): return [vm]
            case .toolGroup(let items, _): return items
            default: return []
            }
        }
    }

    func testRedrawsWithNothingChangedDeriveNoCard() {
        let live = liveTurn()
        let before = MessageRender.liveToolDerivations
        let first = TranscriptTimeline.buildLive(live, agent: .claudeCode)
        XCTAssertEqual(MessageRender.liveToolDerivations - before, 2, "each card once")

        for _ in 0..<50 {
            live.appendText(" More text streams in.")
            _ = TranscriptTimeline.buildLive(live, agent: .claudeCode)
        }
        XCTAssertEqual(MessageRender.liveToolDerivations - before, 2, "text streaming derives no card again")
        XCTAssertEqual(tools(first).map(\.id), ["edit-1", "bash-1"])
        XCTAssertNotNil(tools(first).first?.diffFiles, "the edit's diff was derived")
    }

    func testAChangedCardIsDerivedAgainAndOnlyIt() {
        let live = liveTurn()
        _ = TranscriptTimeline.buildLive(live, agent: .claudeCode)
        let before = MessageRender.liveToolDerivations

        live.updateToolCall(id: "bash-1", title: nil, status: "completed", rawInput: nil,
                            rawOutput: "All 12 tests passed.", content: nil, append: false)
        let nodes = TranscriptTimeline.buildLive(live, agent: .claudeCode)

        XCTAssertEqual(MessageRender.liveToolDerivations - before, 1, "only the call that changed")
        let bash = tools(nodes).first { $0.id == "bash-1" }
        XCTAssertEqual(bash?.state, .done)
        XCTAssertEqual(bash?.output, "All 12 tests passed.")
        XCTAssertEqual(tools(nodes).first { $0.id == "edit-1" }?.state, .running)
    }

    func testAppendedOutputIsSeen() {
        let live = liveTurn()
        _ = TranscriptTimeline.buildLive(live, agent: .claudeCode)
        live.updateToolCall(id: "bash-1", title: nil, status: nil, rawInput: nil, rawOutput: "line 1\n",
                            content: nil, append: true)
        live.updateToolCall(id: "bash-1", title: nil, status: nil, rawInput: nil, rawOutput: "line 2\n",
                            content: nil, append: true)
        let nodes = TranscriptTimeline.buildLive(live, agent: .claudeCode)
        XCTAssertEqual(tools(nodes).first { $0.id == "bash-1" }?.output, "line 1\nline 2\n")
    }

    func testTheTurnEndingRederivesItsCards() {
        let live = liveTurn()
        let running = TranscriptTimeline.buildLive(live, agent: .claudeCode)
        XCTAssertTrue(tools(running).allSatisfy(\.inRunningTurn))
        let before = MessageRender.liveToolDerivations

        live.isStreaming = false
        let ended = TranscriptTimeline.buildLive(live, agent: .claudeCode)
        XCTAssertEqual(MessageRender.liveToolDerivations - before, 2)
        XCTAssertTrue(tools(ended).allSatisfy { !$0.inRunningTurn }, "a call with no result no longer waits")
    }

    func testEveryKindOfChangeBumpsTheRevision() {
        let call = LiveToolCall(id: "c", title: "Read", kind: "read", status: "in_progress", rawInput: nil,
                                rawOutput: "")
        var last = call.revision
        func changed(_ what: String, _ change: () -> Void) {
            change()
            XCTAssertGreaterThan(call.revision, last, what)
            last = call.revision
        }
        changed("title") { call.title = "Read a.swift" }
        changed("kind") { call.kind = "fetch" }
        changed("status") { call.status = "completed" }
        changed("input") { call.rawInput = "{}" }
        changed("output") { call.rawOutput += "more" }
        changed("content") { call.content = "diff" }
        changed("meta") { call.meta = AnyJSON.object([:]) }
        changed("images") { call.images = [] }
    }
}
