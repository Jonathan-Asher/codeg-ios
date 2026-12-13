import SwiftUI
import QuartzCore

/// Where the pager's scroll stands, for the parts that follow the finger
/// (the backdrop, the dots, the title). Kept apart from the pages, so a
/// frame of the swipe redraws only those.
@MainActor
@Observable
final class SpacePagerState {
    /// The content offset over the page width: 2.4 is 40% of the way from
    /// the third page to the fourth.
    private(set) var position: Double = 0
    /// The page nearest the scroll (what the title names).
    private(set) var visibleIndex = 0
    @ObservationIgnored private(set) var width: Double = 0

    func update(offset: Double, width: Double) {
        guard width > 0 else { return }
        self.width = width
        let next = offset / width
        if abs(next - position) > 0.0005 { position = next }
        let index = Int(next.rounded())
        if index != visibleIndex { visibleIndex = index }
    }

    /// Put the scroll at `index` (the pager came to a page without a swipe).
    func place(at index: Int) {
        if position != Double(index) { position = Double(index) }
        if visibleIndex != index { visibleIndex = index }
    }
}

/// The finger's recent travel, for the lift's decision
/// (``SpaceSwipe/target(start:offset:width:velocity:count:)``). Written by
/// the scroll geometry callbacks and read by the scroll target behavior.
final class SpaceSwipeTracker: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [SpaceSwipe.Sample] = []
    private var start: Int?

    static func now() -> Double { CACurrentMediaTime() * 1000 }

    /// A drag began at `offset`.
    func began(offset: Double, width: Double) {
        lock.withLock {
            samples = [SpaceSwipe.Sample(at: Self.now(), offset: offset)]
            start = width > 0 ? Int((offset / width).rounded()) : 0
        }
    }

    func moved(offset: Double) {
        lock.withLock {
            guard start != nil else { return }
            samples.append(SpaceSwipe.Sample(at: Self.now(), offset: offset))
            if samples.count > 64 { samples.removeFirst(samples.count - 64) }
        }
    }

    func ended() {
        lock.withLock {
            start = nil
            samples = []
        }
    }

    /// The page a lift goes to. Without a drag under way (a size change, a
    /// jump), the page nearest `proposed`.
    func target(width: Double, count: Int, proposed: Double, fallbackStart: Int) -> Int {
        lock.withLock {
            guard count > 0, width > 0 else { return 0 }
            guard let start, let last = samples.last else {
                return min(max(0, Int((proposed / width).rounded())), count - 1)
            }
            let velocity = SpaceSwipe.velocity(samples, at: Self.now())
            return SpaceSwipe.target(start: start, offset: last.offset, width: width, velocity: velocity, count: count)
        }
    }
}

/// Paging with the desktop's commit rule: on to the next page past 35% of
/// the width or on a flick, back otherwise (native paging needs 50%).
struct SpacePagingBehavior: ScrollTargetBehavior {
    let tracker: SpaceSwipeTracker
    let count: Int

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        let width = Double(context.containerSize.width)
        guard width > 0, count > 0 else { return }
        let start = Int((Double(context.originalTarget.rect.minX) / width).rounded())
        let index = tracker.target(width: width, count: count, proposed: Double(target.rect.minX),
                                   fallbackStart: start)
        target.rect.origin.x = CGFloat(Double(index) * width)
    }
}

/// The scroll's offset and page width, as one value for the geometry
/// callback.
struct SpaceScrollMetrics: Equatable {
    var offset: Double
    var width: Double
}

// MARK: - The parts that follow the finger

/// The backdrop under every page: the look of the page shown, mixed with
/// the next one's while a swipe crosses between them.
struct SpacePagerBackdrop: View {
    let pages: [SpacePage]
    let pager: SpacePagerState
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.self) private var environment

    var body: some View {
        SpaceBackdrop(look: look)
    }

    private var look: SpaceLook {
        guard !pages.isEmpty else { return lookOf(nil) }
        let position = min(max(0, pager.position), Double(pages.count - 1))
        let lower = Int(position.rounded(.down))
        let upper = min(lower + 1, pages.count - 1)
        let t = position - Double(lower)
        return lookOf(pages[lower]).mixed(with: lookOf(pages[upper]), t)
    }

    private func lookOf(_ page: SpacePage?) -> SpaceLook {
        SpaceLook.of(page?.color, mode: SpaceMode(colorScheme),
                     appBackdrop: SpaceRGB(Theme.bg.resolve(in: environment)),
                     appAccent: SpaceRGB(Theme.accent.resolve(in: environment)))
    }
}

