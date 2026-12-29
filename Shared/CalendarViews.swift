import SwiftUI

// MARK: - Metrics (taken from the reference design)

enum Metrics {
    static let gridCell: CGFloat = 25        // column width
    static let gridRow: CGFloat = 18.2       // row height
    static let gridColSpacing: CGFloat = 2
    static var gridWidth: CGFloat { gridCell * 7 + gridColSpacing * 6 }
    static var gridHeight: CGFloat { gridRow * 7 }   // weekday header + 6 weeks
    static let headerToEvents: CGFloat = 8
    static let eventSpacing: CGFloat = 4
}

// MARK: - Large widget

struct CalendarWidgetView: View {
    let snapshot: CalendarSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.headerToEvents) {
            HStack(alignment: .top, spacing: 6) {
                DateHeader(date: snapshot.date, bigSize: 70)
                    .frame(maxWidth: .infinity)
                    .frame(height: Metrics.gridHeight)
                MonthGrid(date: snapshot.date)
            }
            EventList(snapshot: snapshot)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

// MARK: - Medium widget (date + events, no month grid)

struct MediumCalendarView: View {
    let snapshot: CalendarSnapshot

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            DateHeader(date: snapshot.date, bigSize: 56)
                .frame(width: 96)
                .frame(maxHeight: .infinity)
            EventList(snapshot: snapshot)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

// MARK: - Date header

struct DateHeader: View {
    let date: Date
    var bigSize: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(date.formatted(.dateTime.month(.wide)))
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.primary)
            Text(date.formatted(.dateTime.weekday(.wide)).uppercased())
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(Color.accentBlue)
                .frame(maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 0)
            Text(date.formatted(.dateTime.day()))
                .font(.system(size: bigSize, weight: .regular))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .frame(maxWidth: .infinity, alignment: .leading)
                // Sit the number's baseline on the grid's last row.
                .padding(.bottom, -bigSize * 0.12)
        }
    }
}

// MARK: - Month grid

struct MonthGrid: View {
    let date: Date
    /// Weeks start on Monday (the widget process doesn't always pick up the Mac's region setting).
    private let cal: Calendar = {
        var c = Calendar.current
        c.firstWeekday = 2
        return c
    }()

    var body: some View {
        let days = gridDays()
        let symbols = weekdaySymbols()
        let month = cal.component(.month, from: date)

        Grid(horizontalSpacing: Metrics.gridColSpacing, verticalSpacing: 0) {
            GridRow {
                ForEach(0..<7, id: \.self) { i in
                    Text(symbols[i])
                        .font(.system(size: 11, weight: .medium))
                        .frame(width: Metrics.gridCell, height: Metrics.gridRow)
                }
            }
            ForEach(0..<6, id: \.self) { row in
                GridRow {
                    ForEach(0..<7, id: \.self) { col in
                        let day = days[row * 7 + col]
                        dayCell(day,
                                inMonth: cal.component(.month, from: day) == month,
                                isToday: cal.isDate(day, inSameDayAs: date))
                    }
                }
            }
        }
        .frame(width: Metrics.gridWidth, height: Metrics.gridHeight)
    }

    @ViewBuilder
    private func dayCell(_ day: Date, inMonth: Bool, isToday: Bool) -> some View {
        let text = Text("\(cal.component(.day, from: day))")
            .font(.system(size: 11.5, weight: .medium))
            .frame(width: Metrics.gridCell, height: Metrics.gridRow)
        if isToday {
            text.foregroundStyle(.white)
                .background(Circle().fill(Color.accentBlue).frame(width: 20, height: 20))
        } else {
            text.foregroundStyle(inMonth ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
        }
    }

    private func weekdaySymbols() -> [String] {
        let s = cal.veryShortStandaloneWeekdaySymbols
        let first = cal.firstWeekday - 1
        return Array(s[first...] + s[..<first])
    }

    /// 6 weeks (42 days) starting at the beginning of the week containing the 1st.
    private func gridDays() -> [Date] {
        let firstOfMonth = cal.date(from: cal.dateComponents([.year, .month], from: date))!
        let offset = (cal.component(.weekday, from: firstOfMonth) - cal.firstWeekday + 7) % 7
        let start = cal.date(byAdding: .day, value: -offset, to: firstOfMonth)!
        return (0..<42).map { cal.date(byAdding: .day, value: $0, to: start)! }
    }
}

// MARK: - Event list

private enum Row: Identifiable {
    case header(String)
    case note(String)
    case event(CalEvent)

    var id: String {
        switch self {
        case .header(let s): return "h-\(s)"
        case .note(let s): return "n-\(s)"
        case .event(let e): return "e-\(e.id)"
        }
    }

    var height: CGFloat {
        switch self {
        case .header: return 18
        case .note: return 15
        case .event(let e): return EventPill.height(for: e)
        }
    }
}

struct EventList: View {
    let snapshot: CalendarSnapshot

