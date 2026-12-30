import SwiftUI
import WidgetKit
import XCTest
@testable import Codeg

/// The "Waiting for you" widget's pages at the size of a medium widget:
/// `ask-widget-*.png` in `$COMPOSE_SHOTS_DIR`, in light and dark, and as a
/// tinted Home Screen draws them.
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
    private func sheet(_ pages: [AskPage], _ mode: WidgetRenderingMode) -> some View {
        VStack(spacing: 14) {
            ForEach(pages.indices, id: \.self) { index in
                AskWidgetView(page: pages[index])
                    .frame(width: 342, height: 162)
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

    func testTinted() throws {
        for (name, pages) in Self.sheets.prefix(2) {
            try Shot.capture("ask-widget-tinted-\(name)", .dark, in: Shot.composeDirectory, settle: 0.4) {
                sheet(pages, .accented)
            }
        }
    }
}
