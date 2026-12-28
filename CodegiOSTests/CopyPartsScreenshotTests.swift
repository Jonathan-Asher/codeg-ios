import SwiftUI
import UIKit
import XCTest
@testable import Codeg

/// The transcript with a reply of five drafts (``FiveDrafts``), each of which
/// a long press copies on its own: `copy-parts-*.png` in
/// `$COMPOSE_SHOTS_DIR`, in light and dark. The open menu is in
/// ``CopyPartsMenuTests``.
@MainActor
final class CopyPartsScreenshotTests: XCTestCase {
    private var turns: [MessageTurn] {
        let asked = Date(timeIntervalSince1970: 1_798_000_000)
        return [
            MessageTurn(id: "ask", role: .user, blocks: [.text("Write each of them a short message.")],
                        timestamp: asked),
            MessageTurn(id: "reply", role: .assistant, blocks: [.text(FiveDrafts.reply)],
                        timestamp: asked.addingTimeInterval(20)),
        ]
    }

    func testAReplyWithFiveParts() throws {
        for style in Shot.styles {
            try Shot.capture("copy-parts", style, in: Shot.composeDirectory) {
                ZStack {
                    CodegBackground()
                    TranscriptView(turns: turns, pendingUserTurns: [], liveTurn: nil, agent: .pi, turnsVersion: 1,
                                   scrollTick: 0, stickTick: 0, onPinnedChange: { _ in }) { EmptyView() }
                }
                .selectTextSheet()
            }
        }
    }
}
