import Foundation

// MARK: - Stored credentials (in ~/Library/Application Support/GCalWidget/, mode 0600)

struct GoogleClient: Codable {
    var clientId: String
    var clientSecret: String
}

struct GoogleToken: Codable {
    var refreshToken: String
    var email: String?
}

enum GoogleFiles {
    static var dir: URL { SettingsStore.url.deletingLastPathComponent() }
    static var client: URL { dir.appendingPathComponent("google-client.json") }
    static var token: URL { dir.appendingPathComponent("google-token.json") }

    static func read<T: Decodable>(_ type: T.Type, _ url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    static func write<T: Encodable>(_ value: T, _ url: URL) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try JSONEncoder().encode(value).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    static var isConnected: Bool {
        read(GoogleToken.self, token) != nil && read(GoogleClient.self, client) != nil
    }
}

// MARK: - API models

struct GCalendar: Decodable {
    let id: String
    let summary: String?
    let summaryOverride: String?
    let backgroundColor: String?
    let colorId: String?
    let selected: Bool?
    let primary: Bool?

    var name: String { summaryOverride ?? summary ?? id }
    /// The color shown in Google Calendar's UI for this calendar.
    var displayHex: String { GoogleColors.calendarHex(backgroundColor: backgroundColor) }
}

struct GEvent: Decodable {
    struct When: Decodable {
        let date: String?
        let dateTime: String?
    }
    struct Attendee: Decodable {
        let isSelf: Bool?
        let responseStatus: String?
        enum CodingKeys: String, CodingKey { case isSelf = "self", responseStatus }
    }
    let id: String
    let iCalUID: String?
    let status: String?
    let summary: String?
    let colorId: String?
    let eventType: String?
    let start: When
    let end: When
    let attendees: [Attendee]?

    var myResponse: String? { attendees?.first(where: { $0.isSelf == true })?.responseStatus }
}

// MARK: - Colors

enum GoogleColors {
    /// Event colorId -> color shown in the Google Calendar UI.
    static let event: [String: String] = [
        "1": "#7986CB",  // Lavender
        "2": "#33B679",  // Sage
        "3": "#8E24AA",  // Grape
        "4": "#E67C73",  // Flamingo
        "5": "#F6BF26",  // Banana
        "6": "#F4511E",  // Tangerine
        "7": "#039BE5",  // Peacock
        "8": "#616161",  // Graphite
        "9": "#3F51B5",  // Blueberry
        "10": "#0B8043", // Basil
        "11": "#D50000", // Tomato
    ]

    /// The calendar API still reports the legacy palette; map it to what the UI shows.
    static let legacyCalendar: [String: String] = [
        "#ac725e": "#795548", // Cocoa
        "#d06b64": "#E67C73", // Flamingo
        "#f83a22": "#D50000", // Tomato
        "#fa573c": "#F4511E", // Tangerine
        "#ff7537": "#EF6C00", // Pumpkin
        "#ffad46": "#F09300", // Mango
        "#42d692": "#009688", // Eucalyptus
        "#16a765": "#0B8043", // Basil
        "#7bd148": "#7CB342", // Pistachio
        "#b3dc6c": "#C0CA33", // Avocado
        "#fbe983": "#E4C441", // Citron
        "#fad165": "#F6BF26", // Banana
        "#92e1c0": "#33B679", // Sage
        "#9fe1e7": "#039BE5", // Peacock
        "#9fc6e7": "#4285F4", // Cobalt
        "#4986e7": "#3F51B5", // Blueberry
        "#9a9cff": "#7986CB", // Lavender
        "#b99aff": "#B39DDB", // Wisteria
        "#c2c2c2": "#616161", // Graphite
        "#cabdbf": "#A79B8E", // Birch
        "#cca6ac": "#D81B60", // Cherry Blossom
        "#f691b2": "#AD1457", // Radicchio
        "#cd74e6": "#9E69AF", // Amethyst
        "#a47ae2": "#8E24AA", // Grape
    ]

    static func calendarHex(backgroundColor: String?) -> String {
        guard let bg = backgroundColor?.lowercased() else { return "#4285F4" }
        return legacyCalendar[bg] ?? bg
    }
}

// MARK: - API calls

enum GoogleAPI {
    static let scope = "https://www.googleapis.com/auth/calendar.readonly"
    static let tokenURL = URL(string: "https://oauth2.googleapis.com/token")!

    enum APIError: LocalizedError {
        case notConnected
        case http(Int, String)
        case badResponse

        var errorDescription: String? {
            switch self {
            case .notConnected: return "Not connected to Google."
            case .http(let code, let body): return "Google returned \(code): \(body.prefix(300))"
            case .badResponse: return "Unexpected response from Google."
            }
        }
    }

