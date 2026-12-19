import SwiftUI

// The pieces every Usage card shares, so a window reads the same way in each:
// its name, its bar's tint, its reset time and the age of its reading
// (desktop: `plan-usage-parts.tsx`).

extension PlanUsageLogic.Level {
    var tint: Color {
        switch self {
        case .normal: Theme.accent
        case .high: Theme.warning
        case .critical: Theme.danger
        }
    }

    var textTint: Color {
        switch self {
        case .normal: Theme.textPrimary
        case .high: Theme.warning
        case .critical: Theme.danger
        }
    }
}

/// A window's usage bar. It fills from the leading edge; `elsewhere` (percent
/// positions) is the part of the used share that came from outside the account
/// pool, drawn lighter; `reserveAt` marks where an account's reserve starts.
struct UsageBar: View {
    let used: Double
    var level: PlanUsageLogic.Level = .normal
    var elsewhere: (from: Double, to: Double)?
    var reserveAt: Double?
    var faded = false
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let filled = width * clamp(used) / 100
            ZStack(alignment: .leading) {
                Rectangle().fill(Color.primary.opacity(0.09))
                HStack(spacing: 0) {
                    if let elsewhere, elsewhere.to > elsewhere.from {
                        Rectangle().fill(level.tint)
                            .frame(width: width * clamp(elsewhere.from) / 100)
                        Rectangle().fill(level.tint.opacity(0.38))
                            .frame(width: width * (clamp(elsewhere.to) - clamp(elsewhere.from)) / 100)
                    } else {
                        Rectangle().fill(level.tint).frame(width: filled)
                    }
                }
            }
            .clipShape(Capsule())
            .overlay(alignment: .leading) {
                if let reserveAt {
                    Capsule()
                        .fill(Theme.textPrimary.opacity(0.75))
                        .frame(width: 2, height: height + 5)
                        .padding(.leading, max(0, width * clamp(reserveAt) / 100 - 1))
                        .accessibilityHidden(true)
                }
            }
        }
        .frame(height: height)
        .opacity(faded ? 0.4 : 1)
        .accessibilityElement()
        .accessibilityLabel(Text(verbatim: UsageFormat.percent(Int(clamp(used).rounded()), locale: .current)))
    }

    private func clamp(_ value: Double) -> Double {
        value.isFinite ? min(100, max(0, value)) : 0
    }
}

/// A small capsule label.
struct UsageBadge: View {
    enum Tone { case neutral, accent, warning, danger }

    let text: Text
    var tone: Tone = .neutral

    init(_ key: LocalizedStringKey, tone: Tone = .neutral) {
        text = Text(key)
        self.tone = tone
    }

    init(verbatim: String, tone: Tone = .neutral) {
        text = Text(verbatim: verbatim)
        self.tone = tone
    }

    private var tint: Color {
        switch tone {
        case .neutral: Theme.textSecondary
        case .accent: Theme.accent
        case .warning: Theme.warning
        case .danger: Theme.danger
        }
    }

    var body: some View {
        text
            .font(.caption2.weight(.semibold))
            .lineLimit(1)
            .foregroundStyle(tone == .accent ? Theme.onAccent : tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background {
                if tone == .accent {
                    Capsule().fill(Theme.accent)
                } else {
                    Capsule().fill(tint.opacity(0.13))
                }
            }
    }
}

/// A tinted box with a line or two of text, for notices inside a card.
struct UsageNoteBox<Content: View>: View {
    var tone: UsageNotice.Tone = .info
    @ViewBuilder var content: () -> Content

    private var tint: Color {
        switch tone {
        case .success: DiffPalette.addText
        case .info: Theme.textSecondary
        case .warning: Theme.warning
        case .error: Theme.danger
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) { content() }
            .font(.footnote)
            .foregroundStyle(tone == .info ? Theme.textSecondary : tint)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                    .strokeBorder(tint.opacity(0.30), lineWidth: 0.75)
            )
    }
}

/// What a change came to, as an opaque banner: the words in the text colors
/// and the tone only on the icon and the edge, so a refusal reads in light and
/// dark alike (red words on red-tinted glass over a red bar didn't). The
/// screen puts it below its content, never over a card.
struct UsageNoticeBanner: View {
    let notice: UsageNotice
    let dismiss: () -> Void

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
    }

    private var tint: Color {
        switch notice.tone {
        case .success: DiffPalette.addText
        case .info: Theme.accent
        case .warning: Theme.warning
        case .error: Theme.danger
        }
    }

    private var symbol: String {
        switch notice.tone {
        case .success: "checkmark.circle.fill"
        case .info: "info.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .error: "exclamationmark.circle.fill"
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(tint)
                .padding(.top, 1)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: notice.text)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                if let detail = notice.detail {
                    Text(verbatim: detail)
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Theme.textTertiary)
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Dismiss"))
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 10)
        .background(Theme.bgElevated, in: shape)
        .overlay(shape.strokeBorder(tint.opacity(0.55), lineWidth: 1))
        .shadow(color: .black.opacity(0.18), radius: 14, y: 4)
        .contentShape(shape)
        .onTapGesture(perform: dismiss)
    }
}

