import SwiftUI
import WidgetKit

struct QuickRideEntry: TimelineEntry {
    let date: Date
    let recents: [SharedStore.RecentDestination]
}

struct QuickRideProvider: TimelineProvider {
    func placeholder(in context: Context) -> QuickRideEntry {
        QuickRideEntry(date: .now, recents: [.init(id: "blr-koramangala", name: "Koramangala"), .init(id: "blr-whitefield", name: "Whitefield")])
    }

    func getSnapshot(in context: Context, completion: @escaping (QuickRideEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : QuickRideEntry(date: .now, recents: SharedStore.recentDestinations()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<QuickRideEntry>) -> Void) {
        let entry = QuickRideEntry(date: .now, recents: SharedStore.recentDestinations())
        completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(3_600))))
    }
}

/// Home Screen widget: quick "Book a ride" action and recent destinations (deep links into the app).
struct QuickRideWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "QuickRideWidget", provider: QuickRideProvider()) { entry in
            QuickRideWidgetView(entry: entry)
                .containerBackground(for: .widget) { WidgetColors.midnight }
        }
        .configurationDisplayName("Quick ride")
        .description("Book a ride or jump to a recent destination.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct QuickRideWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: QuickRideEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "point.topleft.down.to.point.bottomright.curvepath.fill").foregroundStyle(WidgetColors.cyan)
                Text("RideSync").font(.headline).foregroundStyle(.white)
            }
            Link(destination: URL(string: "ridesync://book")!) {
                Label("Where to?", systemImage: "magnifyingglass")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(WidgetColors.primary, in: RoundedRectangle(cornerRadius: 10))
                    .foregroundStyle(.white)
            }
            if entry.recents.isEmpty {
                Text("Recent destinations appear here").font(.caption2).foregroundStyle(.white.opacity(0.6))
            } else {
                ForEach(entry.recents.prefix(family == .systemSmall ? 1 : 3)) { recent in
                    Link(destination: URL(string: "ridesync://book?place=\(recent.id)")!) {
                        Label(recent.name, systemImage: "clock.arrow.circlepath").font(.caption).lineLimit(1).foregroundStyle(.white.opacity(0.85))
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }
}
