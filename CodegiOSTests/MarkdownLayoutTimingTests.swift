import SwiftUI
import UIKit
import XCTest
@testable import Codeg

/// How long a long reply takes to lay out and to scroll in the transcript's
/// `List`, printed as `MARKDOWN-LAYOUT` lines. The long-press menus are per
/// paragraph, so this is where a cost per block would show. Nothing here
/// fails on a slow machine; compare two runs on the same one.
@MainActor
final class MarkdownLayoutTimingTests: XCTestCase {
    /// 60 blocks: ten sections of a heading, a paragraph, a list, a quote, a
    /// paragraph and code.
    static let sixtyBlocks: String = (1...10).map { n in
        """
        ## Part \(n)

        The first paragraph of part \(n) has **bold** words, `code` and a [link](https://example.com/\(n)), and runs \
        over more than one line on a phone.

        - one item in the list
        - another item, a little longer than the first one
        - פריט בעברית ברשימה

        > A quoted line that somebody could send as it is.

        הפסקה הזאת בעברית, כדי שגם הכיוון ייבדק במדידה.

        ```swift
        let part = \(n)
        print(part)
        ```
        """
    }.joined(separator: "\n\n")

    private func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        return sorted[sorted.count / 2]
    }

    private func milliseconds(_ work: () -> Void) -> Double {
        let start = CACurrentMediaTime()
        work()
        CATransaction.flush()
        return (CACurrentMediaTime() - start) * 1000
    }

    func testLayoutTimeOfASixtyBlockReply() throws {
        XCTAssertEqual(MarkdownContent.parseBlocks(Self.sixtyBlocks).count, 60)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = scene.screen.bounds
        window.windowLevel = .alert + 1
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        var parse: [Double] = []
        for _ in 0..<20 {
            parse.append(milliseconds { _ = MarkdownContent.parseBlocks(Self.sixtyBlocks) })
        }

        // The reply laid out from nothing (its parse cached after the first).
        var layout: [Double] = []
        for _ in 0..<30 {
            layout.append(milliseconds {
                let host = UIHostingController(rootView: ScrollView {
                    MarkdownContent(raw: Self.sixtyBlocks).padding(.horizontal, 16)
                }.selectTextSheet())
                window.rootViewController = host
                window.layoutIfNeeded()
            })
        }

        // A transcript of such replies, scrolled a third of a screen a step.
        let replies = (0..<12).map { "Reply \($0)\n\n" + Self.sixtyBlocks }
        let host = UIHostingController(rootView: List(Array(replies.enumerated()), id: \.offset) { _, reply in
            MarkdownContent(raw: reply)
        }.listStyle(.plain).selectTextSheet())
        window.rootViewController = host
        window.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        let list = try XCTUnwrap(Self.scrollView(in: host.view))
        var steps: [Double] = []
        for step in 1...150 {
            steps.append(milliseconds {
                list.contentOffset.y = CGFloat(step) * window.bounds.height / 3
                window.layoutIfNeeded()
            })
        }
        let total = steps.reduce(0, +)
        print(String(format: "MARKDOWN-LAYOUT parse %.2f ms, layout median %.1f ms (min %.1f), "
                        + "scroll %.0f ms for %d steps, slowest step %.1f ms",
                     median(parse), median(layout), layout.min() ?? 0, total, steps.count, steps.max() ?? 0))
    }

    private static func scrollView(in view: UIView) -> UIScrollView? {
        if let list = view as? UICollectionView { return list }
        for subview in view.subviews {
            if let found = scrollView(in: subview) { return found }
        }
        return nil
    }
}
