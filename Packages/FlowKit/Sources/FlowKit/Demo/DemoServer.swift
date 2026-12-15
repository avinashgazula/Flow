import Foundation

/// A pretend Jellyfin server built from `DemoCatalog`, answered by `DemoTransport` at `demo.flow.invalid/jellyfin`. It lets the
/// sample data run as "a server and no TMDB key" (`-FlowDemoNoTMDB YES`) through the real Jellyfin client, and lets the
/// welcome screen's sign-in be walked through without a real server: any address containing "demo" finds it, Quick Connect
/// approves itself after three seconds (never with `-FlowDemoHoldCode YES`), and any username works with the password "demo".
public enum DemoServer {
    public static let baseURL = URL(string: "https://demo.flow.invalid/jellyfin")!
    public static let name = "Living Room Server"
    public static let userID = "demo-user"
    public static let token = "demo-token"
    public static let quickConnectCode = "428913"
    /// How long the pretend phone takes to approve a Quick Connect code: long enough to see the code, short for a test.
    static let approvalDelay: TimeInterval = 3

    public static var config: MediaServerConfig {
        MediaServerConfig(id: "demo.jellyfin", kind: .jellyfin, name: name, baseURL: baseURL, userID: userID, accessToken: token, username: "Sam", isRemote: false)
    }

    /// Anything typed with "demo" in it is the demo server, so the sign-in can be shown and tested.
    public static func address(for typed: URL) -> URL? {
        typed.absoluteString.lowercased().contains("demo") ? baseURL : nil
    }

    // MARK: Ids

    static func itemID(_ t: DemoCatalog.Title) -> String { (t.type == .movie ? "m" : "s") + String(t.id) }

    static func title(forItemID id: String) -> DemoCatalog.Title? {
        let digits = id.drop { !$0.isNumber }.prefix { $0.isNumber }
        return Int(digits).flatMap(DemoCatalog.title)
    }

    /// Server artwork for a demo item, pointed at TMDB's image CDN, which is where the sample artwork lives.
    public static func artworkURL(_ url: URL) -> URL? {
        guard url.host == "demo.flow.invalid", url.path.hasPrefix("/jellyfin/Items/") else { return nil }
        let parts = url.path.split(separator: "/")
        guard parts.count >= 5, let t = title(forItemID: String(parts[2])) else { return nil }
        switch parts[4] {
        case "Backdrop", "Thumb": return URL(string: "https://image.tmdb.org/t/p/w1280\(t.backdrop)")
        case "Logo": return DemoTransport.logoPaths[t.id].flatMap { URL(string: "https://image.tmdb.org/t/p/w500\($0)") }
        default:
            // An episode's still is its show's backdrop; everything else its poster.
            return parts[2].hasPrefix("e") ? URL(string: "https://image.tmdb.org/t/p/w780\(t.backdrop)") : URL(string: "https://image.tmdb.org/t/p/w500\(t.poster)")
        }
    }

    // MARK: Items

    static func timestamp(_ date: Date) -> String { ISO8601DateFormatter().string(from: date) }

    static func episodeCount(_ t: DemoCatalog.Title, season: Int) -> Int { 8 + (season + t.id) % 5 }

    static func listItem(_ t: DemoCatalog.Title, added: Int = 0) -> [String: Any] {
        var o: [String: Any] = [
            "Id": itemID(t), "Name": t.title, "Type": t.type == .movie ? "Movie" : "Series", "ProductionYear": t.year,
            "ProviderIds": ["Tmdb": String(t.id), "Imdb": t.imdb], "Overview": t.overview,
            "ImageTags": ["Primary": "p\(t.id)"].merging(DemoTransport.logoPaths[t.id] == nil ? [:] : ["Logo": "l\(t.id)"]) { a, _ in a },
            "BackdropImageTags": ["b\(t.id)"],
            "DateCreated": DemoServer.timestamp(Date().addingTimeInterval(-Double(added) * 86400 - Double(t.id % 97) * 600)),
            "UserData": ["IsFavorite": [155, 1396, 603].contains(t.id), "Played": false],
        ]
        if t.type == .movie { o["RunTimeTicks"] = Int64(t.runtime) * 60 * 10_000_000 }
        return o
    }