/// The icon a card leads with: an agent's own mark, or a symbol.
struct UsageProviderIcon: View {
    let agent: AgentType?
    var symbol = "gauge.with.dots.needle.67percent"

    var body: some View {
        Group {
            if let agent {
                AgentIcon(agent: agent)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.accent)
            }
        }
        .frame(width: 20, height: 20)
    }
}

/// A provider card: glass, with its header (icon, name, badges, an optional
/// trailing control) above its content.
struct UsageCard<Badges: View, Trailing: View, Content: View>: View {
    let agent: AgentType?
    var symbol = "gauge.with.dots.needle.67percent"
    let title: String
    @ViewBuilder var badges: () -> Badges
    @ViewBuilder var trailing: () -> Trailing
    @ViewBuilder var content: () -> Content

    var body: some View {
        GlassCard(cornerRadius: Theme.Radius.lg, padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 10) {
                    UsageProviderIcon(agent: agent, symbol: symbol)
                    FlowLayout(spacing: 6, lineSpacing: 6) {
                        Text(verbatim: title)
                            .font(.headline)
                            .foregroundStyle(Theme.textPrimary)
                        badges()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    trailing()
                }
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

extension UsageCard where Trailing == EmptyView {
    init(agent: AgentType?, symbol: String = "gauge.with.dots.needle.67percent", title: String,
         @ViewBuilder badges: @escaping () -> Badges, @ViewBuilder content: @escaping () -> Content) {
        self.init(agent: agent, symbol: symbol, title: title, badges: badges, trailing: { EmptyView() },
                  content: content)
    }
}

/// Why a card has no numbers, in its own words.
struct UsageEmptyState: View {
    let title: String
    let hint: String
    var raw: [String] = []

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "gauge.with.dots.needle.0percent")
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(Theme.textTertiary)
            Text(verbatim: title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.textPrimary)
            Text(verbatim: hint)
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if !raw.isEmpty {
                ScrollView {
                    Text(verbatim: raw.joined(separator: "\n"))
                        .font(.mono(11))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 160)
                .padding(8)
                .background(Theme.codeSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 18)
        .padding(.horizontal, 12)
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                .strokeBorder(Theme.surfaceStroke, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        )
    }
}

/// Words the Usage screen builds from numbers.
enum UsageText {
    static func windowTitle(_ window: PlanUsageWindow) -> String {
        switch PlanUsageLogic.windowName(window) {
        case .session5h: return String(localized: "5-hour session")
        case .sessionSpan(let span): return String(localized: "\(span) session")
        case .weekly: return String(localized: "Weekly")
        case .weeklyModel(let model): return String(localized: "Weekly · \(model)")
        case .weeklyWithExtra: return String(localized: "Weekly, incl. extra usage")
        case .extraUsage: return String(localized: "Extra usage")
        case .monthly: return String(localized: "Monthly")
        case .daily: return String(localized: "Daily")
        case .creditPeriod: return String(localized: "Current period")
        case .other(let label): return String(localized: "\(label) window")
        }
    }

    static func used(_ percent: Int, locale: Locale) -> String {
        String(localized: "\(UsageFormat.percent(percent, locale: locale)) used")
    }

    static func left(_ percent: Int, locale: Locale) -> String {
        String(localized: "\(UsageFormat.percent(percent, locale: locale)) left")
    }

    /// "Resets in 2h 14m" (with the clock time when `absolute`), or that it
    /// already has.
    static func reset(_ window: PlanUsageWindow, now: TimeInterval, locale: Locale, absolute: Bool = false) -> String {
        guard let at = window.resetsAt else { return String(localized: "Reset time unknown") }
        if at <= now {
            return String(localized: "Reset \(UsageFormat.duration(now - at, locale: locale)) ago — no newer reading yet")
        }
        let text = String(localized: "Resets in \(UsageFormat.duration(at - now, locale: locale))")
        return absolute ? "\(text) · \(UsageFormat.absolute(at, locale: locale, now: now))" : text
    }

    /// "Updated 3m ago" / "Updated just now".
    static func updated(_ observedAt: TimeInterval, now: TimeInterval, locale: Locale) -> String? {
        guard observedAt > 0 else { return nil }
        let age = max(0, now - observedAt)
        return age < 60 ? String(localized: "Updated just now")
            : String(localized: "Updated \(UsageFormat.duration(age, locale: locale)) ago")
    }

    static func count(_ n: Int, one: String, many: (String) -> String) -> String {
        n == 1 ? one : many(String(n))
    }

    static func accounts(_ n: Int) -> String {
        count(n, one: String(localized: "1 account")) { String(localized: "\($0) accounts") }
    }

    static func sessions(_ n: Int) -> String {
        count(n, one: String(localized: "1 session")) { String(localized: "\($0) sessions") }
    }

    static func calls(_ n: Int) -> String {
        count(n, one: String(localized: "1 call")) { String(localized: "\($0) calls") }
    }

    static func resetsAvailable(_ n: Int) -> String {
        count(n, one: String(localized: "1 reset available")) { String(localized: "\($0) resets available") }
    }

    static func balance(_ balance: PlanUsageBalance, locale: Locale) -> (name: String, value: String)? {
        guard let line = PlanUsageLogic.balanceLine(balance) else { return nil }
        let money = { (amount: Double) in UsageFormat.balance(amount, unit: balance.unit, locale: locale) }
        switch line {
        case .paygOff:
            return (String(localized: "Pay-as-you-go"), String(localized: "Off"))
        case .paygUsed(let used, let limit):
            return (String(localized: "Pay-as-you-go"), String(localized: "\(money(used)) of \(money(limit)) used"))
        case .paygLeft(let remaining):
            return (String(localized: "Pay-as-you-go"), String(localized: "\(money(remaining)) left"))
        case .prepaidNone:
            return (String(localized: "Prepaid credits"), String(localized: "None"))
        case .prepaidLeft(let remaining):
            return (String(localized: "Prepaid credits"), String(localized: "\(money(remaining)) left"))
        case .creditsUnlimited:
            return (String(localized: "Credits"), String(localized: "Unlimited"))
        case .creditsLeft(let remaining):
            return (String(localized: "Credits"), String(localized: "\(money(remaining)) left"))
        }
    }

    /// Where a reading came from.
    static func source(_ snapshot: PlanUsageSnapshot) -> String {
        switch snapshot.agent {
        case "grok": return String(localized: "Asked of Grok itself, through its own billing read")
        case "codex":
            return snapshot.source == "live" ? String(localized: "Read from Codex itself")
                : String(localized: "From the newest Codex session log")
        default:
            return snapshot.source == "saved" ? String(localized: "Last reading saved before codeg restarted")
                : String(localized: "From Claude Code turns in codeg")
        }
    }
}

/// One limit window of a provider's own reading: its name and percent, the
/// bar, what is left and when it resets.
struct UsageWindowRow: View {
    let window: PlanUsageWindow
    let now: TimeInterval
    var snapshot: PlanUsageSnapshot?
    var level: PlanUsageLogic.Level?
    var absoluteReset = true

    @Environment(\.locale) private var locale

    var body: some View {
        let split = PlanUsageLogic.splitPercent(window.usedPercent)
        let reset = PlanUsageLogic.hasReset(window, now: now)
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: UsageText.windowTitle(window))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 8)
                Text(verbatim: UsageText.used(split.used, locale: locale))
                    .font(.mono(13, weight: .medium))
                    .foregroundStyle(reset ? Theme.textTertiary : Theme.textPrimary)
            }
            UsageBar(used: Double(split.used), level: level ?? PlanUsageLogic.usageLevel(window.usedPercent),
                     faded: reset)
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(verbatim: UsageText.left(split.left, locale: locale))
                Spacer(minLength: 8)
                Text(verbatim: UsageText.reset(window, now: now, locale: locale, absolute: absoluteReset))
                    .multilineTextAlignment(.trailing)
            }
            .font(.caption)
            .foregroundStyle(Theme.textSecondary)
            if let snapshot, let lag = PlanUsageLogic.windowLagSince(window, snapshot: snapshot) {
                Text("As of \(UsageFormat.duration(max(0, now - lag), locale: locale)) ago")
                    .font(.caption2)
                    .foregroundStyle(Theme.textTertiary)
            }
        }
    }
}

