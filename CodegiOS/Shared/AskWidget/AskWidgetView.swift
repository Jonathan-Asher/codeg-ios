import AppIntents
import SwiftUI
import WidgetKit

private struct AskSizeKey: EnvironmentKey {
    static let defaultValue = AskSize.medium
}

extension EnvironmentValues {
    /// The size the widget is drawn at.
    var askSize: AskSize {
        get { self[AskSizeKey.self] }
        set { self[AskSizeKey.self] = newValue }
    }
}

/// The "Waiting for you" widget: one question with its answers, a second tap
/// before one is sent, "Nothing needs you", or what is wrong.
struct AskWidgetView: View {
    let page: AskPage
    @Environment(\.askSize) private var size

    static let padding: CGFloat = 20

    var body: some View {
        Group {
            switch page {
            case .ask(let ask):
                if let chosen = ask.chosen {
                    AskConfirmView(ask: ask, chosen: chosen)
                } else if size == .large {
                    AskLargeQuestionView(ask: ask)
                } else {
                    AskQuestionView(ask: ask)
                }
            case .nothing(let nothing):
                if let status = nothing.status {
                    AskStatusView(status: status, nothing: nothing)
                } else {
                    AskNothingView(nothing: nothing)
                }
            case .problem(let problem):
                AskProblemView(problem: problem)
            }
        }
        .padding(Self.padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetURL(link)
    }

    /// A tap beside the buttons: the session that asks.
    private var link: URL? {
        guard case .ask(let ask) = page else { return AskLink.app }
        return AskLink.url(conversationID: ask.item.conversationID, serverID: ask.serverID)
    }
}

/// What is behind a page: blue while something waits, else the plain ground.
struct AskWidgetGround: View {
    let page: AskPage
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if case .ask = page { AskColor.askGround(scheme) } else { AskColor.ground(scheme) }
    }
}

/// The widget's colors, from the design.
enum AskColor {
    static func ground(_ scheme: ColorScheme) -> Color { scheme == .dark ? hex(0x17191F) : .white }
    static func text(_ scheme: ColorScheme) -> Color { hex(scheme == .dark ? 0xF2F3F5 : 0x14161A) }
    static func secondText(_ scheme: ColorScheme) -> Color { hex(scheme == .dark ? 0xA0A6B1 : 0x646A75) }
    static func good(_ scheme: ColorScheme) -> Color { hex(scheme == .dark ? 0x45CC72 : 0x0A7A2A) }
    static func moving(_ scheme: ColorScheme) -> Color { hex(scheme == .dark ? 0x519CED : 0x2370CD) }
    static func stalled(_ scheme: ColorScheme) -> Color { hex(scheme == .dark ? 0x2C4F7C : 0x9DC8F7) }
    static func hairline(_ scheme: ColorScheme) -> Color { hex(scheme == .dark ? 0x2B2F38 : 0xE4E7EC) }
    static func askGround(_ scheme: ColorScheme) -> Color { hex(scheme == .dark ? 0x103A72 : 0x1757AC) }
    static func askSecondText(_ scheme: ColorScheme) -> Color { hex(scheme == .dark ? 0xB9D3F3 : 0xCFE2F9) }
    /// On the white button.
    static let onWhite = hex(0x15468A)

    private static func hex(_ value: UInt32) -> Color {
        Color(.sRGB, red: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255,
              blue: Double(value & 0xFF) / 255)
    }
}

// MARK: - A question

private struct AskQuestionView: View {
    let ask: AskPage.Ask

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            AskHeader(ask: ask)
            AskQuestionText(item: ask.item)
                .padding(.top, 3)
            Spacer(minLength: 4)
            HStack(spacing: 8) {
                if ask.item.isAnswerable(on: .medium) {
                    ForEach(ask.item.options, id: \.id) { option in
                        Button(intent: ChooseAnswerIntent(serverID: ask.serverID, requestID: ask.item.requestID,
                                                          optionID: option.id)) {
                            AskButtonLabel(title: option.title, prominent: option.recommended)
                                .privacySensitive()
                        }
                        .accessibilityLabel(Text(verbatim: AskText.answerLabel(option)))
                    }
                } else if let url = AskLink.url(conversationID: ask.item.conversationID, serverID: ask.serverID) {
                    Link(destination: url) {
                        AskButtonLabel(title: AskText.open, prominent: true)
                    }
                }
                if let nextID = ask.nextID {
                    Button(intent: ShowNextAskIntent(itemID: nextID)) {
                        AskNextLabel()
                    }
                    .accessibilityLabel(Text(verbatim: AskText.next))
                }
            }
            .buttonStyle(.plain)
        }
    }
}

