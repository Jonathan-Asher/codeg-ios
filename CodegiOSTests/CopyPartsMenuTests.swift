import SwiftUI
import UIKit
import XCTest
@testable import Codeg

/// The long-press menu as UIKit asks for it at a point on the screen, in a
/// `List` like the transcript's: which part of the reply it is for, that its
/// entries copy, and that the lifted part is the pressed one.
@MainActor
final class CopyPartsMenuTests: XCTestCase {
    private var window: UIWindow!

    override func tearDown() async throws {
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
    }

    private func show<Content: View>(_ content: Content) throws {
        window?.isHidden = true
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        window = UIWindow(windowScene: scene)
        window.frame = scene.screen.bounds
        window.windowLevel = .alert + 1
        window.rootViewController = UIHostingController(rootView: content)
        window.isHidden = false
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
    }

    private func row<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        List {
            Text(verbatim: "A row above").listRowSeparator(.hidden)
            content().listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .selectTextSheet()
    }

    private struct Press {
        let interaction: UIContextMenuInteraction
        let configuration: UIContextMenuConfiguration
        let actions: [UIAction]
        var titles: [String] { actions.map(\.title) }

        /// The place the lifted part has in the window.
        @MainActor
        func lifted() throws -> CGRect {
            let preview = try XCTUnwrap(interaction.delegate?.contextMenuInteraction?(
                interaction, configuration: configuration,
                highlightPreviewForItemWithIdentifier: configuration.identifier))
            let size = preview.view.bounds.size
            let center = preview.target.container.convert(preview.target.center, to: nil)
            return CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
        }
    }

    /// What a press at `point` opens: the innermost view around it that has a
    /// menu there.
    private func press(at point: CGPoint) throws -> Press? {
        var view = window.hitTest(point, with: nil)
        while let current = view {
            for case let interaction as UIContextMenuInteraction in current.interactions {
                guard let configuration = interaction.delegate?.contextMenuInteraction(
                    interaction, configurationForMenuAtLocation: window.convert(point, to: current)) else { continue }
                // UIKit has no public way to read a configuration's menu.
                guard configuration.responds(to: NSSelectorFromString("actionProvider")),
                      let provider = configuration.value(forKey: "actionProvider") else {
                    throw XCTSkip("this iOS doesn't let a test read the menu")
                }
                typealias Provider = @convention(block) ([UIMenuElement]) -> UIMenu?
                let menu = unsafeBitCast(provider as AnyObject, to: Provider.self)([])
                return Press(interaction: interaction, configuration: configuration, actions: Self.actions(in: menu))
            }
            view = current.superview
        }
        return nil
    }

    private static func actions(in menu: UIMenu?) -> [UIAction] {
        (menu?.children ?? []).flatMap { element -> [UIAction] in
            if let action = element as? UIAction { return [action] }
            return actions(in: element as? UIMenu)
        }
    }

    /// Presses all the way down the screen, and gives each part once: what its
    /// Copy puts on the pasteboard, and the press.
    private func partsDownTheScreen() throws -> [(copied: String, press: Press, y: CGFloat)] {
        var found: [(copied: String, press: Press, y: CGFloat)] = []
        var y = window.safeAreaInsets.top + 2
        while y < window.bounds.height - window.safeAreaInsets.bottom {
            if let press = try press(at: CGPoint(x: window.bounds.midX, y: y)), let copy = press.actions.first {
                copy.performWithSender(nil, target: nil)
                let copied = UIPasteboard.general.string ?? ""
                if copied != found.last?.copied { found.append((copied, press, y)) }
            }
            y += 3
        }
        return found
    }

    private let reply = """
        **For Dana**

        Hi Dana.

        - one
        - two

        ---

        **לאבי**

        > היי אבי.

        ```
        make
        ```
        """

