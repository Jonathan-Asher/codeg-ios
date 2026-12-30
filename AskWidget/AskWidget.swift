import SwiftUI
import WidgetKit

/// The widget extension: the "Waiting for you" widget. What it shows and does
/// is in CodegiOS/Shared/AskWidget.
@main
struct AskWidgetBundle: WidgetBundle {
    var body: some Widget {
        AskWidget()
    }
}

struct AskWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: AskWidgetRefresh.kind, provider: AskProvider()) { entry in
            AskWidgetView(page: entry.page)
                .containerBackground(for: .widget) { AskWidgetGround(page: entry.page) }
        }
        .configurationDisplayName(Text(verbatim: AskText.widgetName))
        .description(Text(verbatim: AskText.widgetDescription))
        .supportedFamilies([.systemMedium])
        // The view has the design's own margins.
        .contentMarginsDisabled()
    }
}

struct AskEntry: TimelineEntry {
    let date: Date
    let page: AskPage
}

struct AskProvider: TimelineProvider {
    func placeholder(in context: Context) -> AskEntry {
        AskEntry(date: .now, page: .sample)
    }

    func getSnapshot(in context: Context, completion: @escaping (AskEntry) -> Void) {
        // The gallery shows what the widget is for, not the user's list.
        if context.isPreview {
            completion(AskEntry(date: .now, page: .sample))
            return
        }
        Task {
            completion(AskEntry(date: .now, page: await AskEngine.shared.lastPage()))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<AskEntry>) -> Void) {
        Task {
            let timeline = await AskEngine.shared.timeline()
            completion(Timeline(entries: timeline.pages.map { AskEntry(date: $0.date, page: $0.page) },
                                policy: .after(timeline.refreshAt)))
        }
    }
}

private extension AskPage {
    /// The widget gallery's picture.
    static var sample: AskPage {
        let options = [
            AskOption(id: "ship", title: String(localized: "Ship it", bundle: .codegApp), recommended: true),
            AskOption(id: "wait", title: String(localized: "Wait", bundle: .codegApp)),
        ]
        let item = AskItem(id: "sample", kind: "question",
                           text: String(localized: "All tests pass. Ship the new version?", bundle: .codegApp),
                           session: String(localized: "Release notes", bundle: .codegApp), conversationID: 1,
                           askedAt: Date(timeIntervalSinceNow: -5 * 60), requestID: "sample", options: options)
        return .ask(Ask(item: item, serverID: UUID(), position: 1, total: 2, nextID: "sample"))
    }
}
