import Foundation

/// The top of a title's page, laid out as Home's lead is: the picture's height, the one centred line of facts under the
/// logo, the ratings in equal columns, and the facts on an episode's card. Kept here so the rules are tested.
public enum TitleHead {
    /// The picture's height for a window `viewport` points high (including what runs under the bars). Shorter than Home's
    /// lead, so the ratings, the synopsis and Play follow it on the first screen: half the window on a phone, 16:9 up to 62% on a wide
    /// window, and 64% on Apple TV, where the synopsis and the ratings follow under it.
    public static func height(shape: HeroLead.Shape, width: Double, viewport: Double) -> Double {
        switch shape {
        case .phone: return max(300, viewport * 0.5)
        case .wide: return max(260, min(width * 9 / 16, viewport * 0.62))
        case .tv: return viewport * 0.64
        }
    }

    /// "2024", "Science Fiction, Adventure", "2h47" (or "5 seasons"): the line under the logo. Two genres at most; the
    /// certification is left to its own outlined badge after the line.
    public static func facts(year: Int?, genres: [String], runtimeMinutes: Int?, seasons: Int?) -> [String] {
        var parts: [String] = []
        if let year { parts.append(String(year)) }
        let named = genres.filter { !$0.isEmpty }.prefix(2)
        if !named.isEmpty { parts.append(named.joined(separator: ", ")) }
        if let seasons, seasons > 0 {
            parts.append(seasons == 1 ? "1 season" : "\(seasons) seasons")
        } else if let runtimeMinutes, runtimeMinutes > 0 {
            parts.append(Reel.compactDuration(minutes: runtimeMinutes))
        }
        return parts
    }

    /// The one fact on an episode's card: how long it runs, or, before it has aired, when it will ("Airs Tue 12").
    public static func episodeFact(aired: Bool, runtimeMinutes: Int?, airs: String?) -> String {
        guard aired else { return airs.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? "Not yet aired" }
        guard let runtimeMinutes, runtimeMinutes > 0 else { return "" }
        return Reel.compactDuration(minutes: runtimeMinutes)
    }
}
