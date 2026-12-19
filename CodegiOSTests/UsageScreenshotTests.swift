import SwiftUI
import UIKit
import XCTest
@testable import Codeg

/// Settings › Usage & Subscriptions on the box's real answers
/// (``UsageFixtures``), through the same window capture as
/// ``SessionListScreenshotTests``. In `$COMPOSE_SHOTS_DIR`:
/// `usage-box-<page>-*.png` (the whole screen, page by page, light and dark),
/// `usage-mac-*.png` (the Mac's mirrored pool after it refused a new order),
/// `usage-zh-*.png` and `usage-rtl-*.png` (Chinese, right to left),
/// `usage-reserve-*.png`, `usage-rename-*.png`, `usage-sign-in-*.png` and
/// `usage-vibe-*.png` (the Mistral Vibe card's states).
@MainActor
final class UsageScreenshotTests: XCTestCase {
    private func loadedModel(_ server: MockCodegServer) async -> UsageModel {
        let model = UsageMock.model(server)
        await model.load()
        XCTAssertNotNil(model.report)
        XCTAssertNotNil(model.providers)
        return model
    }

    private func screen(_ model: UsageModel, name: String = "box") -> some View {
        NavigationStack {
            ServerUsageView(serverName: name, host: "127.0.0.1:3080", model: model, autoload: false)
        }
    }

    func testTheBoxsUsage() async throws {
        let server = UsageMock.server()
        let model = await loadedModel(server)
        XCTAssertEqual(model.pool?.accounts.count, 4)
        try Shot.shootPages("usage-box") { self.screen(model) }
    }

    /// The Mac's pool lists the box's accounts with " ☁", and its server
    /// refuses a new order for them: the screen shows the server's words.
    func testTheMacsMirroredPool() async throws {
        let server = UsageMock.server(plan: UsageFixtures.macPlanUsage)
        server.on("usage_pool_set_order") { _ in
            .status(400, #"{"code":"invalid_input","message":"The pool's accounts changed while you were ordering them. Try again."}"#)
        }
        let model = await loadedModel(server)
        await model.move(from: 0, to: 1)
        XCTAssertEqual(model.notice?.tone, .error)
        for style in Shot.styles {
            try Shot.capture("usage-mac", style, in: Shot.composeDirectory) { self.screen(model, name: "Mac") }
        }
    }

    func testChineseAndRightToLeft() async throws {
        let model = await loadedModel(UsageMock.server())
        try Shot.shootPages("usage-zh", styles: [.light], maxPages: 2) {
            self.screen(model).environment(\.locale, Locale(identifier: "zh-Hans"))
        }
        try Shot.shootPages("usage-rtl", styles: [.light], maxPages: 2) {
            self.screen(model)
                .environment(\.layoutDirection, .rightToLeft)
                .environment(\.locale, Locale(identifier: "he"))
        }
    }

    /// The Mistral Vibe card from the box's month to a used-up allowance, and
    /// why it has no numbers when Vibe isn't signed in.
    func testTheMistralVibeCard() throws {
        func read(_ state: String, _ used: Double?, payg: Bool = false, message: String? = nil) -> MistralVibeUsageRead {
            MistralVibeUsageRead(state: state, message: message, checkedAt: UsageFixtures.now,
                                 allowance: used == nil && state != "ok" ? nil : MistralVibeAllowance(
                                    accountStatus: "ready", planKind: "chat", planName: "INDIVIDUAL", planTitle: "Pro",
                                    usedPercent: used, resetsAt: 1_798_761_600, paygEnabled: payg))
        }
        let reads = [
            read("ok", 0.00925574),
            read("ok", 86),
            read("ok", 100),
            read("ok", 112, payg: true),
            read("not_signed_in", nil, message: "Mistral Vibe isn't signed in."),
        ]
        let now = UsageFixtures.now + 60
        let cards = {
            VStack(spacing: 16) {
                ForEach(reads.indices, id: \.self) { index in
                    MistralVibeUsageCard(read: reads[index], now: now)
                }
            }
            .padding(.horizontal, Theme.Layout.screenHMargin)
            .padding(.vertical, 24)
        }
        try Shot.shootPages("usage-vibe") {
            ZStack {
                CodegBackground()
                ScrollView { cards() }
            }
        }
        try Shot.shootPages("usage-vibe-rtl", styles: [.light], maxPages: 1) {
            ZStack {
                CodegBackground()
                ScrollView { cards() }
            }
            .environment(\.layoutDirection, .rightToLeft)
            .environment(\.locale, Locale(identifier: "he"))
        }
    }

    func testTheSheets() async throws {
        let server = UsageMock.server()
        server.on("usage_pool_login_start") { _ in
            .body(#"{"handle":"h1","url":"https://claude.ai/oauth/authorize?code=true&client_id=abc&state=xyz"}"#)
        }
        server.on("usage_pool_login_state") { _ in .body(#""waiting""#) }
        server.on("usage_pool_login_cancel") { _ in .body("null") }
        server.on("usage_pool_login_finish") { _ in .body(#"{"ok":false,"reason":"invalid_code","retry":true}"#) }
        let model = await loadedModel(server)
        let office = try XCTUnwrap(model.pool?.accounts.first { $0.name == "team-office" })
        for style in Shot.styles {
            try Shot.capture("usage-reserve", style, in: Shot.composeDirectory) {
                PoolReserveSheet(account: office, model: model)
            }
            try Shot.capture("usage-rename", style, in: Shot.composeDirectory) {
                PoolRenameSheet(name: "team-desk", model: model)
            }
        }
        let flow = PoolSignInFlow(mode: .add, transport: server.client)
        await flow.start()
        flow.pasted = "http://localhost:54545/callback?code=wrong"
        await flow.submit()
        XCTAssertNotNil(flow.retryNote)
        for style in Shot.styles {
            try Shot.capture("usage-sign-in", style, in: Shot.composeDirectory) {
                PoolSignInSheet(flow: flow) { _ in }
            }
        }
        await flow.cancel()
    }
}

extension Shot {
    /// The tallest scroll view in the window.
    static func scrollView(in view: UIView) -> UIScrollView? {
        var found: [UIScrollView] = []
        func walk(_ view: UIView) {
            if let scroll = view as? UIScrollView { found.append(scroll) }
            view.subviews.forEach(walk)
        }
        walk(view)
        return found.max { $0.contentSize.height < $1.contentSize.height }
    }

    /// A screen a page at a time, until its end, into the compose shots.
    @MainActor
    static func shootPages<Content: View>(_ name: String, styles: [UIUserInterfaceStyle] = Shot.styles,
                                          maxPages: Int = 7, _ content: @escaping () -> Content) throws {
        for style in styles {
            var atEnd = false
            for page in 0..<maxPages where !atEnd {
                try Shot.capture("\(name)-\(page + 1)", style, in: Shot.composeDirectory, prepare: { window in
                    guard let scroll = Shot.scrollView(in: window) else { atEnd = true; return }
                    let step = scroll.bounds.height - 220
                    let end = max(0, scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom)
                    let target = min(CGFloat(page) * step - scroll.adjustedContentInset.top, end)
                    if CGFloat(page) * step - scroll.adjustedContentInset.top >= end { atEnd = true }
                    scroll.setContentOffset(CGPoint(x: 0, y: target), animated: false)
                }) { content() }
            }
        }
    }
}
