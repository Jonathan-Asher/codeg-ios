import SwiftUI
import WidgetKit

/// "Nothing needs you", with the state of the work below it: three numbers, and
/// the last days as bars (medium) or the work by subject (large).
struct AskStatusView: View {
    let status: AskStatus
    let nothing: AskPage.Nothing
    @Environment(\.colorScheme) private var scheme
    @Environment(\.askSize) private var size

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Image(systemName: "checkmark.circle.fill")
                        .accessibilityHidden(true)
                    Text(verbatim: AskText.nothing)
                        .lineLimit(1)
                }
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(AskColor.good(scheme))
                .widgetAccentable()
                .fixedSize()
                Spacer(minLength: 0)
                // The time matters more than which server.
                ViewThatFits(in: .horizontal) {
                    Text(verbatim: AskText.named(when, nothing.serverName))
                    Text(verbatim: when)
                }
                .font(.system(size: 13).monospacedDigit())
                .foregroundStyle(AskColor.secondText(scheme))
                .lineLimit(1)
            }
            HStack(alignment: .top, spacing: 0) {
                AskStatusNumber(value: status.moving, name: AskText.moving, kind: .moving)
                AskStatusNumber(value: status.stalled, name: AskText.stalled, kind: .stalled)
                AskStatusNumber(value: status.liveToday, name: AskText.liveToday, kind: .live)
            }
            .padding(.top, 8)
            if size == .large {
                AskStatusRows(rows: status.rows(others: AskText.others))
                    .padding(.top, 12)
            } else {
                Spacer(minLength: 6)
                AskStatusBars(days: status.livePerDay)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var when: String {
        if let hours = nothing.statusHours { return AskText.asOf(hours: hours) }
        return status.asOf.formatted(date: .omitted, time: .shortened)
    }
}

/// What a color stands for. On a tinted Home Screen, where every color becomes
/// one, they differ in strength instead.
private enum AskStatusKind {
    case moving, stalled, live, none

    func color(_ scheme: ColorScheme, _ mode: WidgetRenderingMode) -> Color {
        guard mode == .fullColor else {
            switch self {
            case .moving: return .white
            case .live: return .white.opacity(0.7)
            case .stalled: return .white.opacity(0.4)
            case .none: return .white.opacity(0.15)
            }
        }
        switch self {
        case .moving: return AskColor.moving(scheme)
        case .stalled: return AskColor.stalled(scheme)
        case .live: return AskColor.good(scheme)
        case .none: return AskColor.hairline(scheme)
        }
    }
}

private struct AskStatusNumber: View {
    let value: Int
    let name: String
    let kind: AskStatusKind
    @Environment(\.colorScheme) private var scheme
    @Environment(\.widgetRenderingMode) private var mode

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value, format: .number)
                .font(.system(size: 28, weight: .bold).monospacedDigit())
            HStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(kind.color(scheme, mode))
                    .frame(width: 9, height: 9)
                Text(verbatim: name)
                    .font(.system(size: 15))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
        }
        .foregroundStyle(AskColor.text(scheme))
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(name): \(value)"))
    }
}

private struct AskStatusBars: View {
    let days: [AskStatus.Day]
    @Environment(\.colorScheme) private var scheme
    @Environment(\.widgetRenderingMode) private var mode

    static let height: CGFloat = 34

    var body: some View {
        let shown = days.suffix(7)
        let most = CGFloat(max(1, shown.map(\.count).max() ?? 1))
        HStack(alignment: .bottom, spacing: 6) {
            ForEach(Array(shown.enumerated()), id: \.offset) { _, day in
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill((day.count > 0 ? AskStatusKind.live : .none).color(scheme, mode))
                    .frame(maxWidth: .infinity)
                    .frame(height: max(2, (CGFloat(day.count) / most * Self.height).rounded()))
            }
        }
        .frame(height: shown.isEmpty ? 0 : Self.height, alignment: .bottom)
        // Time runs left to right here too.
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: AskText.liveDays(shown.map(\.count))))
    }
}

private struct AskStatusRows: View {
    let rows: [AskStatus.Subject]
    @Environment(\.colorScheme) private var scheme
    @Environment(\.widgetRenderingMode) private var mode

    private static let barWidth: CGFloat = 94

    var body: some View {
        let most = CGFloat(max(1, rows.map(\.open).max() ?? 1))
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                VStack(spacing: 0) {
                    Rectangle()
                        .fill(AskStatusKind.none.color(scheme, mode))
                        .frame(height: 1)
                    HStack(spacing: 6) {
                        Text(verbatim: row.name)
                            .foregroundStyle(AskColor.text(scheme))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .privacySensitive()
                        HStack(spacing: 2) {
                            bar(row.moving, .moving, most)
                            bar(row.stalled, .stalled, most)
                            Spacer(minLength: 0)
                        }
                        .frame(width: Self.barWidth)
                        Text(row.open, format: .number)
                            .foregroundStyle(AskColor.text(scheme))
                            .frame(width: 24, alignment: .trailing)
                        Text(verbatim: row.liveToday > 0 ? "+\(row.liveToday)" : "")
                            .fontWeight(.semibold)
                            .foregroundStyle(AskStatusKind.live.color(scheme, mode))
                            .frame(width: 32, alignment: .trailing)
                    }
                    .font(.system(size: 13).monospacedDigit())
                    .frame(maxHeight: 34)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: AskText.subject(row)))
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private func bar(_ count: Int, _ kind: AskStatusKind, _ most: CGFloat) -> some View {
        if count > 0 {
            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                .fill(kind.color(scheme, mode))
                .frame(width: max(3, CGFloat(count) / most * (Self.barWidth - 2)), height: 10)
        }
    }
}
