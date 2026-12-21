import Foundation
import SwiftUI

struct TodoItem: Codable, Identifiable, Hashable {
    var id = UUID()
    var text: String
    var done = false
}

struct TodoList: Codable, Identifiable, Hashable {
    var id = UUID()
    var title: String
    var colorHex: String = KeepColor.defaultHex
    var items: [TodoItem] = []

    var open: [TodoItem] { items.filter { !$0.done } }
    var checked: [TodoItem] { items.filter { $0.done } }
    var displayTitle: String { title.trimmingCharacters(in: .whitespaces).isEmpty ? "Untitled" : title }
    var isDefaultColor: Bool { colorHex.caseInsensitiveCompare(KeepColor.defaultHex) == .orderedSame }

    /// Text color: system color on the default note, Keep's dark grey on colored notes.
    var ink: Color { isDefaultColor ? .primary : Color(hex: "#202124") }

    static var sample: TodoList {
        TodoList(title: "To-do", colorHex: "#FFF8B8", items: [
            TodoItem(text: "Reply to design review comments"),
            TodoItem(text: "Book flights for January"),
            TodoItem(text: "Prepare ISSA standup notes"),
            TodoItem(text: "Buy groceries"),
            TodoItem(text: "Send expense report", done: true),
        ])
    }
}

struct TodoData: Codable {
    var lists: [TodoList] = []
    /// The list the widget shows.
    var widgetListId: UUID?

    var widgetList: TodoList? {
        lists.first { $0.id == widgetListId } ?? lists.first
    }
}

/// Stored next to the calendar settings: ~/Library/Application Support/GCalWidget/todos.json
enum TodoStore {
    static var url: URL { SettingsStore.url.deletingLastPathComponent().appendingPathComponent("todos.json") }

    static func load() -> TodoData {
        guard let data = try? Data(contentsOf: url),
              let todos = try? JSONDecoder().decode(TodoData.self, from: data) else { return TodoData() }
        return todos
    }

    static func save(_ todos: TodoData) {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(todos).write(to: url, options: .atomic)
        } catch {
            NSLog("GoogleWidgets: failed to save to-dos: \(error)")
        }
    }
}

/// Google Keep's note colors (light theme).
struct KeepColor: Identifiable, Hashable {
    let name: String
    let hex: String
    var id: String { hex }
    var color: Color { Color(hex: hex) }

    static let defaultHex = "#FFFFFF"

    static let palette: [KeepColor] = [
        .init(name: "Default", hex: defaultHex),
        .init(name: "Coral", hex: "#FAAFA8"),
        .init(name: "Peach", hex: "#F39F76"),
        .init(name: "Sand", hex: "#FFF8B8"),
        .init(name: "Mint", hex: "#E2F6D3"),
        .init(name: "Sage", hex: "#B4DDD3"),
        .init(name: "Fog", hex: "#D4E4ED"),
        .init(name: "Storm", hex: "#AECCDC"),
        .init(name: "Dusk", hex: "#D3BFDB"),
        .init(name: "Blossom", hex: "#F6E2DD"),
        .init(name: "Clay", hex: "#E9E3D4"),
        .init(name: "Chalk", hex: "#EFEFF1"),
    ]
}

/// The note background: system background for "Default", otherwise the Keep color.
struct KeepBackground: View {
    let list: TodoList?
    var body: some View {
        if let list, !list.isDefaultColor {
            Color(hex: list.colorHex)
        } else {
            Rectangle().fill(.background)
        }
    }
}