/// A page's accent (its space's color, or the app's).
struct SpaceAccent {
    static func color(_ page: SpacePage?, scheme: ColorScheme) -> Color {
        guard let color = page?.color else { return Theme.accent }
        return SpaceRGB(SpaceColors.tintTokens(color, SpaceMode(scheme)).primary).color
    }
}

/// The row of page dots under the title: one per page, in its space's
/// color, the shown one drawn long, a divider between servers, and a badge
/// on a space with a session waiting for the user (so attention in another
/// space isn't hidden). A tap goes to that page; VoiceOver adjusts it.
struct SpaceDotsBar: View {
    let pages: [SpacePage]
    let pager: SpacePagerState
    let badges: [SpacePageKey: SpaceBadges]
    let onSelect: (SpacePage) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(Array(pages.enumerated()), id: \.element.id) { index, page in
                        if index > 0, pages[index - 1].server.id != page.server.id {
                            Capsule()
                                .fill(Theme.textTertiary.opacity(0.5))
                                .frame(width: 1, height: 10)
                                .padding(.horizontal, 6)
                        }
                        Button { onSelect(page) } label: {
                            SpaceDot(page: page,
                                     selectedness: max(0, 1 - abs(pager.position - Double(index))),
                                     waiting: badges[page.key]?.hasWaiting ?? false)
                                .frame(minWidth: 14, minHeight: 24)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .id(page.key)
                    }
                }
                .padding(.horizontal, Theme.Layout.screenHMargin)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: pager.visibleIndex) { _, index in
                guard pages.indices.contains(index) else { return }
                withAnimation(Theme.Motion.chrome) { proxy.scrollTo(pages[index].key, anchor: .center) }
            }
        }
        .frame(height: 28)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Spaces"))
        .accessibilityValue(Text(accessibilityValue))
        .accessibilityAdjustableAction { direction in
            let index = pager.visibleIndex
            switch direction {
            case .increment: if index + 1 < pages.count { onSelect(pages[index + 1]) }
            case .decrement: if index > 0 { onSelect(pages[index - 1]) }
            @unknown default: break
            }
        }
    }

    private var accessibilityValue: String {
        let index = min(max(0, pager.visibleIndex), max(0, pages.count - 1))
        guard pages.indices.contains(index) else { return "" }
        let page = pages[index]
        var text = String(localized: "\(page.title) on \(page.server.name), \(index + 1) of \(pages.count)")
        let waiting = pages.filter { badges[$0.key]?.hasWaiting ?? false }.map(\.title)
        if !waiting.isEmpty {
            text += ". " + String(localized: "Waiting for you in \(waiting.joined(separator: ", "))")
        }
        return text
    }
}

/// One page dot: its space's color, longer the nearer the scroll is to it,
/// with a badge when a session there waits for the user.
struct SpaceDot: View {
    let page: SpacePage
    /// 1 on the page shown, 0 a page or more away.
    let selectedness: Double
    let waiting: Bool

    private var fill: Color {
        if let hex = SpaceColors.swatchHex(page.colorText), let color = Color(hexString: hex) { return color }
        return Theme.textSecondary
    }

    var body: some View {
        Capsule()
            .fill(fill)
            .frame(width: 7 + 13 * selectedness, height: 7)
            .opacity(0.42 + 0.58 * selectedness)
            .overlay(alignment: .topTrailing) {
                if waiting {
                    Circle()
                        .fill(Theme.warning)
                        .frame(width: 6, height: 6)
                        .overlay(Circle().strokeBorder(Theme.bg, lineWidth: 1))
                        .offset(x: 3, y: -4)
                }
            }
            .padding(.horizontal, 3.5)
    }
}

/// The title: the shown space's icon and name over its server's name; a
/// tap opens the space list.
struct SpaceTitleButton: View {
    let pages: [SpacePage]
    let pager: SpacePagerState
    let action: () -> Void

    var body: some View {
        let index = min(max(0, pager.visibleIndex), max(0, pages.count - 1))
        let page = pages.indices.contains(index) ? pages[index] : nil
        Button(action: action) {
            HStack(spacing: 7) {
                SpaceIcon(space: page?.space, size: 20)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 4) {
                        Text(verbatim: page?.title ?? "Codeg")
                            .font(.headline.weight(.bold))
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    if let page, !page.isList {
                        Text(verbatim: page.server.name)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                    }
                }
            }
            .fixedSize()
            .contentTransition(.opacity)
            .animation(Theme.Motion.chrome, value: page?.key)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(page.map { String(localized: "Space: \($0.title), on \($0.server.name)") } ?? ""))
        .accessibilityHint(Text("Shows every space"))
    }
}
