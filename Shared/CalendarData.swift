import AppKit
import EventKit
import SwiftUI

struct CalEvent: Identifiable, Hashable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let isAllDay: Bool
    let color: Color
    /// Invite you haven't answered yet (Google draws these outlined).
    var needsResponse: Bool = false
}

struct DaySection: Identifiable {
    let date: Date          // start of the day
    let timed: [CalEvent]
    let allDay: [CalEvent]
    var id: Date { date }
    var isEmpty: Bool { timed.isEmpty && allDay.isEmpty }
}

struct CalendarSnapshot {
    let date: Date
    /// days[0] is today (only events that haven't ended yet), followed by the next days.
    let days: [DaySection]
    let hasAccess: Bool

    var today: DaySection? { days.first }
}

enum CalendarLoader {
    static let lookaheadDays = 8

    static var hasAccess: Bool {
        EKEventStore.authorizationStatus(for: .event) == .fullAccess
    }

    /// Reads events from every calendar synced to macOS (including Google accounts
    /// added under System Settings > Internet Accounts).
    static func load(at date: Date, store: EKEventStore = EKEventStore(),
                     settings: WidgetSettings = SettingsStore.load()) -> CalendarSnapshot {
        guard hasAccess else {
            return CalendarSnapshot(date: date, days: [], hasAccess: false)
        }
        let (from, to) = range(for: date)
        return snapshot(at: date, events: events(from: from, to: to, store: store, settings: settings))
    }

    /// Start of today ... start of today + lookahead.
    static func range(for date: Date) -> (Date, Date) {
        let cal = Calendar.current
        let start = cal.startOfDay(for: date)
        return (start, cal.date(byAdding: .day, value: lookaheadDays, to: start)!)
    }

    static func events(from: Date, to: Date, store: EKEventStore = EKEventStore(),
                       settings: WidgetSettings) -> [CalEvent] {
        guard hasAccess else { return [] }
        let calendars = store.calendars(for: .event)
            .filter { !settings.hiddenCalendars.contains($0.calendarIdentifier) }
        guard !calendars.isEmpty else { return [] }
        let predicate = store.predicateForEvents(withStart: from, end: to, calendars: calendars)
        return store.events(matching: predicate)
            .filter { !isDeclined($0) }
            .map { convert($0, settings: settings) }
    }

    /// Groups events into today (remaining) + following days.
    static func snapshot(at date: Date, events: [CalEvent]) -> CalendarSnapshot {
        let cal = Calendar.current
        let startToday = cal.startOfDay(for: date)
        let sorted = events.sorted { ($0.start, $0.title) < ($1.start, $1.title) }
        let days: [DaySection] = (0..<lookaheadDays).map { i in
            let dayStart = cal.date(byAdding: .day, value: i, to: startToday)!
            let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart)!
            let visibleFrom = i == 0 ? date : dayStart
            let onDay = sorted.filter { $0.start < dayEnd && $0.end > visibleFrom }
            return DaySection(date: dayStart,
                              timed: onDay.filter { !$0.isAllDay },
                              allDay: onDay.filter { $0.isAllDay })
        }
        return CalendarSnapshot(date: date, days: days, hasAccess: true)
    }

    private static func isDeclined(_ event: EKEvent) -> Bool {
        event.attendees?.first(where: { $0.isCurrentUser })?.participantStatus == .declined
    }

    private static func convert(_ e: EKEvent, settings: WidgetSettings) -> CalEvent {
        let title = (e.title?.isEmpty == false) ? e.title! : "(No title)"
        let color: Color
        if let id = e.calendar?.calendarIdentifier, let hex = settings.colors[id] {
            color = Color(hex: hex)   // user's chosen Google color, used as-is
        } else {
            color = readableColor(e.calendar?.cgColor)
        }
        return CalEvent(
            id: "\(e.eventIdentifier ?? UUID().uuidString)-\(e.startDate.timeIntervalSince1970)",
            title: title,
            start: e.startDate,
            end: e.endDate,
            isAllDay: e.isAllDay,
            color: color,
            needsResponse: e.attendees?.first(where: { $0.isCurrentUser })?.participantStatus == .pending
        )
    }

    /// The color macOS synced for this calendar, darkened if very pale so white text stays readable.
    static func readableColor(_ cg: CGColor?) -> Color {
        guard let cg, let ns = NSColor(cgColor: cg)?.usingColorSpace(.sRGB) else { return .accentBlue }
        let lum = 0.2126 * ns.redComponent + 0.7152 * ns.greenComponent + 0.0722 * ns.blueComponent
        if lum > 0.6, let darker = ns.blended(withFraction: min(0.45, lum - 0.35), of: .black) {
            return Color(nsColor: darker)
        }
        return Color(nsColor: ns)
    }
}

extension CalendarSnapshot {
    /// Used for the widget gallery preview and placeholder.
    static var sample: CalendarSnapshot {
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        let tomorrow = cal.date(byAdding: .day, value: 1, to: today)!
        func at(_ day: Date, _ h: Int, _ m: Int = 0) -> Date {
            cal.date(bySettingHour: h, minute: m, second: 0, of: day)!
        }
        func ev(_ id: String, _ t: String, _ s: Date, _ e: Date, _ c: Color) -> CalEvent {
            CalEvent(id: id, title: t, start: s, end: e, isAllDay: false, color: c)
        }
        return CalendarSnapshot(
            date: .now,
            days: [
                DaySection(date: today, timed: [
                    ev("1", "Morning Focus", at(today, 9), at(today, 10), Color(red: 0.20, green: 0.45, blue: 0.88)),
                    ev("2", "Design Review", at(today, 13), at(today, 14), Color(red: 0.93, green: 0.47, blue: 0.56)),
                ], allDay: []),
                DaySection(date: tomorrow, timed: [
                    ev("4", "Planning", at(tomorrow, 10), at(tomorrow, 11), Color(red: 0.89, green: 0.60, blue: 0.40)),
                ], allDay: [
                    CalEvent(id: "3", title: "Travel Day", start: tomorrow, end: at(tomorrow, 23, 59),
                             isAllDay: true, color: Color(red: 0.69, green: 0.45, blue: 0.97)),
                ]),
            ],
            hasAccess: true
        )
    }
}
