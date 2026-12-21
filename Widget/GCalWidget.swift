import EventKit
import SwiftUI
import WidgetKit

struct CalEntry: TimelineEntry {
    let date: Date
    let snapshot: CalendarSnapshot
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> CalEntry {
        CalEntry(date: .now, snapshot: .sample)
    }

    func getSnapshot(in context: Context, completion: @escaping (CalEntry) -> Void) {
        Task {
            let now = Date()
            guard let events = await loadEvents(now) else {
                completion(CalEntry(date: now, snapshot: context.isPreview ? .sample
                                    : CalendarSnapshot(date: now, days: [], hasAccess: false)))
                return
            }
            completion(CalEntry(date: now, snapshot: CalendarLoader.snapshot(at: now, events: events)))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<CalEntry>) -> Void) {
        Task {
            let now = Date()
            let cal = Calendar.current
            let refresh = TimelineReloadPolicy.after(now.addingTimeInterval(15 * 60))

            guard let events = await loadEvents(now) else {
                let entry = CalEntry(date: now, snapshot: CalendarSnapshot(date: now, days: [], hasAccess: false))
                completion(Timeline(entries: [entry], policy: refresh))
                return
            }

            // Keep the 10-minute reminders in sync with calendar changes.
            await EventNotifier.reschedule(events, settings: SettingsStore.load(), now: now)

            // Re-render when each of today's events ends, and at midnight.
            var dates: Set<Date> = [now]
            let endOfToday = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now))!
            for e in events where !e.isAllDay && e.end > now && e.end < endOfToday { dates.insert(e.end) }
            dates.insert(endOfToday)

            let entries = dates.sorted().map {
                CalEntry(date: $0, snapshot: CalendarLoader.snapshot(at: $0, events: events))
            }
            // Re-fetch every 15 minutes to pick up new / changed events.
            completion(Timeline(entries: entries, policy: refresh))
        }
    }

    /// Google Calendar (exact colors) when connected; otherwise / on failure, macOS calendars.
    private func loadEvents(_ now: Date) async -> [CalEvent]? {
        let settings = SettingsStore.load()
        let (from, to) = CalendarLoader.range(for: now)
        if GoogleFiles.isConnected,
           let events = try? await GoogleAPI.fetchEvents(from: from, to: to, settings: settings) {
            return events
        }
        guard CalendarLoader.hasAccess else { return nil }
        return CalendarLoader.events(from: from, to: to, settings: settings)
    }
}

struct WidgetRootView: View {
    @Environment(\.widgetFamily) private var family
    let entry: CalEntry

    var body: some View {
        switch family {
        case .systemMedium: MediumCalendarView(snapshot: entry.snapshot)
        default: CalendarWidgetView(snapshot: entry.snapshot)
        }
    }
}

struct GCalWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "GCalWidget", provider: Provider()) { entry in
            WidgetRootView(entry: entry)
                .containerBackground(.background, for: .widget)
                .widgetURL(URL(string: "gcalwidget://open"))
        }
        .configurationDisplayName("Google Calendar")
        .description("Today's date, the month, and your upcoming events.")
        .supportedFamilies([.systemLarge, .systemMedium])
    }
}

@main
struct GCalWidgetBundle: WidgetBundle {
    var body: some Widget {
        GCalWidget()
        TodoWidget()
    }
}