    static func detailItem(_ t: DemoCatalog.Title) -> [String: Any] {
        var o = listItem(t)
        o["Genres"] = t.genres.map { TMDBGenres.name(for: $0, type: t.type) }
        o["OfficialRating"] = t.certification
        o["CommunityRating"] = t.rating
        o["PremiereDate"] = "\(t.year)-06-15T00:00:00.0000000Z"
        o["Taglines"] = []
        o["Studios"] = [["Name": t.type == .show ? ["HBO", "Netflix", "AMC", "Disney+", "Apple TV+"][t.id % 5] : "Legendary Pictures"]]
        let people = DemoTransport.shuffled(DemoCatalog.cast.map { DemoCatalog.Title($0.0, .movie, $0.1, 2000, [], "", "", 0, 0, "", "", "") }, seed: t.id)
        o["People"] = [["Name": "Denis Villeneuve", "Id": "p137427", "Type": "Director"]]
            + people.enumerated().map { index, p in
                ["Name": p.title, "Id": "p\(p.id)", "Role": ["Paul", "Chani", "Jessica", "Duncan", "Stilgar", "Irulan"][index % 6], "Type": "Actor"] as [String: Any]
            }
        if t.type == .show { o["ChildCount"] = max(1, t.seasons); o["Status"] = t.year >= 2016 ? "Continuing" : "Ended" }
        return o
    }

    static func seasonItems(_ t: DemoCatalog.Title) -> [[String: Any]] {
        (1...max(1, t.seasons)).map { n in
            ["Id": "n\(t.id)-\(n)", "Name": "Season \(n)", "Type": "Season", "IndexNumber": n, "ChildCount": episodeCount(t, season: n),
             "ImageTags": ["Primary": "p\(t.id)"], "PremiereDate": "\(t.year + n - 1)-03-10T00:00:00.0000000Z"] as [String: Any]
        }
    }

    static func episodeItem(_ t: DemoCatalog.Title, season: Int, number: Int, position: Double = 0) -> [String: Any] {
        [
            "Id": "e\(t.id)-\(season)-\(number)", "Name": DemoTransport.episodeNames[(number - 1) % DemoTransport.episodeNames.count],
            "Type": "Episode", "IndexNumber": number, "ParentIndexNumber": season, "SeriesId": itemID(t), "SeriesName": t.title,
            "Overview": "\(t.title), season \(season), episode \(number).", "ImageTags": ["Primary": "p\(t.id)"],
            "PremiereDate": "\(t.year + season - 1)-03-\(String(format: "%02d", min(28, number * 3)))T00:00:00.0000000Z",
            "RunTimeTicks": Int64(t.runtime) * 60 * 10_000_000,
            "UserData": ["PlaybackPositionTicks": Int64(position * 10_000_000), "LastPlayedDate": DemoServer.timestamp(Date().addingTimeInterval(-Double(t.id % 9) * 3600))],
        ]
    }

    static var catalogue: [DemoCatalog.Title] { DemoCatalog.titles.filter { $0.id != DemoTransport.inCinemasOnlyID } }

    // MARK: Answering