    func testAPressIsOnThePartUnderIt() throws {
        try show(row { MarkdownContent(raw: reply) })
        let parts = try partsDownTheScreen()
        XCTAssertEqual(parts.map(\.copied), ["**For Dana**", "Hi Dana.", "one", "two", "**לאבי**", "היי אבי.", "make"])
        guard parts.count == 7 else { return }
        let section = ["Copy", "Copy Section", "Copy Whole Message", "Select Text"]
        let item = ["Copy", "Copy List", "Copy Section", "Copy Whole Message", "Select Text"]
        XCTAssertEqual(parts.map(\.press.titles), [section, section, item, item, section, section, section])

        // Each lifts its own lines and no more.
        let lifted = try parts.map { try $0.press.lifted() }
        for (index, place) in lifted.enumerated() {
            XCTAssertTrue(place.minY - 1 <= parts[index].y && parts[index].y <= place.maxY, parts[index].copied)
            if index > 0 { XCTAssertGreaterThan(place.midY, lifted[index - 1].midY) }
        }
        XCTAssertLessThan(lifted[1].height, 50, "one line")

        parts[2].press.actions[1].performWithSender(nil, target: nil)
        XCTAssertEqual(UIPasteboard.general.string, "- one\n- two")
        parts[5].press.actions[1].performWithSender(nil, target: nil)
        XCTAssertEqual(UIPasteboard.general.string, "**לאבי**\n\n> היי אבי.\n\n```\nmake\n```")
        parts[5].press.actions[2].performWithSender(nil, target: nil)
        XCTAssertEqual(UIPasteboard.general.string, reply)
    }

    func testTwoTextsInOneRowHaveTheirOwnMenus() throws {
        try show(row {
            VStack(spacing: 30) {
                MarkdownContent(raw: "First.\n\nSecond.")
                MarkdownContent(raw: "Third.\n\nFourth.")
            }
        })
        let parts = try partsDownTheScreen()
        XCTAssertEqual(parts.map(\.copied), ["First.", "Second.", "Third.", "Fourth."])
        parts.last?.press.actions[1].performWithSender(nil, target: nil)
        XCTAssertEqual(UIPasteboard.general.string, "Third.\n\nFourth.")
    }

    /// A row shares its height out among the blocks of a reply; a quote used
    /// to take some of it from the code, whose last lines were then cut off.
    func testAQuoteTakesNoHeightFromTheCodeBelowIt() throws {
        let code = "```\none\ntwo\nthree\nfour\n```"
        func heightOfTheCode(in raw: String) throws -> CGFloat {
            try show(row { MarkdownContent(raw: raw) })
            let part = try XCTUnwrap(try partsDownTheScreen().first { $0.copied == "one\ntwo\nthree\nfour" })
            return try part.press.lifted().height
        }
        let alone = try heightOfTheCode(in: code)
        XCTAssertGreaterThan(alone, 80, "a header and four lines")
        XCTAssertEqual(try heightOfTheCode(in: "> A quote.\n\n" + code), alone, accuracy: 1)
    }

    /// The lifted part is a picture of the text as the app shows it, on a card
    /// that is drawn in a window of the system's: the card keeps the app's
    /// light or dark, also where the phone is set to the other.
    func testTheLiftedPartIsOnACardOfTheAppsOwnAppearance() throws {
        for style in Shot.styles {
            try show(row { MarkdownContent(raw: reply) })
            window.overrideUserInterfaceStyle = style
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            let press = try XCTUnwrap(try partsDownTheScreen().first).press
            let preview = try XCTUnwrap(press.interaction.delegate?.contextMenuInteraction?(
                press.interaction, configuration: press.configuration,
                highlightPreviewForItemWithIdentifier: press.configuration.identifier))
            let card = try XCTUnwrap(preview.parameters.backgroundColor)
            let wanted = UIColor(Theme.bgElevated).resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
            for phone in [UIUserInterfaceStyle.light, .dark] {
                let shown = card.resolvedColor(with: UITraitCollection(userInterfaceStyle: phone))
                XCTAssertEqual(shown.cgColor.components, wanted.cgColor.components,
                               "app \(style.rawValue), phone \(phone.rawValue)")
            }
        }
    }

