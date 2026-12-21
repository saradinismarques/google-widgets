import EventKit
import SwiftUI
import UserNotifications
import WidgetKit

/// Shows reminders as banners even while the app window is in front.
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        NSWorkspace.shared.open(URL(string: "https://calendar.google.com/calendar/r")!)
        completionHandler()
    }
}

@main
struct GCalWidgetApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel()
    @StateObject private var todo = TodoModel()

    var body: some Scene {
        Window("Google Widgets", id: "main") {
            ContentView()
                .environmentObject(model)
                .environmentObject(todo)
                .onOpenURL { url in
                    if url.host == "todo" {
                        // To-do widget: open the list editor.
                        model.tab = .todo
                        NSApp.activate(ignoringOtherApps: true)
                    } else {
                        // Calendar widget: open Google Calendar in the browser.
                        NSWorkspace.shared.open(URL(string: "https://calendar.google.com/calendar/r")!)
                        NSApp.hide(nil)
                    }
                }
        }
        .windowResizability(.contentSize)
    }
}

struct CalendarInfo: Identifiable {
    let id: String
    let title: String
    let account: String
    let syncedColor: Color
}

@MainActor
final class AppModel: ObservableObject {
    enum Tab: String { case calendar, todo }
    @Published var tab: Tab = .calendar

    let store = EKEventStore()
    @Published var hasAccess = CalendarLoader.hasAccess
    @Published var snapshot = CalendarLoader.load(at: .now)
    @Published var calendars: [CalendarInfo] = []       // macOS calendars
    @Published var settings = SettingsStore.load()

    // Google
    @Published var googleConnected = GoogleFiles.isConnected
    @Published var googleEmail = GoogleFiles.read(GoogleToken.self, GoogleFiles.token)?.email
    @Published var googleCalendars: [CalendarInfo] = []
    @Published var googleBusy = false
    @Published var googleError: String?
    @Published var clientId = GoogleFiles.read(GoogleClient.self, GoogleFiles.client)?.clientId ?? ""
    @Published var clientSecret = GoogleFiles.read(GoogleClient.self, GoogleFiles.client)?.clientSecret ?? ""

    // Reminders
    @Published var notificationStatus: UNAuthorizationStatus = .notDetermined
    @Published var nextReminder: CalEvent?

    private var observer: NSObjectProtocol?

    init() {
        observer = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged, object: store, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        refresh()
        Task { await setUpNotifications() }
    }

    /// Calendars shown in the picker: Google's when connected, otherwise the macOS ones.
    var listedCalendars: [CalendarInfo] { googleConnected ? googleCalendars : calendars }
    var accounts: [String] { Array(Set(listedCalendars.map(\.account))).sorted() }
    var canShowEvents: Bool { googleConnected || hasAccess }

    func requestAccess() async {
        _ = try? await store.requestFullAccessToEvents()
        refresh()
    }

    func refresh() {
        hasAccess = CalendarLoader.hasAccess
        calendars = hasAccess
            ? store.calendars(for: .event)
                .map { CalendarInfo(id: $0.calendarIdentifier,
                                    title: $0.title,
                                    account: $0.source?.title ?? "Other",
                                    syncedColor: CalendarLoader.readableColor($0.cgColor)) }
                .sorted { ($0.account, $0.title) < ($1.account, $1.title) }
            : []
        if googleConnected {
            Task { await loadGoogle() }
        } else {
            let (from, to) = CalendarLoader.range(for: .now)
            let events = CalendarLoader.events(from: from, to: to, store: store, settings: settings)
            snapshot = CalendarLoader.snapshot(at: .now, events: events)
            Task { await scheduleReminders(events) }
        }
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: Reminders

    func setUpNotifications() async {
        let center = UNUserNotificationCenter.current()
        if await center.notificationSettings().authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
        }
        notificationStatus = await center.notificationSettings().authorizationStatus
        refresh()
    }

    private func scheduleReminders(_ events: [CalEvent]) async {
        notificationStatus = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        await EventNotifier.reschedule(events, settings: settings)
        nextReminder = settings.notificationsEnabled ? EventNotifier.nextReminder(events, settings: settings) : nil
    }