    var body: some View {
        if !snapshot.hasAccess {
            Text("Open the Google Widgets app to allow calendar access.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            GeometryReader { geo in
                let rows = layout(maxHeight: geo.size.height)
                let extra = stretch(rows, maxHeight: geo.size.height)
                VStack(alignment: .leading, spacing: Metrics.eventSpacing) {
                    ForEach(rows) { row in
                        switch row {
                        case .header(let title):
                            Text(title)
                                .font(.system(size: 11, weight: .bold))
                                .frame(height: row.height, alignment: .bottom)
                        case .note(let text):
                            Text(text)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .frame(height: row.height)
                        case .event(let e):
                            EventPill(event: e, extra: extra)
                        }
                    }
                }
                .frame(width: geo.size.width, alignment: .topLeading)
            }
        }
    }

    /// Leftover space is shared between the events (up to 10pt each) so there's
    /// no big empty gap at the bottom.
    private func stretch(_ rows: [Row], maxHeight: CGFloat) -> CGFloat {
        let used = rows.reduce(0) { $0 + $1.height } + CGFloat(max(rows.count - 1, 0)) * Metrics.eventSpacing
        let events = rows.filter { if case .event = $0 { return true } else { return false } }.count
        guard events > 0, maxHeight > used else { return 0 }
        return min((maxHeight - used) / CGFloat(events), 10).rounded(.down)
    }

    /// Fills the available height: the rest of today, then the next days that have
    /// events. All-day items that repeat across days (leave, OOO…) are listed once.
    private func layout(maxHeight: CGFloat) -> [Row] {
        var rows: [Row] = []
        var used: CGFloat = 0
        func cost(_ row: Row) -> CGFloat { row.height + (rows.isEmpty ? 0 : Metrics.eventSpacing) }
        @discardableResult
        func add(_ row: Row) -> Bool {
            let c = cost(row)
            guard used + c <= maxHeight + 0.5 else { return false }
            rows.append(row)
            used += c
            return true
        }

        var seenAllDay = Set<String>()
        for (i, day) in snapshot.days.enumerated() {
            let allDay = day.allDay.filter { !seenAllDay.contains($0.title) }
            seenAllDay.formUnion(allDay.map(\.title))

            if i == 0 {
                for e in allDay where !add(.event(e)) { return rows }
                if day.timed.isEmpty { add(.note("No more events today")) }
                for e in day.timed where !add(.event(e)) { return rows }
                continue
            }
            if day.timed.isEmpty && (i > 1 || allDay.isEmpty) { continue }
            // Only start a new day if its header and first event fit.
            guard let first = (allDay + day.timed).first,
                  used + cost(.header("")) + Row.event(first).height + Metrics.eventSpacing <= maxHeight + 0.5
            else { break }
            add(.header(label(for: day.date, index: i)))
            for e in allDay + day.timed where !add(.event(e)) { return rows }
        }
        return rows
    }

    private func label(for date: Date, index: Int) -> String {
        if index == 1 { return "TOMORROW" }
        return date.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)).uppercased()
    }
}

// MARK: - Event pill

struct EventPill: View {
    let event: CalEvent
    /// Extra height added to fill leftover space in the widget.
    var extra: CGFloat = 0

    /// Height grows with duration: 30 min = one line, 1 h = two lines, longer = taller.
    static func height(for e: CalEvent) -> CGFloat {
        if e.isAllDay { return 22 }
        let hours = e.end.timeIntervalSince(e.start) / 3600
        return min(max(22 + 16 * hours, 24), 64)
    }

    private static let formatter: DateIntervalFormatter = {
        let f = DateIntervalFormatter()
        f.dateStyle = .none
        f.timeStyle = .short
        return f
    }()

    private var height: CGFloat { Self.height(for: event) + extra }
    private var singleLine: Bool { event.isAllDay || Self.height(for: event) < 34 }
    private var time: String { Self.formatter.string(from: event.start, to: event.end) }

    var body: some View {
        Group {
            if event.isAllDay {
                title
            } else if singleLine {
                HStack(spacing: 6) {
                    title
                    Spacer(minLength: 4)
                    timeText.fixedSize()
                }
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    title
                    timeText
                }
                .padding(.top, 5 + extra / 3)
            }
        }
        .foregroundStyle(event.needsResponse ? event.color : .white)
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, alignment: singleLine ? .leading : .topLeading)
        .frame(height: height, alignment: singleLine ? .leading : .topLeading)
        .background {
            let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
            if event.needsResponse {
                // Google's style for invites you haven't answered: outlined.
                shape.fill(.background).overlay(shape.strokeBorder(event.color, lineWidth: 1.5))
            } else {
                shape.fill(event.color)
            }
        }
    }

    private var title: some View {
        Text(event.title)
            .font(.system(size: 11.5, weight: .semibold))
            .lineLimit(1)
    }

    private var timeText: some View {
        Text(time)
            .font(.system(size: 10, weight: .regular))
            .monospacedDigit()
            .lineLimit(1)
            .opacity(0.95)
    }
}

extension Color {
    static let accentBlue = Color(red: 0.20, green: 0.45, blue: 0.88)
}
