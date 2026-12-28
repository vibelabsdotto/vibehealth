import SwiftUI
import WidgetKit

@main
struct VibeWidgetBundle: WidgetBundle {
    var body: some Widget { VibeWidget() }
}

struct VibeEntry: TimelineEntry { let date: Date }

struct VibeProvider: TimelineProvider {
    func placeholder(in context: Context) -> VibeEntry { VibeEntry(date: .now) }
    func getSnapshot(in context: Context, completion: @escaping (VibeEntry) -> Void) { completion(VibeEntry(date: .now)) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<VibeEntry>) -> Void) {
        completion(Timeline(entries: [VibeEntry(date: .now)], policy: .never))
    }
}

struct VibeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "vibe", provider: VibeProvider()) { _ in
            Text("VibeHealth").containerBackground(.background, for: .widget)
        }
        .supportedFamilies([.systemSmall])
    }
}
