import Foundation
import SwiftUI

/// User preferences shared between the app (writes) and the widget (reads).
struct WidgetSettings: Codable, Equatable {
    /// calendarIdentifier values the user unticked.
    var hiddenCalendars: Set<String> = []
    /// calendarIdentifier -> hex color ("#039BE5").
    var colors: [String: String] = [:]
    /// Reminder before timed events.
    var notificationsEnabled: Bool = true
    var notifyMinutesBefore: Int = 10
    /// "default", "none", or a macOS system sound name such as "Glass".
    var notifySound: String = "default"
}

extension WidgetSettings {
    /// Tolerates settings files written by older versions (missing keys keep their defaults).
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hiddenCalendars = try c.decodeIfPresent(Set<String>.self, forKey: .hiddenCalendars) ?? []
        colors = try c.decodeIfPresent([String: String].self, forKey: .colors) ?? [:]
        notificationsEnabled = try c.decodeIfPresent(Bool.self, forKey: .notificationsEnabled) ?? true
        notifyMinutesBefore = try c.decodeIfPresent(Int.self, forKey: .notifyMinutesBefore) ?? 10
        notifySound = try c.decodeIfPresent(String.self, forKey: .notifySound) ?? "default"
    }
}

enum SettingsStore {
    /// ~/Library/Application Support/GCalWidget/settings.json (real home, not the sandbox container).
    static var url: URL {
        let home = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) } ?? NSHomeDirectory()
        return URL(fileURLWithPath: home)
            .appendingPathComponent("Library/Application Support/GCalWidget", isDirectory: true)
            .appendingPathComponent("settings.json")
    }

    static func load() -> WidgetSettings {
        guard let data = try? Data(contentsOf: url),
              let settings = try? JSONDecoder().decode(WidgetSettings.self, from: data) else {
            return WidgetSettings()
        }
        return settings
    }

    static func save(_ settings: WidgetSettings) {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(settings).write(to: url, options: .atomic)
        } catch {
            NSLog("GCalWidget: failed to save settings: \(error)")
        }
    }
}

/// Google Calendar's color palette.
struct GoogleColor: Identifiable, Hashable {
    let name: String
    let hex: String
    var id: String { hex }
    var color: Color { Color(hex: hex) }

    static let palette: [GoogleColor] = [
        .init(name: "Tomato", hex: "#D50000"),
        .init(name: "Flamingo", hex: "#E67C73"),
        .init(name: "Tangerine", hex: "#F4511E"),
        .init(name: "Banana", hex: "#F6BF26"),
        .init(name: "Sage", hex: "#33B679"),
        .init(name: "Basil", hex: "#0B8043"),
        .init(name: "Peacock", hex: "#039BE5"),
        .init(name: "Blueberry", hex: "#3F51B5"),
        .init(name: "Lavender", hex: "#7986CB"),
        .init(name: "Grape", hex: "#8E24AA"),
        .init(name: "Graphite", hex: "#616161"),
        .init(name: "Cherry Blossom", hex: "#D81B60"),
        .init(name: "Pumpkin", hex: "#EF6C00"),
        .init(name: "Citron", hex: "#E4C441"),
        .init(name: "Pistachio", hex: "#7CB342"),
        .init(name: "Eucalyptus", hex: "#009688"),
        .init(name: "Cobalt", hex: "#4285F4"),
        .init(name: "Wisteria", hex: "#B39DDB"),
        .init(name: "Amethyst", hex: "#9E69AF"),
        .init(name: "Cocoa", hex: "#795548"),
        .init(name: "Birch", hex: "#A79B8E"),
    ]

    static func named(hex: String) -> GoogleColor? {
        palette.first { $0.hex.caseInsensitiveCompare(hex) == .orderedSame }
    }
}

extension Color {
    init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        let v = UInt64(s, radix: 16) ?? 0x4285F4
        self.init(.sRGB,
                  red: Double((v >> 16) & 0xFF) / 255,
                  green: Double((v >> 8) & 0xFF) / 255,
                  blue: Double(v & 0xFF) / 255)
    }
}

enum ReminderSound {
    static let systemSounds = ["Basso", "Blow", "Bottle", "Frog", "Funk", "Glass", "Hero", "Morse",
                               "Ping", "Pop", "Purr", "Sosumi", "Submarine", "Tink"]
}