/// When a reading was taken, and where it came from.
struct UsageObservedLine: View {
    let snapshot: PlanUsageSnapshot
    let now: TimeInterval
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let updated = UsageText.updated(snapshot.observedAt, now: now, locale: locale) {
                Text(verbatim: "\(updated) · \(UsageFormat.absolute(snapshot.observedAt, locale: locale, now: now))")
            }
            Text(verbatim: UsageText.source(snapshot))
        }
        .font(.caption)
        .foregroundStyle(Theme.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// A provider's balances beside its windows, one line each.
struct UsageBalanceList: View {
    let balances: [PlanUsageBalance]
    @Environment(\.locale) private var locale

    private struct Row: Identifiable {
        let id: String
        let name: String
        let value: String
    }

    var body: some View {
        let rows: [Row] = balances.compactMap { balance in
            guard let words = UsageText.balance(balance, locale: locale) else { return nil }
            return Row(id: balance.id, name: words.name, value: words.value)
        }
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Divider()
                ForEach(rows) { row in
                    HStack(alignment: .firstTextBaseline) {
                        Text(verbatim: row.name).foregroundStyle(Theme.textSecondary)
                        Spacer(minLength: 8)
                        Text(verbatim: row.value)
                            .font(.mono(12))
                            .foregroundStyle(Theme.textPrimary)
                    }
                    .font(.caption)
                }
            }
        }
    }
}