    func sendTestNotification() {
        let content = UNMutableNotificationContent()
        content.title = "ISSA Standup/Team Meeting"
        content.body = "In \(settings.notifyMinutesBefore) minutes · test reminder"
        content.sound = EventNotifier.sound(settings.notifySound)
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 3, repeats: false)
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: "gcalwidget.test", content: content, trigger: trigger))
    }

    func setNotifySound(_ name: String) {
        settings.notifySound = name
        if name != "none" && name != "default" { NSSound(named: NSSound.Name(name))?.play() }
        if name == "default" { NSSound.beep() }
        commit()
    }

    func setNotificationsEnabled(_ on: Bool) {
        settings.notificationsEnabled = on
        commit()
    }

    func setNotifyMinutes(_ minutes: Int) {
        settings.notifyMinutesBefore = minutes
        commit()
    }

    // MARK: Google

    func connectGoogle() async {
        googleError = nil
        let client = GoogleClient(clientId: clientId.trimmingCharacters(in: .whitespacesAndNewlines),
                                  clientSecret: clientSecret.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !client.clientId.isEmpty, !client.clientSecret.isEmpty else {
            googleError = "Paste the Client ID and Client secret first."
            return
        }
        googleBusy = true
        defer { googleBusy = false }
        do {
            try GoogleFiles.write(client, GoogleFiles.client)
            let token = try await GoogleAuth.signIn(client: client)
            try GoogleFiles.write(token, GoogleFiles.token)
            googleEmail = token.email
            googleConnected = true
            // Start with the same calendars you have ticked in Google Calendar.
            let access = try await GoogleAPI.accessToken()
            let cals = try await GoogleAPI.calendars(token: access)
            for cal in cals where cal.selected != true { settings.hiddenCalendars.insert(cal.id) }
            SettingsStore.save(settings)
            refresh()
        } catch {
            googleError = error.localizedDescription
        }
    }

    func disconnectGoogle() {
        try? FileManager.default.removeItem(at: GoogleFiles.token)
        googleConnected = false
        googleEmail = nil
        googleCalendars = []
        refresh()
    }

    private func loadGoogle() async {
        do {
            let access = try await GoogleAPI.accessToken()
            let cals = try await GoogleAPI.calendars(token: access)
            let account = googleEmail ?? "Google"
            googleCalendars = cals
                .map { CalendarInfo(id: $0.id, title: $0.name, account: account,
                                    syncedColor: Color(hex: $0.displayHex)) }
                .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
            let (from, to) = CalendarLoader.range(for: .now)
            let events = try await GoogleAPI.fetchEvents(from: from, to: to, settings: settings)
            snapshot = CalendarLoader.snapshot(at: .now, events: events)
            await scheduleReminders(events)
            googleError = nil
        } catch {
            googleError = error.localizedDescription
        }
    }

    // MARK: settings

    func isVisible(_ id: String) -> Bool { !settings.hiddenCalendars.contains(id) }

    func setVisible(_ id: String, _ visible: Bool) {
        if visible { settings.hiddenCalendars.remove(id) } else { settings.hiddenCalendars.insert(id) }
        commit()
    }

    func color(for cal: CalendarInfo) -> Color {
        settings.colors[cal.id].map(Color.init(hex:)) ?? cal.syncedColor
    }

    func setColor(_ id: String, hex: String?) {
        settings.colors[id] = hex
        commit()
    }

    private func commit() {
        SettingsStore.save(settings)
        refresh()
    }
}

struct ContentView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Google Widgets").font(.title2.bold())
                Spacer()
                Picker("", selection: $model.tab) {
                    Text("Calendar").tag(AppModel.Tab.calendar)
                    Text("To-do").tag(AppModel.Tab.todo)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 200)
            }
            switch model.tab {
            case .calendar: CalendarTab()
            case .todo: TodoTab()
            }
        }
        .padding(28)
        .frame(width: 790, height: 640, alignment: .top)
        .background(Color(red: 0.55, green: 0.62, blue: 0.95).opacity(0.5))
    }
}

struct CalendarTab: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HStack(alignment: .top, spacing: 28) {
            VStack(alignment: .leading, spacing: 14) {
                if model.canShowEvents {
                    CalendarPicker()
                } else {
                    SetupSteps()
                }
            }
            .frame(width: 360)

