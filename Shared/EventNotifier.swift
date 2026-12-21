import Foundation
import UserNotifications

/// Schedules "starts in N minutes" reminders with macOS. Scheduled notifications are
/// delivered by the system even when the app isn't running; the app and the widget
/// both call `reschedule` so the list stays in sync with calendar changes.
enum EventNotifier {
    static let prefix = "gcalwidget.event."
    /// macOS keeps at most 64 pending notifications per app.
    static let maxPending = 50

    private static let timeFormatter: DateIntervalFormatter = {
        let f = DateIntervalFormatter()
        f.dateStyle = .none
        f.timeStyle = .short
        return f
    }()

    static func reschedule(_ events: [CalEvent], settings: WidgetSettings, now: Date = .now) async {
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        let pending = await center.pendingNotificationRequests()
            .map(\.identifier)
            .filter { $0.hasPrefix(prefix) }

        guard settings.notificationsEnabled, status == .authorized || status == .provisional else {
            center.removePendingNotificationRequests(withIdentifiers: pending)
            NSLog("GCalWidget: reminders off (enabled=\(settings.notificationsEnabled), status=\(status.rawValue))")
            return
        }

        let lead = TimeInterval(max(settings.notifyMinutesBefore, 0) * 60)
        let upcoming = events
            .filter { !$0.isAllDay && $0.start.addingTimeInterval(-lead) > now }
            .sorted { $0.start < $1.start }
            .prefix(maxPending)

        var requests: [UNNotificationRequest] = []
        var seen = Set<String>()
        for e in upcoming {
            let id = prefix + "\(e.id)|\(Int(e.start.timeIntervalSince1970))"
            guard seen.insert(id).inserted else { continue }

            let content = UNMutableNotificationContent()
            content.title = e.title
            let when = settings.notifyMinutesBefore == 0 ? "Now" : "In \(settings.notifyMinutesBefore) minutes"
            content.body = "\(when) · \(timeFormatter.string(from: e.start, to: e.end))"
            content.sound = sound(settings.notifySound)
            content.threadIdentifier = "gcalwidget"

            let fire = e.start.addingTimeInterval(-lead)
            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: fire)
            let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
            requests.append(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
        }

        // Drop reminders for events that were removed, moved or hidden.
        let wanted = Set(requests.map(\.identifier))
        center.removePendingNotificationRequests(withIdentifiers: pending.filter { !wanted.contains($0) })
        // Adding with an existing identifier replaces it (picks up title changes, no duplicates).
        for r in requests { try? await center.add(r) }
        NSLog("GCalWidget: scheduled \(requests.count) reminders")
    }

    /// System sounds in /System/Library/Sounds can be used by name.
    static func sound(_ name: String) -> UNNotificationSound? {
        switch name {
        case "none": return nil
        case "default": return .default
        default: return UNNotificationSound(named: UNNotificationSoundName("\(name).aiff"))
        }
    }

    static func nextReminder(_ events: [CalEvent], settings: WidgetSettings, now: Date = .now) -> CalEvent? {
        let lead = TimeInterval(settings.notifyMinutesBefore * 60)
        return events
            .filter { !$0.isAllDay && $0.start.addingTimeInterval(-lead) > now }
            .min { $0.start < $1.start }
    }
}
