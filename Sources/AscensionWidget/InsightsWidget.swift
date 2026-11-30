import AscensionWidgetUI
import SwiftUI
import WidgetKit

/// Desktop widget: reads the snapshot the app writes to ~/Library/Application Support/Ascension/Widget.
struct InsightsEntry: TimelineEntry {
    let date: Date
    let snapshot: InsightsSnapshot
    let hasData: Bool
}

struct InsightsProvider: TimelineProvider {
    private var dataFolder: String {
        (Bundle.main.object(forInfoDictionaryKey: "AscensionDataFolder") as? String) ?? "Ascension"
    }

    func placeholder(in context: Context) -> InsightsEntry {
        InsightsEntry(date: Date(), snapshot: .sample, hasData: true)
    }

    func getSnapshot(in context: Context, completion: @escaping (InsightsEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : current())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<InsightsEntry>) -> Void) {
        let entry = current()
        // The app reloads the widget whenever something changes; this is only a fallback.
        var next = Date().addingTimeInterval(15 * 60)
        if let end = entry.snapshot.live?.endsAt, end > Date() { next = min(next, end.addingTimeInterval(2)) }
        completion(Timeline(entries: [entry], policy: .after(next)))
    }

    private func current() -> InsightsEntry {
        let snap = InsightsSnapshot.load(dataFolder: dataFolder)
        return InsightsEntry(date: Date(), snapshot: snap ?? .empty, hasData: snap != nil)
    }
}

struct InsightsWidgetEntryView: View {
    let entry: InsightsEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        InsightsWidgetView(snapshot: entry.snapshot, size: size, hasData: entry.hasData)
            .containerBackground(for: .widget) { OceanWidgetBackground() }
    }

    private var size: InsightsWidgetSize {
        switch family {
        case .systemSmall: .small
        case .systemLarge, .systemExtraLarge: .large
        default: .medium
        }
    }
}

struct InsightsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "AscensionInsights", provider: InsightsProvider()) { entry in
            InsightsWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("Ascension")
        .description("Today's focus, your week and what's working.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

@main
struct AscensionWidgets: WidgetBundle {
    var body: some Widget { InsightsWidget() }
}