            CalendarWidgetView(snapshot: model.canShowEvents ? model.snapshot : .sample)
                .padding(16)
                .frame(width: 344, height: 344)
                .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(.background))
        }
    }
}

struct GoogleSection: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.googleConnected {
                HStack {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text("Google: \(model.googleEmail ?? "connected")").lineLimit(1)
                    Spacer()
                    Button("Disconnect") { model.disconnectGoogle() }
                }
                Text("Events and colors come straight from Google Calendar.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Connect Google for exact event colors").font(.headline)
                TextField("Client ID", text: $model.clientId)
                    .textFieldStyle(.roundedBorder)
                SecureField("Client secret", text: $model.clientSecret)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    Button(model.googleBusy ? "Waiting for browser…" : "Connect Google") {
                        Task { await model.connectGoogle() }
                    }
                    .disabled(model.googleBusy)
                    Spacer()
                    Link("Google Cloud Console", destination: URL(string: "https://console.cloud.google.com/apis/credentials")!)
                        .font(.caption)
                }
            }
            if let err = model.googleError {
                Text(err).font(.caption).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(.background.opacity(0.7)))
    }
}

struct CalendarPicker: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(model.googleConnected
                 ? "Choose calendars. Events keep their own Google colors; the dot sets the calendar's default."
                 : "Choose which calendars appear in the widget and their colors.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(model.accounts, id: \.self) { account in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(account).font(.headline)
                            ForEach(model.listedCalendars.filter { $0.account == account }) { cal in
                                CalendarRow(cal: cal)
                            }
                        }
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(RoundedRectangle(cornerRadius: 10).fill(.background.opacity(0.7)))

            ReminderSettings()

            HStack {
                Spacer()
                Button("Refresh widget") { model.refresh() }
            }
            Text("To add the widget: click the date/time in the menu bar → Edit Widgets → search \"Google Calendar\".")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct ReminderSettings: View {
    @EnvironmentObject private var model: AppModel
    private let choices = [0, 5, 10, 15, 30, 60]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Toggle("Remind me", isOn: Binding(get: { model.settings.notificationsEnabled },
                                                  set: { model.setNotificationsEnabled($0) }))
                    .toggleStyle(.checkbox)
                Picker("", selection: Binding(get: { model.settings.notifyMinutesBefore },
                                              set: { model.setNotifyMinutes($0) })) {
                    ForEach(choices, id: \.self) { m in
                        Text(m == 0 ? "at start time" : "\(m) min before").tag(m)
                    }
                }
                .labelsHidden()
                .frame(width: 130)
                .disabled(!model.settings.notificationsEnabled)
                Picker("", selection: Binding(get: { model.settings.notifySound },
                                              set: { model.setNotifySound($0) })) {
                    Text("No sound").tag("none")
                    Text("Default sound").tag("default")
                    Divider()
                    ForEach(ReminderSound.systemSounds, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden()
                .frame(width: 120)
                .disabled(!model.settings.notificationsEnabled)
                .help("Reminder sound (plays a preview when you pick one)")
                Spacer()
                Button("Send test") { model.sendTestNotification() }
                    .controlSize(.small)
            }
            if model.notificationStatus == .denied {
                HStack(spacing: 6) {
                    Text("Notifications are turned off for Google Widgets.")
                        .font(.caption).foregroundStyle(.red)
                    Button("Open Settings") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
                    }
                    .controlSize(.small)
                }
            } else if model.settings.notificationsEnabled, let next = model.nextReminder {
                Text("Next: \(next.title) at \(next.start.formatted(date: .omitted, time: .shortened))")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
}

struct CalendarRow: View {
    @EnvironmentObject private var model: AppModel
    let cal: CalendarInfo
    @StateObject private var popover = Flag()

    var body: some View {
        HStack(spacing: 8) {
            Toggle(isOn: Binding(get: { model.isVisible(cal.id) },
                                 set: { model.setVisible(cal.id, $0) })) {
                Text(cal.title).lineLimit(1)
            }
            .toggleStyle(.checkbox)

            Spacer(minLength: 8)

            if let hex = model.settings.colors[cal.id] {
                Text(hex).font(.system(size: 11).monospaced()).foregroundStyle(.secondary)
            }
            Button { popover.on.toggle() } label: {
                Circle().fill(model.color(for: cal))
                    .frame(width: 16, height: 16)
                    .overlay(Circle().strokeBorder(.black.opacity(0.15)))
            }
            .buttonStyle(.plain)
            .help("Change color")
            .popover(isPresented: $popover.on, arrowEdge: .trailing) {
                ColorGrid(selectedHex: model.settings.colors[cal.id], synced: cal.syncedColor) { hex in
                    model.setColor(cal.id, hex: hex)
                    popover.on = false
                }
            }
        }
        .opacity(model.isVisible(cal.id) ? 1 : 0.55)
    }
}

struct ColorGrid: View {
    let selectedHex: String?
    let synced: Color
    let onPick: (String?) -> Void
    @StateObject private var hovered = HoverName()
    @StateObject private var input: HexInput

    init(selectedHex: String?, synced: Color, onPick: @escaping (String?) -> Void) {
        self.selectedHex = selectedHex
        self.synced = synced
        self.onPick = onPick
        _input = StateObject(wrappedValue: HexInput(selectedHex ?? ""))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Exact hex code
            HStack(spacing: 6) {
                Circle().fill(input.normalized.map(Color.init(hex:)) ?? .clear)
                    .overlay(Circle().strokeBorder(.secondary.opacity(0.4)))
                    .frame(width: 22, height: 22)
                TextField("#3F51B5", text: $input.text)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12).monospaced())
                    .frame(width: 100)
                    .onSubmit(apply)
                Button("Apply", action: apply)
                    .disabled(input.normalized == nil)
            }

            Divider()

            LazyVGrid(columns: Array(repeating: GridItem(.fixed(22), spacing: 8), count: 7), spacing: 8) {
                ForEach(GoogleColor.palette) { c in
                    swatch(c.color, selected: selectedHex.map { GoogleColor.named(hex: $0) == c } ?? false)
                        .onTapGesture { onPick(c.hex) }
                        .onHover { hovered.name = $0 ? "\(c.name)  \(c.hex)" : nil }
                        .help("\(c.name) \(c.hex)")
                }
            }
            HStack(spacing: 6) {
                swatch(synced, selected: selectedHex == nil).onTapGesture { onPick(nil) }
                Text(hovered.name ?? "Default (synced from Google)")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(12)
    }

    private func apply() {
        if let hex = input.normalized { onPick(hex) }
    }

    private func swatch(_ color: Color, selected: Bool) -> some View {
        Circle().fill(color)
            .frame(width: 22, height: 22)
            .overlay {
                if selected {
                    Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                }
            }
            .contentShape(Circle())
    }
}

