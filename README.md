# Google Widgets

macOS desktop and Notification Center widgets for your Google Calendar, plus a simple to-do list styled after Google Keep.

## Features

### Calendar widget

- **Layout:** today's date, a month grid (weeks start on Monday) and your upcoming events.
- **Event pills:** each pill is sized by how long the event lasts.
- **What it shows:** what's left of today, then the next days that have events, up to a week ahead.
- **All-day events** (leave, OOO and so on) are shown once, not repeated every day.
- **Hidden:** events you declined.
- **Invites you haven't answered** are drawn outlined, like in Google Calendar.
- **Choose which calendars to show**, and give each one a color: pick from the Google Calendar palette or type any hex code.
- **Sizes:** large and medium.

### Reminders

- **When:** a notification at the start time or 5, 10, 15, 30 or 60 minutes before each event.
- **Sound:** pick a macOS system sound, or none.
- **Delivered by macOS**, so they arrive even when the app is closed. The widget keeps them in sync with calendar changes.

### To-do widget

- **Lists:** several lists, each with a Google Keep note color.
- **Edit in the app:** add, edit, tick off and delete items.
- **The widget** shows one list of your choice.
- **Sizes:** small, medium and large.

## How it works

The calendar widget reads events from macOS's own calendar store (EventKit). Add your Google account under **System Settings → Internet Accounts** with Calendars turned on, and the widget sees your Google Calendar. There are no Google API keys or extra sign-in.

Limitations:

- **One color per calendar.** macOS doesn't sync colors set on individual events in Google Calendar, so each event takes its calendar's color.
- **The to-do list doesn't sync** with Google Keep or any other service. Google doesn't offer a public Keep API for personal apps, so the list is stored locally in `~/Library/Application Support/GCalWidget/todos.json`.
- **Widgets aren't interactive.** Items are ticked off in the app, not in the widget.

## Requirements

- macOS 14 (Sonoma) or later
- Xcode Command Line Tools (`xcode-select --install`). The full Xcode app isn't needed.

## Build and install

```sh
git clone https://github.com/<your-username>/google-widgets.git
cd google-widgets
./build.sh
open "/Applications/Google Widgets.app"
```

`build.sh` does the following:

- compiles the app and the widget extension with `swiftc`;
- assembles the `.app` bundle and signs it ad hoc;
- copies it to `/Applications`;
- registers the widgets with macOS.

On first launch:

1. Click **Allow Access** for calendars.
2. Allow notifications if you want reminders.
3. Add the widgets: click the date and time in the menu bar → **Edit Widgets**, then search for **Google Calendar** or **To-do List**.

Tips:

- **Reminders that stay on screen:** go to **System Settings → Notifications → Google Widgets** and set the style to **Alerts**.
- **Building with Xcode instead:** you can run `xcodegen generate` with [XcodeGen](https://github.com/yonaskolb/XcodeGen) and open `GoogleWidgets.xcodeproj`.

## Project structure

| Folder | Contents |
|---|---|
| `App/` | The settings app: calendar picker, colors, reminders and the to-do editor |
| `Widget/` | The widget extension: calendar and to-do widgets, and the timeline providers |
| `Shared/` | Code used by both: event loading, layouts, settings storage and the reminder scheduler |
| `build.sh` | Builds and installs without Xcode |
| `project.yml` | XcodeGen spec, if you prefer building in Xcode |

`Shared/GoogleAPI.swift` and `App/GoogleAuth.swift` contain an optional, currently unused, direct Google Calendar API integration. It would read colors set on individual events, but it needs your own Google Cloud OAuth client.

## Notes on the ad hoc build

`build.sh` signs the app ad hoc, without an Apple developer certificate. This has a few consequences:

- **Gatekeeper:** the app runs on the Mac that built it, but Gatekeeper rejects it if it's copied to another Mac.
- **Notifications in Focus:** reminders can't break through a Focus mode.
- **Bundle IDs:** they use the `com.saramarques.*` prefix. Change it in `build.sh` and `project.yml` if you fork the project.

## Disclaimer

This is a personal project. It isn't affiliated with or endorsed by Google. Google Calendar and Google Keep are trademarks of Google LLC.
