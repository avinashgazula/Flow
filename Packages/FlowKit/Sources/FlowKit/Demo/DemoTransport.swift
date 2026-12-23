import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Answers TMDb, MDBList and demo IPTV requests from `DemoCatalog`, so the whole app can run
/// without accounts or keys. Anything it doesn't recognise goes to `fallback`.
public struct DemoTransport: HTTPTransport {
    public static let iptvPlaylistURL = URL(string: "https://demo.flow.invalid/live.m3u")!
    public static let iptvGuideURL = URL(string: "https://demo.flow.invalid/guide.xml")!
    /// Apple's public HLS sample streams — reachable everywhere and always playable.
    public static let sampleStreams = [
        "https://devstreaming-cdn.apple.com/videos/streaming/examples/img_bipbop_adv_example_fmp4/master.m3u8",
        "https://devstreaming-cdn.apple.com/videos/streaming/examples/adv_dv_atmos/main.m3u8",
        "https://devstreaming-cdn.apple.com/videos/streaming/examples/bipbop_16x9/bipbop_16x9_variant.m3u8",
    ]

    let fallback: HTTPTransport

    public init(fallback: HTTPTransport = URLSessionTransport()) { self.fallback = fallback }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard let url = request.url, let host = url.host else { return try await fallback.send(request) }
        let body: Any?
        switch host {
        case "api.themoviedb.org": body = Self.tmdb(path: url.path, query: Self.query(url))
        case "api.mdblist.com": body = Self.mdblist(path: url.path)
        case "www.thesportsdb.com": body = DemoSports.answer(path: url.lastPathComponent, query: Self.query(url))
        case "demo.flow.invalid" where url.path.hasPrefix("/jellyfin"):
            try await Task.sleep(nanoseconds: 120_000_000)
            let (status, reply) = DemoServer.answer(method: request.httpMethod ?? "GET", path: url.path, query: Self.query(url), body: request.httpBody) ?? (404, "Not found")
            let data = try (reply as? String).map { Data($0.utf8) } ?? JSONSerialization.data(withJSONObject: reply, options: .fragmentsAllowed)
            return (data, HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!)
        case "demo.flow.invalid":
            let text = url.path.hasSuffix(".m3u") ? Self.playlist() : Self.guide(now: Date())
            return (Data(text.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        default: return try await fallback.send(request)
        }
        // A short delay keeps loading states honest in screenshots and previews; `-FlowDemoDelay 4` holds them for four
        // seconds, to look at.
        let held = UserDefaults.standard.double(forKey: "FlowDemoDelay")
        try await Task.sleep(nanoseconds: held > 0 ? UInt64(min(held, 60) * 1_000_000_000) : 120_000_000)
        guard let body else {
            return (Data(#"{"status_message":"not found"}"#.utf8), HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!)
        }
        let data = try JSONSerialization.data(withJSONObject: body)
        return (data, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!)
    }

    static func query(_ url: URL) -> [String: String] {
        var out: [String: String] = [:]
        for item in URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [] { out[item.name] = item.value ?? "" }
        return out
    }

    // MARK: TMDb

    static func listJSON(_ t: DemoCatalog.Title) -> [String: Any] {
        var o: [String: Any] = [
            "id": t.id, "overview": t.overview, "poster_path": t.poster, "backdrop_path": t.backdrop,
            "vote_average": t.rating, "vote_count": 12000, "popularity": 500 - Double(t.id % 400), "genre_ids": t.genres,
            "original_language": t.id == 496243 ? "ko" : "en", "media_type": t.type.tmdbPath,
        ]
        if t.type == .movie {
            o["title"] = t.title
            o["release_date"] = "\(t.year)-06-15"
        } else {
            o["name"] = t.title
            o["first_air_date"] = "\(t.year)-03-10"
        }
        return o
    }

    static func page(_ titles: [DemoCatalog.Title], page: Int = 1) -> [String: Any] {
        let size = 20
        let slice = titles.dropFirst((page - 1) * size).prefix(size)
        return ["page": page, "total_pages": max(1, Int(ceil(Double(titles.count) / Double(size)))), "results": slice.map(listJSON)]
    }

    static func ofType(_ path: String) -> [DemoCatalog.Title] {
        if path.contains("/movie") { return DemoCatalog.titles.filter { $0.type == .movie } }
        if path.contains("/tv") { return DemoCatalog.titles.filter { $0.type == .show } }
        return DemoCatalog.titles
    }

    /// Deterministic shuffle so different lists look different but stay stable.
    static func shuffled(_ titles: [DemoCatalog.Title], seed: Int) -> [DemoCatalog.Title] {
        titles.sorted { ($0.id &* 2654435761 &+ seed) % 1000 < ($1.id &* 2654435761 &+ seed) % 1000 }
    }

    static func tmdb(path rawPath: String, query: [String: String]) -> Any? {
        let path = rawPath.replacingOccurrences(of: "/3", with: "", options: .anchored)
        let parts = path.split(separator: "/").map(String.init)
        let pageNumber = Int(query["page"] ?? "1") ?? 1

        switch parts.first {
        case "trending":
            return page(ofType(path), page: pageNumber)
        case "discover":
            var list = ofType(path)
            if let genres = query["with_genres"], !genres.isEmpty {
                let wanted = Set(genres.split(separator: ",").compactMap { Int($0) })
                list = list.filter { !wanted.isDisjoint(with: $0.genres) }
            }
            if let providers = query["with_watch_providers"], !providers.isEmpty {
                let wanted = Set(providers.split(separator: "|").compactMap { Int($0) })
                list = list.filter { !wanted.isDisjoint(with: offeredOn($0)) }
            }
            if query["sort_by"]?.hasPrefix("vote_average") == true { list.sort { $0.rating > $1.rating } }
            if query["sort_by"]?.contains("date.desc") == true { list.sort { $0.year > $1.year } }
            return page(list, page: pageNumber)
        case "search":
            let q = (query["query"] ?? "").lowercased()
            var results: [[String: Any]] = DemoCatalog.titles.filter { $0.title.lowercased().contains(q) }.map(listJSON)
            for (id, name, _) in DemoCatalog.cast where name.lowercased().contains(q) {
                results.append(["id": id, "name": name, "media_type": "person", "known_for_department": "Acting"])
            }
            return ["page": 1, "total_pages": 1, "results": results]
        case "genre":
            let table = path.contains("/movie") ? TMDBGenres.movie : TMDBGenres.tv
            return ["genres": table.map { ["id": $0.key, "name": $0.value] }]
        case "watch":
            return ["results": parts.contains("providers") ? providerList : []]
        case "person":
            guard parts.count >= 2, let id = Int(parts[1]), let person = DemoCatalog.cast.first(where: { $0.0 == id }) else { return nil }
            return ["id": id, "name": person.1, "known_for_department": "Acting", "birthday": "1985-04-12", "place_of_birth": "Los Angeles, California",
                    "biography": "\(person.1) is an acclaimed performer known for work across film and television.",
                    "combined_credits": ["cast": shuffled(DemoCatalog.titles, seed: id).prefix(10).map(listJSON)]]
        case "movie", "tv":
            let type: MediaType = parts[0] == "movie" ? .movie : .show
            guard parts.count >= 2 else { return nil }
            if let list = ["popular", "top_rated", "now_playing", "upcoming", "airing_today", "on_the_air"].firstIndex(of: parts[1]) {
                return page(shuffled(ofType(path), seed: list * 97), page: pageNumber)
            }
            guard let id = Int(parts[1]), let t = DemoCatalog.title(id) else { return nil }
            if parts.count == 2 { return detail(t, type: type) }
            switch parts[2] {
            case "season": return season(t, number: Int(parts.count > 3 ? parts[3] : "1") ?? 1)
            case "release_dates": return releaseDates(t)
            case "external_ids": return ["imdb_id": t.imdb, "tvdb_id": t.id + 70000]
            case "images": return ["id": t.id, "logos": logos(for: t.id), "backdrops": [], "posters": []]
            case "reviews": return reviews(t)
            default: return nil
            }
        case "find":
            return ["movie_results": [], "tv_results": []]
        default:
            return nil
        }
    }

    /// The title logos TMDb has for two of the sample titles, as the file paths it serves; the rest have none, and Home's lead
    /// sets their name as text, which is what it does for any title with no logo art.
    static let logoPaths: [Int: String] = [693134: "/gOWf4IYBP2m1Q7dhbQJkwxH714x.png", 1396: "/h6yDiAXP5AyOzXHTxjUssYOGbG3.png"]

    static func logos(for id: Int) -> [[String: Any]] {
        logoPaths[id].map { [["iso_639_1": "en", "file_path": $0, "vote_average": 5.5, "aspect_ratio": 4.0]] } ?? []
    }

    /// Sample reviews for demo mode, plainly generic.
    static func reviews(_ t: DemoCatalog.Title) -> [String: Any] {
        ["results": [
            ["id": "r1-\(t.id)", "author": "Sample Reviewer", "author_details": ["rating": 8.0],
             "content": "A sample review for the demo: striking images, a score that fills the room, and a story that takes its time. Worth seeing on the biggest screen you have.",
             "created_at": "\(t.year)-07-01T12:00:00.000Z"],
            ["id": "r2-\(t.id)", "author": "Demo Critic", "author_details": ["rating": 6.0],
             "content": "Another sample review: beautifully made, if long in the middle. The final act makes up for it.",
             "created_at": "\(t.year)-08-12T12:00:00.000Z"],
        ]]
    }

    /// The one film that is only in cinemas: no digital release and no sources, so the source picker can say why.
    public static let inCinemasOnlyID = 475557

    static func releaseDates(_ t: DemoCatalog.Title) -> [String: Any] {
        if t.id == inCinemasOnlyID {
            let day = ISO8601DateFormatter()
            day.formatOptions = [.withFullDate]
            day.timeZone = TimeZone(identifier: "UTC")
            let opened = day.string(from: Date().addingTimeInterval(-40 * 86400))
            return ["results": [["iso_3166_1": "US", "release_dates": [
                ["certification": t.certification, "release_date": "\(opened)T00:00:00.000Z", "type": 3],
            ]]]]
        }
        return ["results": [["iso_3166_1": "US", "release_dates": [
            ["certification": t.certification, "release_date": "\(t.year)-06-15T00:00:00.000Z", "type": 3],
            ["certification": t.certification, "release_date": "\(t.year)-09-15T00:00:00.000Z", "type": 4],
        ]]]]
    }

    static func detail(_ t: DemoCatalog.Title, type: MediaType) -> [String: Any] {
        var o = listJSON(t)
        o["genres"] = t.genres.map { ["id": $0, "name": TMDBGenres.name(for: $0, type: type)] }
        o["tagline"] = ""
        let returning = type == .show && t.year >= 2016
        o["status"] = type == .movie ? "Released" : (returning ? "Returning Series" : "Ended")
        o["imdb_id"] = t.imdb
        o["external_ids"] = ["imdb_id": t.imdb, "tvdb_id": t.id + 70000]
        let castList: [[String: Any]] = shuffled(DemoCatalog.cast.map { DemoCatalog.Title($0.0, .movie, $0.1, 2000, [], "", "", 0, 0, "", "", "") }, seed: t.id)
            .enumerated().map { index, person in ["id": person.id, "name": person.title, "character": ["Paul", "Chani", "Jessica", "Duncan", "Stilgar", "Irulan"][index % 6], "order": index] }
        o["credits"] = ["cast": castList, "crew": [["id": 137427, "name": "Denis Villeneuve", "job": type == .movie ? "Director" : "Creator"]]]
        o["videos"] = ["results": [["id": "v\(t.id)", "name": "Official Trailer", "key": "Way9Dexny3w", "site": "YouTube", "type": "Trailer", "official": true],
                                      ["id": "w\(t.id)", "name": "\(t.title) - Teaser [Subtitled]", "key": "U2Qp5pL3ovA", "site": "YouTube", "type": "Teaser", "official": true],
                                      ["id": "x\(t.id)", "name": "Behind the Scenes", "key": "_YUzQa_1RCE", "site": "YouTube", "type": "Featurette", "official": true]]]
        o["watch/providers"] = watchProviders(t)
        let similar = shuffled(DemoCatalog.titles.filter { $0.type == type && $0.id != t.id }, seed: t.id)
        o["recommendations"] = page(Array(similar.prefix(10)))
        o["similar"] = page(Array(similar.suffix(6)))
        o["images"] = ["logos": logos(for: t.id)]
        o["original_language"] = "en"
        o["origin_country"] = ["US"]
        o["production_companies"] = [["id": 923, "name": "Legendary Pictures"], ["id": 174, "name": "Warner Bros. Pictures"]].prefix(1 + t.id % 2).map { $0 }
        if type == .movie {
            o["budget"] = 40_000_000 + (t.id % 9) * 20_000_000
            o["revenue"] = 120_000_000 + (t.id % 13) * 45_000_000
            o["runtime"] = t.runtime
            o["release_dates"] = releaseDates(t)
        } else {
            o["episode_run_time"] = [t.runtime]
            o["number_of_seasons"] = t.seasons
            o["content_ratings"] = ["results": [["iso_3166_1": "US", "rating": t.certification]]]
            o["networks"] = [["name": ["HBO", "Netflix", "AMC", "Disney+", "Apple TV+"][t.id % 5]]]
            o["seasons"] = (1...max(1, t.seasons)).map { n in
                ["season_number": n, "name": "Season \(n)", "episode_count": 8 + (n + t.id) % 5, "air_date": "\(t.year + n - 1)-03-10", "poster_path": t.poster] as [String: Any]
            }
            let lastSeason = max(1, t.seasons)
            if returning {
                // A season in progress, so the calendar has something to show: one aired days ago, the next due soon.
                let next = DemoTransport.nextEpisode(t)
                o["last_episode_to_air"] = demoEpisode(t, season: lastSeason, number: next - 1, daysFromNow: -(1 + t.id % 6))
                o["next_episode_to_air"] = demoEpisode(t, season: lastSeason, number: next, daysFromNow: 1 + t.id % 12)
            } else {
                o["last_episode_to_air"] = ["season_number": lastSeason, "episode_number": 8 + (lastSeason + t.id) % 5, "name": "Finale", "air_date": "\(t.year + lastSeason - 1)-05-01"]
            }
        }
        return o
    }

    /// Logo paths from TMDb's provider list; if one ever moves, the tile falls back to the service's name.
    static let streamingServices: [[String: Any]] = [
        ["provider_id": 8, "provider_name": "Netflix", "logo_path": "/t2yyOv40HZeVlLjYsCsPHnWLk4W.jpg", "display_priority": 1],
        ["provider_id": 350, "provider_name": "Apple TV+", "logo_path": "/6uhKBfmtzFqOcLousHwZuzcrScK.jpg", "display_priority": 2],
        ["provider_id": 337, "provider_name": "Disney Plus", "logo_path": "/7rwgEs15tFwyR9NPQ5vpzxTj19Q.jpg", "display_priority": 3],
        ["provider_id": 9, "provider_name": "Amazon Prime Video", "logo_path": "/emthp39XA2YScoYL1p0sdbAH2WA.jpg", "display_priority": 4],
    ]
    /// The rest of the featured services, so every Home tile has titles behind it.
    static let moreStreamingServices: [[String: Any]] = [
        ["provider_id": 1899, "provider_name": "HBO Max", "logo_path": "/jbe4gVSfRlbPTdESXhEKpornsfu.jpg", "display_priority": 5],
        ["provider_id": 15, "provider_name": "Hulu", "logo_path": "/bxBlRPEPpMVDc4jMhSrTf2339DW.jpg", "display_priority": 6],
        ["provider_id": 531, "provider_name": "Paramount Plus", "logo_path": "/h5DcR0J2EESLitnhR8xLG1QymTE.jpg", "display_priority": 7],
        ["provider_id": 386, "provider_name": "Peacock Premium", "logo_path": "/2aGrp1xw3qhwCYvNGAJZPdjfeeX.jpg", "display_priority": 8],
    ]

    /// What `/watch/providers/movie` answers: the services above and the stores.
    static var providerList: [[String: Any]] { streamingServices + moreStreamingServices + stores }

    /// Provider ids a title streams on: one of the first four services, as its detail page says, and one of the rest.
    static func offeredOn(_ t: DemoCatalog.Title) -> Set<Int> {
        let ids = [streamingServices[t.id % streamingServices.count], moreStreamingServices[t.id % moreStreamingServices.count]]
        return Set(ids.compactMap { $0["provider_id"] as? Int })
    }

    static let stores: [[String: Any]] = [
        ["provider_id": 2, "provider_name": "Apple TV", "logo_path": "/peURlLlr8jggOwK53fJ5wdQl05y.jpg", "display_priority": 5],
        ["provider_id": 3, "provider_name": "Google Play Movies", "logo_path": "/tbEdFQDwx5LEVr8WpSeXQSIirVq.jpg", "display_priority": 6],
    ]

    static func watchProviders(_ t: DemoCatalog.Title) -> [String: Any] {
        let stream = [streamingServices[t.id % streamingServices.count]]
        var region: [String: Any] = ["link": "https://www.themoviedb.org/\(t.type == .movie ? "movie" : "tv")/\(t.id)/watch?locale=US", "flatrate": stream]
        if t.type == .movie { region["rent"] = stores; region["buy"] = stores }
        return ["results": ["US": region]]
    }

    static func demoEpisode(_ t: DemoCatalog.Title, season: Int, number: Int, daysFromNow: Int) -> [String: Any] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"
        let date = Date().addingTimeInterval(Double(daysFromNow) * 86400)
        return [
            "id": t.id * 1000 + season * 100 + number,
            "season_number": season,
            "episode_number": number,
            "name": episodeNames[(number + season) % episodeNames.count],
            "overview": "The stakes rise as the season builds toward its turning point.",
            "still_path": t.backdrop,
            "air_date": formatter.string(from: date),
            "runtime": t.runtime,
        ]
    }

    static let episodeNames = ["Pilot", "The Long Night", "Crossing Over", "Echoes", "Signal", "Undertow", "Glass House", "Daybreak", "Fault Lines", "Homecoming", "The Reckoning", "Afterglow"]

    static func nextEpisode(_ t: DemoCatalog.Title) -> Int { 4 + t.id % 4 }

    static func season(_ t: DemoCatalog.Title, number: Int) -> [String: Any] {
        let count = 8 + (number + t.id) % 5
        var episodes: [[String: Any]] = []
        if t.type == .show, t.year >= 2016, number == max(1, t.seasons) {
            // The season currently airing: weekly, around today.
            let next = nextEpisode(t)
            for e in 1...count {
                let days = e < next ? -(1 + t.id % 6) - (next - 1 - e) * 7 : (1 + t.id % 12) + (e - next) * 7
                episodes.append(demoEpisode(t, season: number, number: e, daysFromNow: days))
            }
            return ["episodes": episodes]
        }
        for e in 1...count {
            let month = String(format: "%02d", min(12, 2 + e / 2))
            let day = String(format: "%02d", 1 + (e * 7) % 27)
            var ep: [String: Any] = [:]
            ep["id"] = t.id * 1000 + number * 100 + e
            ep["episode_number"] = e
            ep["season_number"] = number
            ep["name"] = episodeNames[(e + number) % episodeNames.count]
            ep["overview"] = "A turning point arrives as old alliances are tested and new ones form."
            ep["still_path"] = t.backdrop
            ep["air_date"] = "\(t.year + number - 1)-\(month)-\(day)"
            ep["runtime"] = t.runtime
            ep["vote_average"] = 7.5 + Double(e % 5) / 5
            episodes.append(ep)
        }
        return ["episodes": episodes]
    }

    // MARK: MDBList ratings

    static func mdblist(path: String) -> Any? {
        let parts = path.split(separator: "/").map(String.init)
        guard parts.count >= 3, let id = Int(parts[2]), let t = DemoCatalog.title(id) else { return ["movies": [], "shows": []] }
        let base = t.rating
        return ["ratings": [
            ["source": "imdb", "value": min(9.6, base + 0.2), "votes": 1_200_000],
            ["source": "tomatoes", "value": Int(min(99, base * 11))],
            ["source": "popcorn", "value": Int(min(98, base * 10.8))],
            ["source": "metacritic", "value": Int(min(96, base * 9.6))],
            ["source": "tmdb", "value": Int(base * 10)],
            ["source": "letterboxd", "value": (base / 2 * 10).rounded() / 10],
            ["source": "trakt", "value": Int(base * 10)],
        ]]
    }

    // MARK: IPTV

    static let channels: [(id: String, name: String, group: String)] = [
        ("flow.news", "Marquee News", "News"), ("world.24", "World 24", "News"), ("city.live", "City Live", "News"),
        ("cinema.one", "Cinema One", "Movies"), ("classics", "Classics", "Movies"), ("indie.screen", "Indie Screen", "Movies"),
        ("sport.hd", "Sport HD", "Sports"), ("arena", "Arena", "Sports"),
        ("discover.earth", "Discover Earth", "Documentary"), ("deep.space", "Deep Space", "Documentary"),
        ("kids.club", "Kids Club", "Kids"), ("music.wave", "Music Wave", "Music"),
    ]

    private static var lineup: [(id: String, name: String, group: String)] {
        #if DEBUG && os(tvOS)
        let count = UserDefaults.standard.integer(forKey: "FlowDemoChannelCount")
        if count > channels.count {
            return (0..<min(count, 12_000)).map { index in
                let channel = channels[index % channels.count]
                return ("demo.\(index)", "Station \(index + 1)", channel.group)
            }
        }
        #endif
        return channels
    }

    static func playlist() -> String {
        var lines = [#"#EXTM3U x-tvg-url="\#(iptvGuideURL.absoluteString)""#]
        for (index, ch) in lineup.enumerated() {
            lines.append(#"#EXTINF:-1 tvg-id="\#(ch.id)" tvg-chno="\#(index + 1)" tvg-language="English" group-title="\#(ch.group)",\#(ch.name)"#)
            lines.append(sampleStreams[index % sampleStreams.count])
        }
        return lines.joined(separator: "\n")
    }

    static let programmeTitles = [
        "News": ["Morning Briefing", "World Report", "Market Watch", "The Evening Edition", "Late Desk"],
        "Movies": ["Feature Presentation", "Double Bill", "Director's Cut", "Midnight Movie"],
        "Sports": ["Match Day Live", "Highlights", "The Locker Room", "Championship Replay"],
        "Documentary": ["Planet Unseen", "Life in the Deep", "Origins", "The Frontier"],
        "Kids": ["Cartoon Hour", "Science Squad", "Story Time"],
        "Music": ["Top 40 Countdown", "Live Sessions", "Unplugged"],
    ]

    static func guide(now: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMddHHmmss Z"
        let hour = Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 1800).rounded(.down) * 1800)
        let kickoff = DemoSports.kickoff(now)
        var xml = #"<?xml version="1.0" encoding="UTF-8"?><tv>"#
        for (index, ch) in lineup.enumerated() {
            xml += #"<channel id="\#(ch.id)"><display-name>\#(ch.name)</display-name></channel>"#
            let titles = programmeTitles[ch.group] ?? ["Programme"]
            var start = hour.addingTimeInterval(-Double(index % 3) * 600 - 1800)
            for slot in 0..<16 {
                let end = start.addingTimeInterval(Double(30 + (slot + index) % 3 * 30) * 60)
                // Sport HD shows the Sports page's sample game and Arena its build-up, so the game has a best channel and a second.
                let onAir = start < kickoff.addingTimeInterval(7200) && end > kickoff
                let title = switch ch.id {
                case "sport.hd" where onAir: "\(DemoSports.football): \(DemoSports.home) v \(DemoSports.away)"
                case "arena" where onAir: "\(DemoSports.home) Matchday Live"
                default: titles[(slot + index) % titles.count]
                }
                xml += #"<programme start="\#(formatter.string(from: start))" stop="\#(formatter.string(from: end))" channel="\#(ch.id)"><title>\#(title)</title><desc>Live on \#(ch.name).</desc></programme>"#
                start = end
            }
        }
        return xml + "</tv>"
    }
}

/// Sources for demo playback, which play Apple's sample streams and the clips bundled with the app. The full build's rows
/// look like a stream add-on's (AIOStreams); the App Store build's look like the viewer's own home server and file share,
/// with plain file names, because that is all that build plays.
public struct DemoSourceProvider: SourceProvider {
    public let distribution: Distribution
    #if APP_STORE
    public let providerID = Self.serverID
    public let providerName = Self.serverName
    public let category: SourceCategory = .mediaServers
    #else
    public var providerID: String { distribution.offersAddons ? "demo.aiostreams" : Self.serverID }
    public var providerName: String { distribution.offersAddons ? "AIOStreams" : Self.serverName }
    public var category: SourceCategory { distribution.offersAddons ? .addons : .mediaServers }
    #endif

    static let serverID = "demo.server"
    public static let serverName = "Living Room Server"
    static let shareID = "demo.share"
    public static let shareName = "Media Drive"

    public init(distribution: Distribution = .full) {
        self.distribution = distribution
    }

    public func sources(for request: PlaybackRequest) async throws -> [StreamSource] {
        try await Task.sleep(nanoseconds: 450_000_000)
        if request.item.type == .movie, request.item.ids.tmdb == DemoTransport.inCinemasOnlyID { return [] }
        #if APP_STORE
        return homeSources(for: request)
        #else
        return distribution.offersAddons ? addonSources(for: request) : homeSources(for: request)
        #endif
    }

    #if !APP_STORE
    private func addonSources(for request: PlaybackRequest) -> [StreamSource] {
        let name = request.fileTitle.replacingOccurrences(of: " ", with: ".")
        let rows: [(String, String)] = [
            ("🧿 1080p 🎫\nWEB-DL\n🔊 AAC\n📦 3.98 GB\n🌎 English", "\(name).1080p.WEB-DL.AAC.H264.mkv"),
            ("✨ 4K 🎫\nWEB-DL\nDV HDR10\n🔊 DD+ Atmos 5.1\n📦 18.2 GB\n🌎 English", "\(name).2160p.WEB-DL.DV.HDR10.DDP5.1.Atmos.HEVC.mkv"),
            ("🧿 1080p 🎫\nBluRay\n🔊 DTS-HD MA 7.1\n📦 12.4 GB\n🌎 English • Spanish", "\(name).1080p.BluRay.DTS-HD.MA.7.1.x264.mkv"),
            ("🧿 720p\nWEBRip\n🔊 AAC 2.0\n📦 1.18 GB\n🌎 English • Hindi • Tamil", "\(name).720p.WEBRip.AAC.2.0.x264.mkv"),
        ]
        var sources = rows.enumerated().map { index, row in
            var traits = StreamParser.parse(row.0, row.1)
            traits.isCached = true
            return StreamSource(id: "demo#\(index)", category: .addons, providerID: providerID, providerName: providerName,
                                title: "AIOStreams\n" + row.0, detail: row.0, filename: row.1,
                                location: .url(URL(string: DemoTransport.sampleStreams[index % DemoTransport.sampleStreams.count])!, headers: [:]),
                                traits: traits, segments: [SkipSegment(kind: .intro, start: 5, end: 25)], bingeGroup: "demo-\(index)")
        }
        if let sample = Self.matroskaSample {
            let text = "🧿 720p\nMKV · remuxed on device\n🔊 DTS • AAC • AC-3\n🌎 English • Spanish"
            sources.append(StreamSource(id: Self.matroskaSampleID, category: .addons, providerID: providerID, providerName: providerName,
                                        title: "AIOStreams\n" + text, detail: text, filename: "Marquee.Sample.720p.DTS.AAC.AC3.mkv",
                                        location: .url(sample, headers: [:]), traits: StreamParser.parse(text, "Marquee.Sample.720p.mkv")))
        }
        if let sample = Self.audioSample {
            let text = "🧿 360p\nMKV · Opus, Vorbis and PCM decoded on device\n🔊 Opus • Vorbis • PCM\n🌎 English • Spanish • French"
            sources.append(StreamSource(id: Self.audioSampleID, category: .addons, providerID: providerID, providerName: providerName,
                                        title: "AIOStreams\n" + text, detail: text, filename: "Marquee.Sample.360p.Opus.Vorbis.PCM.mkv",
                                        location: .url(sample, headers: [:]), traits: StreamParser.parse(text, "Marquee.Sample.360p.mkv")))
        }
        if let sample = Self.aviSample {
            let text = "🧿 240p\nAVI · Xvid and MP2\n🔊 MP2"
            sources.append(StreamSource(id: Self.aviSampleID, category: .addons, providerID: providerID, providerName: providerName,
                                        title: "AIOStreams\n" + text, detail: text, filename: "Marquee.Sample.Xvid.MP2.avi",
                                        location: .url(sample, headers: [:]), traits: StreamParser.parse(text, "Marquee.Sample.Xvid.avi")))
        }
        return sources
    }

    #endif

    /// "Dune Part Two (2024)" or "Breaking Bad - S01E04": how a tidy home library names its files.
    static func libraryName(_ request: PlaybackRequest) -> String {
        let title = request.item.title.replacingOccurrences(of: ":", with: "")
        if let episode = request.episode { return "\(title) - \(episode.code)" }
        return request.item.year.map { "\(title) (\($0))" } ?? title
    }

    /// The App Store build's sample: one title on a home media server, in a few versions, and one copy on a file share.
    /// Each row's text is what a Jellyfin server reports: the title, then the video and audio as it describes them.
    private func homeSources(for request: PlaybackRequest) -> [StreamSource] {
        let name = Self.libraryName(request)
        let title = request.episode.map { "\(request.item.title) · \($0.title)" } ?? request.item.title
        // (where, file, video line, audio line, size)
        let rows: [(onShare: Bool, file: String, video: String, audio: String, size: String)] = [
            (false, "\(name).mkv", "1080p H264 SDR", "English AAC 2.0", "3.98 GB"),
            (false, "\(name) - 4K.mkv", "4K HEVC Dolby Vision HDR10", "English DD+ Atmos 5.1", "18.2 GB"),
            (false, "\(name) - Surround.mkv", "1080p H264 SDR", "English DTS-HD MA 7.1 · Spanish", "12.4 GB"),
            (true, "\(name).mp4", "720p H264 SDR", "English AAC 2.0 · Hindi · Tamil", "1.18 GB"),
        ]
        var sources = rows.enumerated().map { index, row in
            let label = [title, row.video, row.audio].joined(separator: "\n")
            var traits = StreamParser.parse(label, row.size)
            traits.quality = .unknown
            return StreamSource(id: "demo#\(index)", category: row.onShare ? .webDAV : .mediaServers,
                                providerID: row.onShare ? Self.shareID : Self.serverID, providerName: row.onShare ? Self.shareName : Self.serverName,
                                title: label, detail: title, filename: row.file,
                                location: .url(URL(string: DemoTransport.sampleStreams[index % DemoTransport.sampleStreams.count])!, headers: [:]),
                                traits: traits, segments: [SkipSegment(kind: .intro, start: 5, end: 25)], bingeGroup: "demo-\(index)")
        }
        func clip(_ id: String, _ url: URL?, file: String, video: String, audio: String) {
            guard let url else { return }
            let label = ["Marquee Sample", video, audio].joined(separator: "\n")
            var traits = StreamParser.parse(label)
            traits.quality = .unknown
            sources.append(StreamSource(id: id, category: .mediaServers, providerID: Self.serverID, providerName: Self.serverName,
                                        title: label, detail: "Marquee Sample", filename: file, location: .url(url, headers: [:]), traits: traits))
        }
        clip(Self.matroskaSampleID, Self.matroskaSample, file: "Marquee Sample.mkv", video: "720p H264 SDR", audio: "English DTS · AAC · AC-3 · Spanish")
        clip(Self.audioSampleID, Self.audioSample, file: "Marquee Sample - Opus.mkv", video: "360p H264 SDR", audio: "English Opus · Vorbis · PCM · Spanish · French")
        clip(Self.aviSampleID, Self.aviSample, file: "Marquee Sample.avi", video: "240p Xvid", audio: "MP2")
        return sources
    }

    public static let aviSampleID = "demo#avi"

    /// A few seconds of Xvid video and MP2 audio in an AVI (45 KB): a file only the built-in decoder plays.
    public static var aviSample: URL? { Bundle.main.url(forResource: "FlowSampleXvid", withExtension: "avi") }

    public static let matroskaSampleID = "demo#mkv"
    public static let audioSampleID = "demo#audio"

    /// A tiny MKV bundled with the app (H.264; Opus, Vorbis and 8-bit PCM audio, none of which Apple's player plays) to prove they are decoded.
    public static var audioSample: URL? { Bundle.main.url(forResource: "FlowSampleAudio", withExtension: "mkv") }

    /// A short MKV bundled with the app (H.264, DTS + AAC + AC-3, ASS and forced PGS subtitles, chapters) to show the remuxer at work.
    public static var matroskaSample: URL? { Bundle.main.url(forResource: "FlowSample", withExtension: "mkv") }
}