/// Text field state for a hex color; `normalized` is "#RRGGBB" when valid.
final class HexInput: ObservableObject {
    @Published var text: String
    init(_ text: String) { self.text = text }

    var normalized: String? {
        var s = text.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, s.allSatisfy(\.isHexDigit) else { return nil }
        return "#" + s.uppercased()
    }
}

struct SetupSteps: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            step(1, "Add your Google account to macOS",
                 "System Settings → Internet Accounts → Google, and turn on Calendars.") {
                Button("Open Internet Accounts") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Internet-Accounts-Settings.extension")!)
                }
            }
            step(2, "Allow calendar access", "Needed so the widget can read events.") {
                Button("Allow Access") { Task { await model.requestAccess() } }
            }
            step(3, "Add the widget",
                 "Click the date/time in the menu bar → Edit Widgets → search \"Google Calendar\" and drag it into the sidebar.") {
                EmptyView()
            }
        }
    }

    private func step<A: View>(_ n: Int, _ title: String, _ detail: String,
                               @ViewBuilder action: () -> A) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(n). \(title)").font(.headline)
            Text(detail).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            action()
        }
    }
}

/// Small observable holders (used instead of @State, which needs Xcode's macro plugins on this SDK).
final class Flag: ObservableObject { @Published var on = false }
final class HoverName: ObservableObject { @Published var name: String? }