    /// The reply to one request, as (status, JSON object or string). Nil when the path isn't the demo server's.
    static func answer(method: String, path rawPath: String, query: [String: String], body: Data?) -> (Int, Any)? {
        guard rawPath.hasPrefix("/jellyfin") else { return nil }
        let path = String(rawPath.dropFirst("/jellyfin".count))
        let parts = path.split(separator: "/").map(String.init)
        let auth: [String: Any] = ["User": ["Id": userID, "Name": "Sam"], "AccessToken": token]
        switch path {
        case "/System/Info/Public":
            return (200, ["ServerName": name, "Version": "10.10.3", "ProductName": "Jellyfin Server", "Id": "demo"])
        case "/QuickConnect/Enabled": return (200, true)
        case "/QuickConnect/Initiate":
            // The secret carries when it was asked for, so the server needs no memory to approve it a little later.
            let secret = "DEMO-\(Date().timeIntervalSince1970)"
            return (200, ["Secret": secret, "Code": quickConnectCode, "Authenticated": false])
        case "/QuickConnect/Connect":
            guard let secret = query["secret"], secret.hasPrefix("DEMO-"), let asked = Double(secret.dropFirst(5)) else { return (404, "Unknown secret") }
            let approved = !UserDefaults.standard.bool(forKey: "FlowDemoHoldCode") && Date().timeIntervalSince1970 - asked >= approvalDelay
            return (200, ["Secret": secret, "Code": quickConnectCode, "Authenticated": approved])
        case "/Users/AuthenticateWithQuickConnect": return (200, auth)
        case "/Users/AuthenticateByName":
            let sent = body.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
            return sent?["Pw"] as? String == "demo" ? (200, auth) : (401, "Invalid username or password")
        case "/Shows/NextUp":
            let next = [(66732, 1, 2), (2316, 2, 1)].compactMap { id, s, e in DemoCatalog.title(id).map { episodeItem($0, season: s, number: e) } }
            return (200, ["Items": next, "TotalRecordCount": next.count])
        default: break
        }
        if path.hasPrefix("/Sessions/") || path.hasPrefix("/Users/\(userID)/FavoriteItems/") { return (200, [String: Any]()) }
        if parts.count == 3, parts[0] == "MediaSegments" { return (200, ["Items": [["Type": "Intro", "StartTicks": 50_000_000, "EndTicks": 250_000_000]]]) }
        if parts.count == 3, parts[0] == "Items", parts[2] == "PlaybackInfo" {
            let stream = DemoTransport.sampleStreams[0]
            // Named as a tidy library names its files; the picture is one of Apple's sample streams.
            let file = title(forItemID: parts[1]).map { "\($0.title.replacingOccurrences(of: ":", with: "")) (\($0.year))" } ?? "Sample"
            return (200, ["PlaySessionId": "demo", "MediaSources": [[
                "Id": "ms-\(parts[1])", "Name": file, "Container": "m3u8", "IsRemote": true, "Protocol": "Http",
                "DirectStreamUrl": stream, "Path": "/media/\(file)/\(file).mkv",
                "SupportsDirectPlay": true, "MediaStreams": [
                    ["Type": "Video", "Codec": "h264", "Height": 1080, "Width": 1920, "DisplayTitle": "1080p H264 SDR", "VideoRange": "SDR"],
                    ["Type": "Audio", "Codec": "aac", "Channels": 2, "Language": "eng", "DisplayTitle": "English AAC 2.0", "IsDefault": true],
                ],
            ]]])
        }
        if parts.count == 3, parts[0] == "Shows", let t = title(forItemID: parts[1]) {
            switch parts[2] {
            case "Seasons": return (200, ["Items": seasonItems(t)])
            case "Episodes":
                let seasons = query["Season"].flatMap(Int.init).map { [$0] } ?? Array(1...max(1, t.seasons))
                let episodes = seasons.flatMap { s in (1...episodeCount(t, season: s)).map { episodeItem(t, season: s, number: $0) } }
                return (200, ["Items": episodes])
            default: return nil
            }
        }
        guard parts.count >= 3, parts[0] == "Users", parts[1] == userID else { return nil }
        switch parts[2] {
        case "Views":
            return (200, ["Items": [
                ["Id": "lib-movies", "Name": "Movies", "CollectionType": "movies", "ImageTags": ["Primary": "lm"]],
                ["Id": "lib-shows", "Name": "Shows", "CollectionType": "tvshows", "ImageTags": ["Primary": "ls"]],
            ]])
        case "Items" where parts.count == 3:
            return (200, items(query))
        case "Items" where parts.count == 4 && parts[3] == "Resume":
            let library = DemoCatalog.seededLibrary()
            let resume: [[String: Any]] = library.progress.compactMap { p in
                guard let t = DemoCatalog.title(p.key.tmdbID) else { return nil }
                if let e = p.episode { return episodeItem(t, season: e.season, number: e.episode, position: p.positionSeconds ?? 0) }
                var movie = listItem(t)
                movie["UserData"] = ["PlaybackPositionTicks": Int64((p.positionSeconds ?? 0) * 10_000_000), "LastPlayedDate": DemoServer.timestamp(p.updatedAt)]
                return movie
            }
            return (200, ["Items": resume, "TotalRecordCount": resume.count])
        case "Items" where parts.count == 4:
            guard let t = title(forItemID: parts[3]) else { return (404, "Not found") }
            return (200, detailItem(t))
        default: return nil
        }
    }

    static func items(_ query: [String: String]) -> [String: Any] {
        var titles = catalogue
        if let ids = query["Ids"] {
            let wanted = Set(ids.split(separator: ",").map(String.init))
            titles = titles.filter { wanted.contains(itemID($0)) }
        }
        if let parent = query["ParentId"] {
            titles = titles.filter { parent == "lib-movies" ? $0.type == .movie : parent == "lib-shows" ? $0.type == .show : true }
        }
        if let types = query["IncludeItemTypes"] {
            titles = titles.filter { types.contains($0.type == .movie ? "Movie" : "Series") }
        }
        if let lookup = query["AnyProviderIdEquals"] {
            let value = lookup.split(separator: ".", maxSplits: 1).last.map(String.init) ?? ""
            titles = titles.filter { String($0.id) == value || $0.imdb == value }
        }
        if let term = query["SearchTerm"]?.lowercased(), !term.isEmpty {
            titles = titles.filter { $0.title.lowercased().contains(term) }
        }
        if query["Filters"] == "IsFavorite" { titles = titles.filter { [155, 1396, 603].contains($0.id) } }
        // "Recently added": a fixed order so screenshots repeat, newest releases first.
        if query["SortBy"] == "DateCreated" { titles.sort { ($0.year, $0.id) > ($1.year, $1.id) } }
        let limited = query["Limit"].flatMap(Int.init).map { Array(titles.prefix($0)) } ?? titles
        return ["Items": limited.enumerated().map { listItem($1, added: $0) }, "TotalRecordCount": limited.count]
    }
}