/// The large size: the answers under each other, each with what it does, and
/// the arrow at the top, where it leaves them the whole width.
///
/// A question that doesn't fit is set smaller, then takes the lines that say
/// what the answers do (the second tap shows those), and only then is cut.
private struct AskLargeQuestionView: View {
    let ask: AskPage.Ask

    var body: some View {
        ViewThatFits(in: .vertical) {
            page(.whole(20), details: true)
            page(.whole(15), details: true)
            page(.whole(15), details: false)
            page(.cut, details: false)
        }
    }

    private func page(_ fit: AskQuestionText.Fit, details: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                AskHeader(ask: ask)
                if let nextID = ask.nextID {
                    Button(intent: ShowNextAskIntent(itemID: nextID)) {
                        AskNextLabel()
                    }
                    .accessibilityLabel(Text(verbatim: AskText.next))
                }
            }
            AskQuestionText(item: ask.item, fit: fit)
                .padding(.top, 6)
            Spacer(minLength: 8)
            VStack(spacing: 8) {
                if ask.item.isAnswerable(on: .large) {
                    ForEach(ask.item.options, id: \.id) { option in
                        Button(intent: ChooseAnswerIntent(serverID: ask.serverID, requestID: ask.item.requestID,
                                                          optionID: option.id)) {
                            AskOptionRow(option: option, showsDetail: details)
                                .privacySensitive()
                        }
                        .accessibilityLabel(Text(verbatim: AskText.answerLabel(option)))
                        .accessibilityHint(Text(verbatim: option.detail ?? ""))
                    }
                } else if let url = AskLink.url(conversationID: ask.item.conversationID, serverID: ask.serverID) {
                    Link(destination: url) {
                        AskButtonLabel(title: AskText.open, prominent: true)
                    }
                }
            }
            // The answers get their height first; the question takes the rest.
            .fixedSize(horizontal: false, vertical: true)
            .layoutPriority(1)
        }
        .buttonStyle(.plain)
    }
}

/// One answer of the large size.
private struct AskOptionRow: View {
    let option: AskOption
    let showsDetail: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.widgetRenderingMode) private var mode

    private var isWhite: Bool { option.recommended && mode == .fullColor }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: option.title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(isWhite ? AskColor.onWhite : .white)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .askDirection(of: option.title)
            if showsDetail, let detail = option.detail {
                Text(verbatim: detail)
                    .font(.system(size: 13))
                    .foregroundStyle(isWhite ? AskColor.onWhite.opacity(0.85) : AskColor.askSecondText(scheme))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .askDirection(of: detail)
            }
        }
        .multilineTextAlignment(.leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .frame(minHeight: 44)
        .background(AskButtonGround(prominent: option.recommended))
        .contentShape(Rectangle())
    }
}

/// The question and which session asks. A long question takes the session's
/// line too.
private struct AskQuestionText: View {
    enum Fit {
        /// All of it, in this size.
        case whole(CGFloat)
        /// As much as there is room for.
        case cut
        /// All of it if it fits, else as much as does.
        case any
    }

    let item: AskItem
    var fit = Fit.any
    @Environment(\.colorScheme) private var scheme

    private var text: String { item.text.isEmpty ? AskText.kind(item.kind) : item.text }

    var body: some View {
        Group {
            switch fit {
            case .whole(let fontSize):
                whole(fontSize)
            case .cut:
                question(15)
            case .any:
                ViewThatFits(in: .vertical) {
                    whole(15)
                    question(15)
                }
            }
        }
        .privacySensitive()
    }

