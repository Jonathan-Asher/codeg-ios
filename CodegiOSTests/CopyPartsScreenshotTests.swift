import SwiftUI
import UIKit
import XCTest
@testable import Codeg

/// The transcript with a reply of five drafts (``FiveDrafts``), each of which
/// a long press copies on its own: `copy-parts-*.png` in
/// `$COMPOSE_SHOTS_DIR`, scrolled to its start and to its end, in light and
/// dark. The menu itself shows in no window capture; what it copies is in
/// ``MarkdownPartsTests``.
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
            for atStart in [true, false] {
                try Shot.capture(
                    atStart ? "copy-parts-start" : "copy-parts-end", style, in: Shot.composeDirectory,
                    prepare: { window in
                        guard atStart, let list = Self.list(in: window) else { return }
                        list.setContentOffset(CGPoint(x: 0, y: -list.adjustedContentInset.top), animated: false)
                    }
                ) {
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

    private static func list(in view: UIView) -> UICollectionView? {
        if let list = view as? UICollectionView { return list }
        for subview in view.subviews {
            if let found = list(in: subview) { return found }
        }
        return nil
    }
}
