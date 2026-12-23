import Foundation

public struct SportsTeam: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var league: String?
    public var sport: String?
    public var badgeURL: URL?
    public var country: String?

    public init(id: String, name: String, league: String? = nil, sport: String? = nil, badgeURL: URL? = nil, country: String? = nil) {
        self.id = id
        self.name = name
        self.league = league
        self.sport = sport
        self.badgeURL = badgeURL
        self.country = country
    }
}

public struct SportsEvent: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var homeTeam: String?
    public var awayTeam: String?
    public var league: String?
    public var venue: String?
    public var date: Date?
    public var homeScore: Int?
    public var awayScore: Int?
    public var thumbnailURL: URL?

    public var isFinished: Bool { homeScore != nil && awayScore != nil }

    /// Kicked off within the last two and a half hours and no score in yet. The service doesn't say when a game is being
    /// played, and that covers a football match with extra time or most of a basketball game.
    public func isUnderWay(now: Date = Date()) -> Bool {
        guard let date, !isFinished else { return false }
        return date <= now && now < date.addingTimeInterval(2.5 * 3600)
    }

    /// Every followed team's games as one list: what is on or still to come, soonest first, then results, latest first.
    /// Two followed teams playing each other is one game, and once a score is in it is a result, whichever list it came from.
    public static func board(upcoming: [SportsEvent], results: [SportsEvent]) -> [SportsEvent] {
        var games: [String: SportsEvent] = [:]
        for game in upcoming + results where games[game.id]?.isFinished != true { games[game.id] = game }
        func order(_ game: SportsEvent) -> Date { game.date ?? .distantFuture }
        let coming = games.values.filter { !$0.isFinished }.sorted { (order($0), $0.id) < (order($1), $1.id) }
        let over = games.values.filter(\.isFinished).sorted { (order($1), $0.id) < (order($0), $1.id) }
        return coming + over
    }

    /// "Today", "Tomorrow", "Yesterday", else "Sun, Dec 20": the day as someone would say it.
    public func dayName(now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> String? {
        guard let date else { return nil }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day
        switch days {
        case 0: return "Today"
        case 1: return "Tomorrow"
        case -1: return "Yesterday"
        default:
            var style = Date.FormatStyle.dateTime.weekday(.abbreviated).month(.abbreviated).day()
            style.calendar = calendar
            style.timeZone = calendar.timeZone
            return date.formatted(style.locale(locale))
        }
    }
}

/// TheSportsDB: team search and fixtures for the Library → Sports page.
public struct SportsClient: Sendable {
    let apiKey: String
    let http: HTTPClient

    public init(apiKey: String = "123", http: HTTPClient = HTTPClient()) {
        self.apiKey = apiKey
        self.http = http
    }

    var base: String { "https://www.thesportsdb.com/api/v1/json/\(apiKey)" }

    public func searchTeams(_ name: String) async throws -> [SportsTeam] {
        func teams(_ name: String) async throws -> [SportsTeam] {
            let json = try await http.json(JSONValue.self, HTTPRequest(.get, base + "/searchteams.php", query: ["t": name]))
            return (json["teams"]?.array ?? []).compactMap(Self.team)
        }
        // A country's cricket side is kept under a name of its own: "India" finds only the football team, and "India Cricket"
        // the one most people looking for India want.
        guard !name.localizedCaseInsensitiveContains("cricket") else { return try await teams(name) }
        async let cricket = try? teams(name + " Cricket")
        let named = try await teams(name)
        var seen = Set(named.map(\.id))
        return named + (await cricket ?? []).filter { seen.insert($0.id).inserted }
    }

    public func nextEvents(teamID: String) async throws -> [SportsEvent] {
        let json = try await http.json(JSONValue.self, HTTPRequest(.get, base + "/eventsnext.php", query: ["id": teamID]))
        return (json["events"]?.array ?? []).compactMap(Self.event)
    }

    public func lastEvents(teamID: String) async throws -> [SportsEvent] {
        let json = try await http.json(JSONValue.self, HTTPRequest(.get, base + "/eventslast.php", query: ["id": teamID]))
        return (json["results"]?.array ?? []).compactMap(Self.event)
    }

    static func team(_ t: JSONValue) -> SportsTeam? {
        guard let id = t["idTeam"]?.string, let name = t["strTeam"]?.string else { return nil }
        return SportsTeam(id: id, name: name, league: t["strLeague"]?.string, sport: t["strSport"]?.string,
                          badgeURL: (t["strBadge"] ?? t["strTeamBadge"])?.string.flatMap(URL.init(string:)), country: t["strCountry"]?.string)
    }

    static func event(_ e: JSONValue) -> SportsEvent? {
        guard let id = e["idEvent"]?.string else { return nil }
        let date = e["strTimestamp"]?.string.flatMap { FlowDate.parse($0.hasSuffix("Z") || $0.contains("+") ? $0 : $0 + "Z") }
            ?? e["dateEvent"]?.string.flatMap { d in FlowDate.parse("\(d)T\(e["strTime"]?.string ?? "00:00:00")Z") }
        return SportsEvent(id: id, title: e["strEvent"]?.string ?? "", homeTeam: e["strHomeTeam"]?.string, awayTeam: e["strAwayTeam"]?.string,
                           league: e["strLeague"]?.string, venue: e["strVenue"]?.string, date: date,
                           homeScore: e["intHomeScore"]?.int, awayScore: e["intAwayScore"]?.int, thumbnailURL: e["strThumb"]?.string.flatMap(URL.init(string:)))
    }
}
