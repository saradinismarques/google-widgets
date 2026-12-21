import SwiftUI

/// Keep-style checklist card used by the widget and the app preview.
struct TodoWidgetView: View {
    let list: TodoList?

    private let rowHeight: CGFloat = 21
    private let footerHeight: CGFloat = 18

    var body: some View {
        if let list {
            card(list)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text("To-do").font(.system(size: 15, weight: .bold))
                Text("Click to create a list in Google Widgets.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func card(_ list: TodoList) -> some View {
        let open = list.open
        let checked = list.checked
        return VStack(alignment: .leading, spacing: 8) {
            Text(list.displayTitle)
                .font(.system(size: 15, weight: .bold))
                .lineLimit(1)

            GeometryReader { geo in
                let hasFooter = !checked.isEmpty
                let capacity = max(Int((geo.size.height - (hasFooter ? footerHeight : 0)) / rowHeight), 0)
                let overflow = open.count > capacity
                let shown = Array(open.prefix(overflow ? max(capacity - 1, 0) : capacity))

                VStack(alignment: .leading, spacing: 0) {
                    if open.isEmpty {
                        Text(list.items.isEmpty ? "No items yet" : "All done ✓")
                            .font(.system(size: 13))
                            .opacity(0.6)
                            .frame(height: rowHeight)
                    }
                    ForEach(shown) { item in
                        HStack(spacing: 7) {
                            Image(systemName: "square")
                                .font(.system(size: 12, weight: .regular))
                                .opacity(0.55)
                            Text(item.text)
                                .font(.system(size: 13))
                                .lineLimit(1)
                        }
                        .frame(height: rowHeight)
                    }
                    if overflow {
                        Text("+ \(open.count - shown.count) more")
                            .font(.system(size: 12, weight: .medium))
                            .opacity(0.6)
                            .frame(height: rowHeight)
                    }
                    Spacer(minLength: 0)
                    if hasFooter {
                        Text("\(checked.count) checked item\(checked.count == 1 ? "" : "s")")
                            .font(.system(size: 11))
                            .opacity(0.55)
                            .frame(height: footerHeight, alignment: .bottom)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            }
        }
        .foregroundStyle(list.ink)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
