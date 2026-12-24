import Foundation

/// What the screen between Play and the film does with a long wait. One that stands still reads as something stuck, and one
/// with nothing new on it reads as twice the time. So the film's own pictures follow each other, its logo lights up from one
/// end to the other, and after a while there is something to read. The website has the same rules in `openingWait.ts`.
public enum OpeningWait {
    /// How much of the logo is lit, of 1, after `seconds`. What has really loaded counts when it is further; between those
    /// steps it goes on by itself, quickly at first and then ever more slowly. It is never all lit before the film is there.
    public static func lit(loaded: Double, after seconds: Double) -> Double {
        guard loaded < 1 else { return 1 }
        let creeping = 0.92 * (1 - exp(-max(0, seconds) / 7))
        return min(0.96, max(loaded, creeping, 0.04))
    }

    /// How long a picture has the screen before the next one fades in over it.
    public static let eachPicture = 3.0

    /// The pictures that follow the title's own artwork, best first, and that artwork again at the end, so they can go round.
    /// Empty when there are no others.
    public static func pictures(_ detail: MediaDetail, artwork: String?) -> [String] {
        let others = (detail.stills ?? []).filter { $0 != artwork }
        guard !others.isEmpty else { return [] }
        return others + [artwork ?? detail.item.backdropPath].compactMap { $0 }
    }

    /// Nothing for the first few seconds: most films are there by then, and words that come and go at once are a distraction.
    static let factsFrom = 4.0
    static let eachFact = 5.0

    /// Which of `count` facts is on show after `seconds`. The last one stays.
    public static func fact(after seconds: Double, count: Int) -> Int? {
        guard count > 0, seconds >= factsFrom else { return nil }
        return min(count - 1, Int((seconds - factsFrom) / eachFact))
    }

    /// Something to read about the title: its tagline, who is in it and who made it. Nothing of what happens in it.
    public static func facts(_ detail: MediaDetail) -> [String] {
        var facts: [String] = []
        if let tagline = detail.tagline?.trimmingCharacters(in: .whitespacesAndNewlines), !tagline.isEmpty { facts.append(tagline) }
        let cast = detail.cast.sorted { $0.order < $1.order }.map(\.name).filter { !$0.isEmpty }.prefix(3)
        if !cast.isEmpty { facts.append("With \(named(Array(cast)))") }
        // A series has creators, and a film a director: the first of the two there is anyone for.
        let makers = [("Creator", "Created by"), ("Director", "Directed by")].lazy.compactMap { role, words -> String? in
            var seen = Set<String>()
            let people = detail.crew.filter { $0.role == role && !$0.name.isEmpty && seen.insert($0.name).inserted }.map(\.name).prefix(2)
            return people.isEmpty ? nil : "\(words) \(named(Array(people)))"
        }
        if let made = makers.first { facts.append(made) }
        return facts
    }

    private static func named(_ names: [String]) -> String {
        names.count < 2 ? names.joined() : names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
    }
}
