import SwiftUI
import WidgetKit

struct TodoEntry: TimelineEntry {
    let date: Date
    let list: TodoList?
}

struct TodoProvider: TimelineProvider {
    func placeholder(in context: Context) -> TodoEntry {
        TodoEntry(date: .now, list: .sample)
    }

    func getSnapshot(in context: Context, completion: @escaping (TodoEntry) -> Void) {
        let list = TodoStore.load().widgetList
        completion(TodoEntry(date: .now, list: list ?? (context.isPreview ? .sample : nil)))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TodoEntry>) -> Void) {
        // The app reloads this widget whenever the list changes; hourly is just a safety net.
        let entry = TodoEntry(date: .now, list: TodoStore.load().widgetList)
        completion(Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(3600))))
    }
}

struct TodoWidget: Widget {
    static let kind = "TodoWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: TodoProvider()) { entry in
            TodoWidgetView(list: entry.list)
                .containerBackground(for: .widget) { KeepBackground(list: entry.list) }
                .widgetURL(URL(string: "gcalwidget://todo"))
        }
        .configurationDisplayName("To-do List")
        .description("Your to-do list, Google Keep style.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}
