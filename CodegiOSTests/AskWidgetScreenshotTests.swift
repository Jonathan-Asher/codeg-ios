import SwiftUI
import WidgetKit
import XCTest
@testable import Codeg

/// The "Waiting for you" widget's pages at the size of a medium and of a large
/// widget: `ask-widget-*.png` in `$COMPOSE_SHOTS_DIR`, in light and dark, and
/// as a tinted Home Screen draws them.
@MainActor
final class AskWidgetScreenshotTests: XCTestCase {
    private static let serverID = UUID()

    private static func item(_ text: String, _ options: [String], session: String = "Garden app",
                             minutes: Double = 64, kind: String = "question") -> AskItem {
        AskItem(id: text, kind: kind, text: text, session: session, conversationID: 7,
                askedAt: Date(timeIntervalSinceNow: -minutes * 60), requestID: text, questionID: "q",
                options: options.map {
                    let label = RecommendedLabel.split($0)
                    return AskOption(id: $0, title: label.text, recommended: label.recommended)
                })
    }

    private static func ask(_ item: AskItem, _ position: Int = 1, of total: Int = 3, chosen: Int? = nil,
                            server: String? = nil, notice: AskMemory.Outcome? = nil,
                            warning: AskPage.Warning? = nil) -> AskPage {
        .ask(AskPage.Ask(item: item, serverID: serverID, position: position, total: total,
                         nextID: total > 1 ? "next" : nil, chosen: chosen.map { item.options[$0] },
                         serverName: server, notice: notice, warning: warning))
    }

    private static let invitation = item("Send the invitation to both gardeners about the new watering plan?",
                                         ["Send it (Recommended)", "Don’t send"])
    private static let browser = item("Restart the test browser?", ["Restart (Recommended)", "Leave it"], minutes: 5)
    private static let backup = item("""
        The nightly backup of the photo library has failed three times in a row because the disk is almost full. \
        Should I move the oldest albums to the external drive and run it again tonight, or wait for you?
        """, ["Move them and run it again (Recommended)", "Wait for me"], minutes: 3)
    private static let plans = item("Which plan should the garden follow?",
                                    ["Water every morning before eight, and skip the rainy days",
                                     "Water twice a week in the evening, in every kind of weather (Recommended)"],
                                    minutes: 3000)
    private static let hebrew = item("""
        להשקות את הגינה מחר בבוקר לפני שמונה, או לחכות עד שהגשם ייפסק ולבדוק שוב את לחות האדמה בערוגות \
        הצפוניות ובעציצים שעל המרפסת לפני שמחליטים?
        """, ["להשקות מחר (Recommended)", "לחכות"], session: "גינה", minutes: 12)
    private static let colors = item("Which of these three colors should the fence have?", [], minutes: 30)
    private static let permission = item("Run `npm install`", [], minutes: 1, kind: "permission")

    /// With what each answer does, as a server that sends it.
    private static func explained(_ text: String, _ options: [(String, String?)], minutes: Double = 4) -> AskItem {
        AskItem(id: text, kind: "question", text: text, session: "Garden app", conversationID: 7,
                askedAt: Date(timeIntervalSinceNow: -minutes * 60), requestID: text, questionID: "q",
                options: options.map {
                    let label = RecommendedLabel.split($0.0)
                    return AskOption(id: $0.0, title: label.text, recommended: label.recommended, detail: $0.1)
                })
    }

    private static let gate = explained("Open the garden gate to everyone?", [
        ("Open it (Recommended)", "Every neighbor, from today"), ("Our own street first", "We look, then ask you again"),
        ("Keep it closed", "Nothing changes"),
    ])
    private static let fence = explained("""
        The fence on the north side fell over in last night's storm and two of the posts are broken. The carpenter \
        can come tomorrow morning, but only if the new posts are ordered today before four. Which wood should it be?
        """, [
        ("Larch, untreated, as the rest of the fence already is (Recommended)", "Lasts about fifteen years and turns gray"),
        ("Oak, which costs twice as much but lasts for decades", "Has to be ordered from the sawmill, four days"),
        ("Leave the gap until spring and put up a net against the deer", nil),
    ], minutes: 47)
    private static let rain = explained("להשקות את הגינה מחר בבוקר, או לחכות עד שהגשם ייפסק?", [
        ("להשקות מחר (Recommended)", "לפני שמונה, חצי שעה"), ("לחכות לסוף הגשם", "נבדוק שוב ביום ראשון"),
    ], minutes: 12)

    private static func work(_ subjects: [(String, Int, Int, Int)], days: [Int], hours: Int? = nil,
                             server: String? = nil) -> AskPage {
        let rows = subjects.map { AskStatus.Subject(name: $0.0, moving: $0.1, stalled: $0.2, liveToday: $0.3) }
        let status = AskStatus(
            asOf: Date(timeIntervalSinceNow: -Double(hours ?? 0) * 3600), moving: rows.reduce(0) { $0 + $1.moving },
            stalled: rows.reduce(0) { $0 + $1.stalled }, liveToday: rows.reduce(0) { $0 + $1.liveToday },
            livePerDay: days.enumerated().map { .init(date: "2026-12-\(24 + $0.offset)", count: $0.element) }, subjects: rows)
        return .nothing(.init(serverName: server, checkedAt: Date(), isOld: false, notice: nil, status: status, statusHours: hours))
    }