    /// All of the question, with the session under it.
    private func whole(_ fontSize: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            question(fontSize).fixedSize(horizontal: false, vertical: true)
            if let session = item.session {
                Text(verbatim: session)
                    .font(.system(size: fontSize > 15 ? 15 : 13))
                    .foregroundStyle(AskColor.askSecondText(scheme))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .askDirection(of: session)
            }
        }
    }

    private func question(_ fontSize: CGFloat) -> some View {
        Text(verbatim: text)
            .font(.system(size: fontSize, weight: .semibold))
            .foregroundStyle(.white)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .askDirection(of: text)
    }
}

/// "1 of 3" and how long it waits, or what became of the last answer.
private struct AskHeader: View {
    let ask: AskPage.Ask
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if let notice = ask.notice {
                AskNoticeText(outcome: notice, color: .white)
                Spacer(minLength: 0)
                Text(verbatim: AskText.left(ask.total))
                    .layoutPriority(1)
            } else {
                Text(verbatim: AskText.position(ask))
                    .lineLimit(1)
                    .layoutPriority(ask.warning == nil ? 2 : 0)
                Spacer(minLength: 0)
                Group {
                    if let warning = ask.warning {
                        Label { Text(verbatim: AskText.warning(warning)) } icon: {
                            Image(systemName: "exclamationmark.triangle.fill")
                        }
                        .labelStyle(AskInlineLabel())
                    } else {
                        AskAge(since: ask.item.askedAt)
                    }
                }
                .lineLimit(1)
                .layoutPriority(1)
            }
        }
        .font(.system(size: 13).monospacedDigit())
        .foregroundStyle(AskColor.askSecondText(scheme))
    }
}

/// "5 minutes", "1 hour": counts on by itself. In a widget such a text takes
/// all the width it can get, so it is held to the end of the line and comes
/// after the counter beside it (`AskHeader`).
private struct AskAge: View {
    let since: Date

    var body: some View {
        Text(.currentDate, format: .offset(to: since, allowedFields: [.day, .hour, .minute], maxFieldCount: 1,
                                           sign: .never))
            .multilineTextAlignment(.trailing)
            .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

private struct AskNoticeText: View {
    let outcome: AskMemory.Outcome
    let color: Color

    var body: some View {
        Label {
            Text(verbatim: AskText.outcome(outcome))
                .lineLimit(1)
        } icon: {
            Image(systemName: AskText.isGood(outcome) ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .accessibilityHidden(true)
        }
        .labelStyle(AskInlineLabel())
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(color)
        .privacySensitive()
    }
}

private struct AskInlineLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            configuration.icon
            configuration.title
        }
    }
}

// MARK: - The second tap

private struct AskConfirmView: View {
    let ask: AskPage.Ask
    let chosen: AskOption
    @Environment(\.colorScheme) private var scheme
    @Environment(\.askSize) private var size

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(verbatim: AskText.confirmHeader)
                Spacer(minLength: 0)
                Text(verbatim: AskText.position(ask))
                    .lineLimit(1)
            }
            .font(.system(size: 13).monospacedDigit())
            .foregroundStyle(AskColor.askSecondText(scheme))

            VStack(alignment: .leading, spacing: 2) {
                // The answer in full: a button may have cut it.
                Text(verbatim: chosen.title)
                    .font(.system(size: size == .large ? 20 : 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .askDirection(of: chosen.title)
                if size == .large, let detail = chosen.detail {
                    Text(verbatim: detail)
                        .font(.system(size: 15))
                        .foregroundStyle(.white)
                        .lineLimit(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .askDirection(of: detail)
                        .padding(.bottom, 8)
                }
                Text(verbatim: ask.item.text)
                    .font(.system(size: 13))
                    .foregroundStyle(AskColor.askSecondText(scheme))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .askDirection(of: ask.item.text)
            }
            .multilineTextAlignment(.leading)
            .privacySensitive()
            .padding(.top, 3)

            Spacer(minLength: 4)
            HStack(spacing: 8) {
                Button(intent: SendAnswerIntent(serverID: ask.serverID, requestID: ask.item.requestID,
                                                optionID: chosen.id)) {
                    AskButtonLabel(title: AskText.send, prominent: true)
                }
                .accessibilityLabel(Text(verbatim: "\(AskText.send): \(chosen.title)"))
                Button(intent: BackToQuestionIntent()) {
                    AskButtonLabel(title: AskText.back, prominent: false)
                }
            }
            .buttonStyle(.plain)
        }
    }
}

