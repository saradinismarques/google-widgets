import SwiftUI
import WidgetKit

@MainActor
final class TodoModel: ObservableObject {
    @Published private(set) var data = TodoStore.load()
    @Published var selectedId: UUID?
    @Published var newItem = ""
    private var reloadTask: Task<Void, Never>?

    init() {
        if data.lists.isEmpty {
            let first = TodoList(title: "To-do", colorHex: "#FFF8B8")
            data.lists = [first]
            data.widgetListId = first.id
            TodoStore.save(data)
        }
        selectedId = data.widgetList?.id ?? data.lists.first?.id
    }

    private var index: Int? { data.lists.firstIndex { $0.id == selectedId } }
    var selected: TodoList? { index.map { data.lists[$0] } }
    var isSelectedInWidget: Bool { selected?.id == data.widgetList?.id }

    // MARK: lists

    func addList() {
        let list = TodoList(title: "New list")
        data.lists.append(list)
        selectedId = list.id
        save()
    }

    func deleteSelectedList() {
        guard let i = index, data.lists.count > 1 else { return }
        let removed = data.lists.remove(at: i)
        if data.widgetListId == removed.id { data.widgetListId = data.lists.first?.id }
        selectedId = data.lists[max(i - 1, 0)].id
        save()
    }

    func showSelectedInWidget() {
        data.widgetListId = selectedId
        save()
    }

    func setTitle(_ title: String) { mutate { $0.title = title } }
    func setColor(_ hex: String) { mutate { $0.colorHex = hex } }

    // MARK: items

    func addItem() {
        let text = newItem.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        mutate { $0.items.append(TodoItem(text: text)) }
        newItem = ""
    }

    func text(_ id: UUID) -> String { selected?.items.first { $0.id == id }?.text ?? "" }
    func setText(_ id: UUID, _ text: String) { mutateItem(id) { $0.text = text } }
    func setDone(_ id: UUID, _ done: Bool) { mutateItem(id) { $0.done = done } }
    func remove(_ id: UUID) { mutate { $0.items.removeAll { $0.id == id } } }
    func deleteChecked() { mutate { $0.items.removeAll { $0.done } } }

    // MARK: storage

    private func mutate(_ change: (inout TodoList) -> Void) {
        guard let i = index else { return }
        change(&data.lists[i])
        save()
    }

    private func mutateItem(_ id: UUID, _ change: (inout TodoItem) -> Void) {
        mutate { list in
            if let j = list.items.firstIndex(where: { $0.id == id }) { change(&list.items[j]) }
        }
    }

    private func save() {
        TodoStore.save(data)
        // Debounced so typing doesn't reload the widget on every keystroke.
        reloadTask?.cancel()
        reloadTask = Task {
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            WidgetCenter.shared.reloadTimelines(ofKind: "TodoWidget")
        }
    }
}

struct TodoTab: View {
    @EnvironmentObject private var todo: TodoModel

    var body: some View {
        HStack(alignment: .top, spacing: 28) {
            VStack(alignment: .leading, spacing: 12) {
                listBar
                if let list = todo.selected {
                    TodoEditor(list: list)
                }
                Text("To add the widget: click the date/time in the menu bar → Edit Widgets → search \"To-do List\". Click the widget to come back here.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(width: 360)

            TodoWidgetView(list: todo.selected)
                .padding(16)
                .frame(width: 344, height: 344)
                .background(KeepBackground(list: todo.selected))
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
    }

    private var listBar: some View {
        HStack(spacing: 8) {
            Picker("List", selection: Binding(get: { todo.selectedId }, set: { todo.selectedId = $0 })) {
                ForEach(todo.data.lists) { list in
                    Text(list.displayTitle + (list.id == todo.data.widgetList?.id ? "  (in widget)" : ""))
                        .tag(Optional(list.id))
                }
            }
            .labelsHidden()
            Button { todo.addList() } label: { Image(systemName: "plus") }
                .help("New list")
            Button { todo.deleteSelectedList() } label: { Image(systemName: "trash") }
                .help("Delete this list")
                .disabled(todo.data.lists.count <= 1)
        }
    }
}

struct TodoEditor: View {
    @EnvironmentObject private var todo: TodoModel
    @Environment(\.colorScheme) private var scheme
    let list: TodoList

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                if todo.isSelectedInWidget {
                    Label("Shown in the widget", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green).font(.callout)
                } else {
                    Button("Show this list in the widget") { todo.showSelectedInWidget() }
                }
                Spacer()
            }

            // Keep colors
            HStack(spacing: 5) {
                ForEach(KeepColor.palette) { c in
                    Circle().fill(c.color)
                        .frame(width: 22, height: 22)
                        .overlay(Circle().strokeBorder(.black.opacity(0.18)))
                        .overlay {
                            if c.hex.caseInsensitiveCompare(list.colorHex) == .orderedSame {
                                Image(systemName: "checkmark").font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(Color(hex: "#202124"))
                            }
                        }
                        .contentShape(Circle())
                        .onTapGesture { todo.setColor(c.hex) }
                        .help(c.name)
                }
            }

            // The note
            VStack(alignment: .leading, spacing: 8) {
                TextField("Title", text: Binding(get: { list.title }, set: { todo.setTitle($0) }))
                    .textFieldStyle(.plain)
                    .font(.system(size: 16, weight: .bold))

                HStack(spacing: 8) {
                    Image(systemName: "plus").foregroundStyle(.secondary)
                    TextField("List item", text: $todo.newItem)
                        .textFieldStyle(.plain)
                        .onSubmit { todo.addItem() }
                }

                Divider()

                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(list.open) { TodoRow(item: $0) }
                        if !list.checked.isEmpty {
                            HStack {
                                Text("\(list.checked.count) checked item\(list.checked.count == 1 ? "" : "s")")
                                    .font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                Button("Delete checked") { todo.deleteChecked() }
                                    .buttonStyle(.link).font(.caption)
                            }
                            .padding(.top, 6)
                            ForEach(list.checked) { TodoRow(item: $0) }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(14)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(KeepBackground(list: list))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.black.opacity(0.08)))
            // Keep colors are light, so colored notes always use dark text.
            .environment(\.colorScheme, list.isDefaultColor ? scheme : .light)
        }
    }
}

struct TodoRow: View {
    @EnvironmentObject private var todo: TodoModel
    let item: TodoItem

    var body: some View {
        HStack(spacing: 8) {
            Toggle("", isOn: Binding(get: { item.done }, set: { todo.setDone(item.id, $0) }))
                .toggleStyle(.checkbox)
                .labelsHidden()
            TextField("", text: Binding(get: { todo.text(item.id) }, set: { todo.setText(item.id, $0) }))
                .textFieldStyle(.plain)
                .strikethrough(item.done)
                .foregroundStyle(item.done ? Color.secondary : Color.primary)
            Button { todo.remove(item.id) } label: {
                Image(systemName: "xmark").font(.system(size: 9, weight: .semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Delete item")
        }
    }
}