    private static let busy: [(String, Int, Int, Int)] = [
        ("Vegetables", 7, 9, 7), ("Watering and irrigation pipes", 4, 11, 2), ("Roses", 3, 5, 3), ("Fences", 3, 1, 3),
        ("Compost", 1, 3, 4), ("Greenhouse", 0, 6, 4), ("Paths", 0, 4, 1), ("Bees", 0, 3, 0), ("Tools", 1, 2, 0), ("Seeds", 0, 2, 0),
    ]
    private static let statusPages = [
        work(busy, days: [22, 20, 3, 13, 2, 27, 24]), work(busy, days: [22, 20, 3, 13, 2, 27, 24], hours: 5, server: "Studio"),
        work([("גינת ירק", 2, 1, 1), ("ורדים", 0, 3, 0)], days: [0, 1, 0, 2, 0, 0, 1]),
        work([], days: [0, 0, 0, 0, 0, 0, 0]),
    ]

    func testTheWorkStatus() throws {
        for style in Shot.styles {
            try Shot.capture("ask-widget-status", style, in: Shot.composeDirectory, settle: 0.4) {
                sheet(Self.statusPages, .fullColor)
            }
            for (name, pages) in [("status", Self.statusPages[..<2]), ("status-few", Self.statusPages[2...])] {
                try Shot.capture("ask-widget-large-\(name)", style, in: Shot.composeDirectory, settle: 0.4) {
                    sheet(Array(pages), .fullColor, height: 358)
                }
            }
        }
        try Shot.capture("ask-widget-tinted-status", .dark, in: Shot.composeDirectory, settle: 0.4) {
            sheet([Self.statusPages[0], Self.statusPages[1]], .accented, height: 358)
        }
    }

    /// Pages of the large size, two to a sheet.
    private static var largeSheets: [(name: String, pages: [AskPage])] {
        let now = Date()
        return [
            ("questions", [ask(gate), ask(gate, chosen: 1)]),
            ("long", [ask(fence, 2, server: "Studio"), ask(fence, chosen: 0, server: "Studio")]),
            ("hebrew", [ask(rain, of: 1), ask(rain, of: 2, chosen: 0)]),
            ("plain", [ask(invitation, of: 2, notice: .answered("Open it")), ask(backup, warning: .unreachable(server: "Greenhouse"))]),
            ("app", [ask(colors, 2), ask(permission, of: 1)]),
            ("nothing", [.nothing(.init(serverName: "Studio", checkedAt: now, isOld: false, notice: .answered("Open it"))),
                         .problem(.unreachable(server: "Studio"))]),
        ]
    }

    private static var sheets: [(name: String, pages: [AskPage])] {
        let now = Date()
        return [
            ("questions", [ask(invitation), ask(invitation, chosen: 0), ask(browser, of: 2, notice: .answered("Send it")),
                           ask(browser, of: 1), ask(backup)]),
            ("long", [ask(plans, server: "Studio"), ask(plans, chosen: 0, server: "Studio"), ask(hebrew),
                      ask(hebrew, chosen: 0), ask(colors, 2)]),
            ("trouble", [ask(permission, of: 1), ask(browser, warning: .unreachable(server: "Greenhouse Studio")),
                         ask(browser, warning: .old(since: now.addingTimeInterval(-7000))),
                         ask(browser, notice: .notSent(.unreachable)), ask(browser, notice: .handledElsewhere)]),
            ("nothing", [.nothing(.init(serverName: nil, checkedAt: now, isOld: false, notice: nil)),
                         .nothing(.init(serverName: "Studio", checkedAt: now, isOld: true, notice: .answered("Restart"))),
                         .problem(.openApp), .problem(.unreachable(server: "Studio")),
                         .problem(.signedOut(server: "Studio"))]),
        ]
    }

    @ViewBuilder
    private func sheet(_ pages: [AskPage], _ mode: WidgetRenderingMode, height: CGFloat = 162) -> some View {
        VStack(spacing: 14) {
            ForEach(pages.indices, id: \.self) { index in
                AskWidgetView(page: pages[index])
                    .environment(\.askSize, height > 200 ? .large : .medium)
                    .frame(width: 342, height: height)
                    .background {
                        if mode == .fullColor { AskWidgetGround(page: pages[index]) } else { Color(white: 0.3) }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .environment(\.widgetRenderingMode, mode)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemGray5))
    }

    func testEveryPage() throws {
        for style in Shot.styles {
            for (name, pages) in Self.sheets {
                try Shot.capture("ask-widget-\(name)", style, in: Shot.composeDirectory, settle: 0.4) {
                    sheet(pages, .fullColor)
                }
            }
        }
    }

    func testEveryLargePage() throws {
        for style in Shot.styles {
            for (name, pages) in Self.largeSheets {
                try Shot.capture("ask-widget-large-\(name)", style, in: Shot.composeDirectory, settle: 0.4) {
                    sheet(pages, .fullColor, height: 358)
                }
            }
        }
        // The smallest iPhone's large widget.
        try Shot.capture("ask-widget-large-small-phone", .light, in: Shot.composeDirectory, settle: 0.4) {
            sheet([Self.ask(Self.fence, 2), Self.ask(Self.gate)], .fullColor, height: 324)
        }
    }

    func testTinted() throws {
        try Shot.capture("ask-widget-tinted-large", .dark, in: Shot.composeDirectory, settle: 0.4) {
            sheet([Self.ask(Self.gate), Self.ask(Self.fence)], .accented, height: 358)
        }
        for (name, pages) in Self.sheets.prefix(2) {
            try Shot.capture("ask-widget-tinted-\(name)", .dark, in: Shot.composeDirectory, settle: 0.4) {
                sheet(pages, .accented)
            }
        }
    }
}