    /// Rows that go off the screen and come back, and a text that changes.
    func testTheMenuFollowsItsRow() throws {
        let texts = (0..<40).map { "Reply \($0).\n\nIts end \($0)." }
        try show(List(texts, id: \.self) { MarkdownContent(raw: $0).listRowSeparator(.hidden) }
            .listStyle(.plain).selectTextSheet())
        let list = try XCTUnwrap(Self.list(in: window))
        for offset in [list.contentSize.height * 0.5, 900, -list.adjustedContentInset.top] {
            list.setContentOffset(CGPoint(x: 0, y: offset), animated: false)
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
            let copied = try partsDownTheScreen().map(\.copied)
            XCTAssertGreaterThan(copied.count, 8)
            let numbers = copied.compactMap { text in Int(text.filter(\.isNumber)) }
            XCTAssertEqual(numbers.count, copied.count)
            XCTAssertEqual(numbers, numbers.sorted(), "in the order of the rows: \(copied)")
            XCTAssertEqual(Set(copied).count, copied.count)
        }
        XCTAssertEqual(try partsDownTheScreen().first?.copied, "Reply 0.")
    }

    func testTheEntriesAreInTheAppsLanguage() throws {
        try show(row { MarkdownContent(raw: reply) }.environment(\.locale, Locale(identifier: "zh-Hans")))
        let item = try XCTUnwrap(try partsDownTheScreen().first { $0.copied == "one" })
        XCTAssertEqual(item.press.titles, ["复制", "复制列表", "复制本节", "复制整条消息", "选择文本"])
    }

    func testNoMenuWhileStreamingOrOutsideTheConversation() throws {
        let plain = "**For Dana**\n\nHi Dana.\n\n- one"
        try show(row { MarkdownContent(raw: plain, streaming: true) })
        XCTAssertEqual(try partsDownTheScreen().map(\.copied), [])
        try show(List { MarkdownContent(raw: plain) }.listStyle(.plain))
        XCTAssertEqual(try partsDownTheScreen().map(\.copied), [])
    }

    private static func list(in view: UIView) -> UICollectionView? {
        if let list = view as? UICollectionView { return list }
        for subview in view.subviews {
            if let found = list(in: subview) { return found }
        }
        return nil
    }

    // MARK: - A picture of the open menu

    /// `copy-parts-menu-*.png`: the menu open on a paragraph and on a Hebrew
    /// list item of the five drafts, in light and dark.
    func testTheOpenMenuScreenshot() throws {
        for (name, needle) in [("paragraph", "Hi Dana"), ("item", "המעודכנת")] {
            for style in Shot.styles {
                try show(ZStack {
                    CodegBackground()
                    List { MarkdownContent(raw: FiveDrafts.reply).listRowBackground(Color.clear).listRowSeparator(.hidden) }
                        .listStyle(.plain)
                        .scrollContentBackground(.hidden)
                }.selectTextSheet())
                window.overrideUserInterfaceStyle = style
                RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                let part = try XCTUnwrap(try partsDownTheScreen().first { $0.copied.contains(needle) }, needle)
                let interaction = part.press.interaction
                let selector = NSSelectorFromString("_presentMenuAtLocation:")
                guard interaction.responds(to: selector), let area = interaction.view else {
                    throw XCTSkip("this iOS doesn't let a test open the menu")
                }
                typealias Present = @convention(c) (AnyObject, Selector, CGPoint) -> Void
                let point = window.convert(CGPoint(x: window.bounds.midX, y: part.y), to: area)
                unsafeBitCast(interaction.method(for: selector), to: Present.self)(interaction, selector, point)
                RunLoop.main.run(until: Date().addingTimeInterval(1.5))
                try save("copy-parts-menu-\(name)-\(style == .dark ? "dark" : "light")")
                interaction.dismissMenu()
                RunLoop.main.run(until: Date().addingTimeInterval(0.6))
            }
        }
    }

    /// Everything on the screen, the menu's window included.
    private func save(_ name: String) throws {
        let scene = try XCTUnwrap(window.windowScene)
        let bounds = scene.screen.bounds
        let image = UIGraphicsImageRenderer(bounds: bounds).image { _ in
            for shown in scene.windows.sorted(by: { $0.windowLevel < $1.windowLevel }) where !shown.isHidden {
                _ = shown.drawHierarchy(in: shown.frame, afterScreenUpdates: false)
            }
        }
        let directory = Shot.composeDirectory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try XCTUnwrap(image.pngData()).write(to: directory.appendingPathComponent("\(name).png"))
    }
}