// MARK: - Buttons

/// A button's face. The recommended one is white; on a tinted or clear Home
/// Screen, where every color becomes one, it is the more solid one instead.
private struct AskButtonLabel: View {
    let title: String
    let prominent: Bool
    @Environment(\.widgetRenderingMode) private var mode

    static let height: CGFloat = 36

    var body: some View {
        ViewThatFits(in: .horizontal) {
            Text(verbatim: title)
                .font(.system(size: 15, weight: .semibold))
                .lineLimit(1)
            Text(verbatim: title)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(2)
        }
        .multilineTextAlignment(.center)
        .foregroundStyle(prominent && mode == .fullColor ? AskColor.onWhite : .white)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity)
        .frame(height: Self.height)
        .background(AskButtonGround(prominent: prominent))
        .contentShape(Rectangle())
    }
}

private struct AskNextLabel: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: AskButtonLabel.height, height: AskButtonLabel.height)
            .background(AskButtonGround(prominent: false))
            .contentShape(Rectangle())
    }
}

private struct AskButtonGround: View {
    let prominent: Bool
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(.white.opacity(opacity))
    }

    private var opacity: Double {
        if mode == .fullColor { return prominent ? 1 : 0.18 }
        return prominent ? 0.38 : 0.14
    }
}

// MARK: - Nothing waits, or something is wrong

private struct AskNothingView: View {
    let nothing: AskPage.Nothing
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .accessibilityHidden(true)
                Text(verbatim: AskText.nothing)
                    .lineLimit(1)
            }
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(AskColor.good(scheme))
            .widgetAccentable()
            if let notice = nothing.notice {
                AskNoticeText(outcome: notice, color: AskColor.text(scheme))
                    .padding(.top, 6)
            }
            Spacer(minLength: 0)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if nothing.isOld { Image(systemName: "exclamationmark.triangle.fill") }
                Text(verbatim: AskText.named(AskText.checked(nothing.checkedAt), nothing.serverName))
                    .lineLimit(1)
            }
            .font(.system(size: 13).monospacedDigit())
            .foregroundStyle(AskColor.secondText(scheme))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct AskProblemView: View {
    let problem: AskPage.Problem
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let words = AskText.problem(problem)
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: words.title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(AskColor.text(scheme))
                .lineLimit(2)
            Text(verbatim: words.detail)
                .font(.system(size: 13))
                .foregroundStyle(AskColor.secondText(scheme))
                .lineLimit(2)
                .padding(.top, 2)
            Spacer(minLength: 4)
            switch problem {
            case .unreachable, .refused:
                Button(intent: RefreshAsksIntent()) {
                    AskPlainButtonLabel(title: AskText.tryAgain)
                }
            case .openApp, .noServer, .signedOut, .tooOld:
                if let url = AskLink.app {
                    Link(destination: url) { AskPlainButtonLabel(title: AskText.open) }
                }
            case .locked:
                EmptyView()
            }
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A button on the plain ground.
private struct AskPlainButtonLabel: View {
    let title: String
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Text(verbatim: title)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(AskColor.text(scheme))
            .padding(.horizontal, 20)
            .frame(height: AskButtonLabel.height)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(AskColor.text(scheme).opacity(0.1)))
            .contentShape(Rectangle())
    }
}

private extension View {
    /// Lay a text out the way it reads: a Hebrew question starts on the right.
    func askDirection(of text: String) -> some View {
        environment(\.layoutDirection, TextDirection.detect(text) ?? .leftToRight)
    }
}