    static func postForm(_ url: URL, _ params: [String: String]) async throws -> [String: Any] {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        req.httpBody = params
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
            .joined(separator: "&")
            .data(using: .utf8)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw APIError.http(code, String(decoding: data, as: UTF8.self)) }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw APIError.badResponse }
        return json
    }

    static func accessToken() async throws -> String {
        guard let client = GoogleFiles.read(GoogleClient.self, GoogleFiles.client),
              let token = GoogleFiles.read(GoogleToken.self, GoogleFiles.token) else {
            throw APIError.notConnected
        }
        let json = try await postForm(tokenURL, [
            "client_id": client.clientId,
            "client_secret": client.clientSecret,
            "refresh_token": token.refreshToken,
            "grant_type": "refresh_token",
        ])
        guard let access = json["access_token"] as? String else { throw APIError.badResponse }
        return access
    }

    private static func get<T: Decodable>(_ url: URL, token: String) async throws -> T {
        var req = URLRequest(url: url)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw APIError.http(code, String(decoding: data, as: UTF8.self)) }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private struct Page<T: Decodable>: Decodable {
        let items: [T]?
        let nextPageToken: String?
    }

    static func calendars(token: String) async throws -> [GCalendar] {
        var all: [GCalendar] = []
        var pageToken: String?
        repeat {
            var c = URLComponents(string: "https://www.googleapis.com/calendar/v3/users/me/calendarList")!
            c.queryItems = [URLQueryItem(name: "maxResults", value: "250")]
            if let pageToken { c.queryItems?.append(URLQueryItem(name: "pageToken", value: pageToken)) }
            let page: Page<GCalendar> = try await get(c.url!, token: token)
            all += page.items ?? []
            pageToken = page.nextPageToken
        } while pageToken != nil
        return all
    }

    static func events(calendarId: String, from: Date, to: Date, token: String) async throws -> [GEvent] {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~@")
        let id = calendarId.addingPercentEncoding(withAllowedCharacters: allowed) ?? calendarId
        let iso = ISO8601DateFormatter()   // UTC "Z" timestamps (no '+' to escape)
        var all: [GEvent] = []
        var pageToken: String?
        repeat {
            var c = URLComponents(string: "https://www.googleapis.com/calendar/v3/calendars/\(id)/events")!
            c.queryItems = [
                URLQueryItem(name: "timeMin", value: iso.string(from: from)),
                URLQueryItem(name: "timeMax", value: iso.string(from: to)),
                URLQueryItem(name: "singleEvents", value: "true"),
                URLQueryItem(name: "orderBy", value: "startTime"),
                URLQueryItem(name: "maxResults", value: "250"),
            ]
            if let pageToken { c.queryItems?.append(URLQueryItem(name: "pageToken", value: pageToken)) }
            let page: Page<GEvent> = try await get(c.url!, token: token)
            all += page.items ?? []
            pageToken = page.nextPageToken
        } while pageToken != nil
        return all
    }

    /// Events for the visible calendars, with the exact colors Google shows.
    static func fetchEvents(from: Date, to: Date, settings: WidgetSettings) async throws -> [CalEvent] {
        let token = try await accessToken()
        let cals = try await calendars(token: token)
            .filter { !settings.hiddenCalendars.contains($0.id) }
            .sorted { ($0.primary == true ? 0 : 1) < ($1.primary == true ? 0 : 1) }

        let perCalendar = try await withThrowingTaskGroup(of: (Int, [GEvent]).self) { group in
            for (i, cal) in cals.enumerated() {
                group.addTask { (i, try await events(calendarId: cal.id, from: from, to: to, token: token)) }
            }
            var out = [[GEvent]](repeating: [], count: cals.count)
            for try await (i, evs) in group { out[i] = evs }
            return out
        }

        var seen = Set<String>()
        var result: [CalEvent] = []
        for (cal, evs) in zip(cals, perCalendar) {
            let calendarHex = settings.colors[cal.id] ?? cal.displayHex
            for e in evs {
                guard e.status != "cancelled",
                      e.eventType != "workingLocation",
                      e.myResponse != "declined",
                      let when = dates(e) else { continue }
                let (start, end, allDay) = when
                // Same meeting in several calendars: keep one (primary calendar first).
                let key = "\(e.iCalUID ?? e.id)|\(start.timeIntervalSince1970)"
                guard seen.insert(key).inserted else { continue }
                let hex = e.colorId.flatMap { GoogleColors.event[$0] } ?? calendarHex
                result.append(CalEvent(
                    id: "\(cal.id)/\(e.id)",
                    title: (e.summary?.isEmpty == false) ? e.summary! : "(No title)",
                    start: start,
                    end: end,
                    isAllDay: allDay,
                    color: .init(hex: hex),
                    needsResponse: e.myResponse == "needsAction"
                ))
            }
        }
        return result
    }

    private static func dates(_ e: GEvent) -> (Date, Date, Bool)? {
        if let s = e.start.dateTime, let en = e.end.dateTime,
           let sd = parseDateTime(s), let ed = parseDateTime(en) {
            return (sd, ed, false)
        }
        if let s = e.start.date, let en = e.end.date {
            let f = DateFormatter()
            f.calendar = Calendar(identifier: .gregorian)
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = .current
            f.dateFormat = "yyyy-MM-dd"
            if let sd = f.date(from: s), let ed = f.date(from: en) { return (sd, ed, true) }
        }
        return nil
    }

    private static func parseDateTime(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: s)
    }
}
