import Foundation

/// Sample fixtures for the Sports page, in TheSportsDB's own response shape so `SportsClient` reads them like real ones
/// (the website's lib/sports/demo.ts). The clubs are made up, and every date is counted from now, so there is always a
/// game under way, a few to come and some results.
public enum DemoSports {
    static let football = "Premier Division"
    static let basketball = "Pro Basketball League"
    static let home = "Harbour City"
    static let away = "Eastvale Athletic"

    public static let teams: [SportsTeam] = [
        SportsTeam(id: "910001", name: home, league: football, sport: "Soccer", country: "England"),
        SportsTeam(id: "910002", name: "Summit Peaks", league: basketball, sport: "Basketball", country: "United States"),
        SportsTeam(id: "910003", name: "Northgate United", league: football, sport: "Soccer", country: "England"),
        SportsTeam(id: "910004", name: "Bay Pilots", league: basketball, sport: "Basketball", country: "United States"),
    ]
    /// The sample viewer follows two of the clubs.
    public static let followed = Array(teams.prefix(2))

    /// The first game started on a half hour and is still being played: the sample guide has a channel showing it.
    static func kickoff(_ now: Date) -> Date {
        Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 1800).rounded(.down) * 1800 - 1800)
    }

    private struct Game {
        var id: String, home: String, away: String, league: String, at: Date
        var score: (Int, Int)?
    }

    /// Answers TheSportsDB's three calls; nil for any other.
    static func answer(path: String, query: [String: String], now: Date = Date()) -> [String: Any]? {
        switch path {
        case "searchteams.php":
            let needle = (query["t"] ?? "").lowercased()
            return ["teams": teams.filter { $0.name.lowercased().contains(needle) }.map { team in
                ["idTeam": team.id, "strTeam": team.name, "strLeague": team.league ?? "", "strSport": team.sport ?? "", "strCountry": team.country ?? ""]
            }]
        case "eventsnext.php": return ["events": games(team: query["id"] ?? "", now: now).next.map(json)]
        case "eventslast.php": return ["results": games(team: query["id"] ?? "", now: now).last.map(json)]
        default: return nil
        }
    }

    private static func games(team: String, now: Date) -> (next: [Game], last: [Game]) {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        // Local afternoons and evenings, whatever the zone.
        func at(_ days: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            let day = calendar.date(byAdding: .day, value: days, to: today) ?? today
            return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? day
        }
        switch team {
        case "910001":
            return ([
                Game(id: "510001", home: home, away: away, league: football, at: kickoff(now)),
                Game(id: "510002", home: "Riverside Rovers", away: home, league: football, at: at(6, 15)),
                Game(id: "510003", home: home, away: "Northgate United", league: football, at: at(13, 17, 30)),
            ], [
                Game(id: "510011", home: "Riverside Rovers", away: home, league: football, at: at(-3, 15), score: (1, 3)),
                Game(id: "510012", home: home, away: "Westbrook Town", league: football, at: at(-10, 15), score: (2, 2)),
                Game(id: "510013", home: "Eastvale Athletic", away: home, league: football, at: at(-17, 12, 30), score: (0, 1)),
            ])
        case "910002":
            return ([
                Game(id: "520001", home: "Summit Peaks", away: "Bay Pilots", league: basketball, at: at(1, 19, 30)),
                Game(id: "520002", home: "Lakeshore Heat", away: "Summit Peaks", league: basketball, at: at(4, 20)),
            ], [
                Game(id: "520011", home: "Summit Peaks", away: "Lakeshore Heat", league: basketball, at: at(-2, 19, 30), score: (104, 98)),
                Game(id: "520012", home: "Bay Pilots", away: "Summit Peaks", league: basketball, at: at(-5, 20), score: (112, 109)),
            ])
        default: return ([], [])
        }
    }

    private static func json(_ game: Game) -> [String: Any] {
        let stamp = ISO8601DateFormatter().string(from: game.at)
        var out: [String: Any] = ["idEvent": game.id, "strEvent": "\(game.home) vs \(game.away)", "strHomeTeam": game.home, "strAwayTeam": game.away,
                                  "strLeague": game.league, "strTimestamp": stamp]
        // As the service does: scores are words, and missing before a game is over.
        if let score = game.score {
            out["intHomeScore"] = String(score.0)
            out["intAwayScore"] = String(score.1)
        }
        return out
    }
}
