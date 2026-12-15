import SwiftUI
import FlowKit

/// A person: a round photo (initials in a tinted circle when TMDB has none), the name in the page-title style with a mono
/// facts line, a serif biography, then what they are known for and everything they have been in, each under a section
/// header.
struct PersonView: View {
    let personID: Int
    let name: String
    @Environment(AppModel.self) private var model
    @State private var person: Person?
    @State private var failed = false
    @State private var expanded = false
    @State private var filter: MediaType?
    @State private var width: CGFloat = Platform.isPhone ? 0 : 1200

    /// The portrait beside the biography once there is room for both.
    private var sideBySide: Bool { Platform.isTV || width >= 600 }

    var body: some View {
        if model.metadataSource.hasDiscovery { page } else {
            NeedsTMDBView(title: name,
                          line: "People's pages and filmographies come from TMDB. Add a free key in Settings → Metadata to see them.")
        }
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xl) {
                head
                    .padding(.top, Theme.Space.l)
                // Apple TV sets it in the head, beside the photo.
                if !Platform.isTV, let bio = person?.biography, !bio.isEmpty {
                    biography(bio).padding(.horizontal, Theme.Space.gutter)
                }
                if let credits = person?.credits, !credits.isEmpty {
                    // A short career is already all on show below: a Known For row would repeat it.
                    if credits.count > 6 {
                        RuledSection(title: "Known For", paddedContent: false) {
                            PosterRow(items: Array(credits.prefix(12)), context: "known-\(personID)", alwaysYear: true)
                        }
                    }
                    RuledSection(title: "Filmography", paddedContent: false) {
                        VStack(alignment: .leading, spacing: Theme.Space.m) {
                            if credits.contains(where: { $0.type == .movie }) && credits.contains(where: { $0.type == .show }) {
                                typeTabs.padding(.horizontal, Theme.Space.gutter)
                            }
                            PosterGrid(items: sorted(credits), context: "filmography-\(personID)", alwaysYear: true)
                        }
                    }
                } else if person == nil {
                    if failed {
                        BrowseEmpty(title: "Couldn't Load This Person", message: "Check your connection, then try again.") {
                            Button("Try Again") { Task { await load() } }.buttonStyle(GlassButtonStyle(compact: true))
                        }
                    } else {
                        PosterGridPlaceholder()
                    }
                } else {
                    VStack(alignment: .leading, spacing: Theme.Space.xs) {
                        Text("No Credits Yet").font(Theme.Typeface.title)
                        Text("TMDB doesn't list any films or shows for this person.").font(Theme.Typeface.reading)
                    }
                    .padding(.horizontal, Theme.Space.gutter)
                }
            }
            .padding(.bottom, Theme.Space.xxl)
        }
        .scrollIndicators(.hidden)
        .background(AmbientBackground(url: nil))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { new in
            if abs(new - width) > 0.5 { width = new }
        }
        #if os(tvOS)
        .ignoresSafeArea(.container, edges: .horizontal)
        #else
        // The head already shows the name, so the bar stays empty rather than repeat it a few points above.
        .navigationTitle("")
        .inlineNavigationTitle()
        #endif
        .holdsFocusWhileLoading(person == nil && !failed)
        .task { await load() }
    }

    private func load() async {
        // Coming back from one of their films re-runs this; what is on the page already stays.
        guard person == nil else { return }
        failed = false
        let found = try? await model.catalog?.person(personID)
        guard !Task.isCancelled else { return }
        withAnimation(Theme.Motion.fade) {
            person = found
            failed = found == nil
        }
    }

    /// What they are known for, then the life line.
    private var factParts: [String] {
        guard let person else { return [] }
        return [person.knownFor].compactMap { $0 }.filter { !$0.isEmpty } + lifeParts
    }

    private var typeTabs: some View {
        let options: [(value: MediaType?, title: String)] = [(value: nil, title: "All"), (value: .movie, title: "Movies"), (value: .show, title: "Shows")]
        return SegmentedTabs(options: options, selection: $filter)
    }

    // MARK: Head and biography

    private var portraitSide: CGFloat { (Platform.isPhone ? 112 : Platform.isTV ? 120 : 148) * Theme.scale }

    /// The round photo, then the name and facts: beside it where there is room, under it on a phone.
    @ViewBuilder
    private var head: some View {
        // The disc holds the photo's place until the person has loaded; someone without a photo has no disc.
        let pictured = person == nil || person?.profilePath != nil
        let portrait = PersonPortrait(path: person?.profilePath, side: portraitSide)
        if sideBySide {
            HStack(alignment: .center, spacing: Theme.Space.l) {
                if pictured { portrait }
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    PageHead(title: person?.name ?? name, facts: factParts, width: width)
                        .padding(.leading, -Theme.Space.gutter)
                    // Focus starts on the first film, and the page scrolls to show it: with the biography under the photo,
                    // the person's name was pushed off the top before anyone had read it.
                    if Platform.isTV, let bio = person?.biography, !bio.isEmpty { biography(bio) }
                }
            }
            .padding(.leading, Theme.Space.gutter)
        } else {
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                if pictured { portrait.padding(.horizontal, Theme.Space.gutter) }
                PageHead(title: person?.name ?? name, facts: factParts, width: width)
            }
        }
    }

    /// Eight lines (six on a phone), then More when there is more to read.
    private func biography(_ bio: String) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Text(bio)
                .font(Theme.Typeface.reading)
                .foregroundStyle(Theme.Palette.fg)
                .lineSpacing(5)
                .lineLimit(expanded ? nil : (Platform.isPhone ? 6 : Platform.isTV ? 3 : 8))
                .fixedSize(horizontal: false, vertical: true)
            if bio.count > 280 {
                Button(expanded ? "Show Less" : "Read More") { withAnimation(Theme.Motion.enter) { expanded.toggle() } }
                    .buttonStyle(QuietButtonStyle())
                    // The word lines up with the text above, not with the button's own padding.
                    .padding(.leading, -(Theme.Space.m + 2))
            }
        }
        .frame(maxWidth: 640 * Theme.scale, alignment: .leading)
    }

    /// TMDb gives birthdays as bare days, parsed as midnight UTC; shown in the local zone they'd land a day early west of Greenwich.
    private static let utc: TimeZone = TimeZone(identifier: "UTC") ?? .gmt

    private func day(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .long, time: .omitted, timeZone: Self.utc))
    }

    /// "Born March 3, 1996 (age 28)", the place and "Died ..." as the separate parts of the facts line.
    private var lifeParts: [String] {
        guard let person else { return [] }
        var parts: [String] = []
        if let birthday = person.birthday {
            var born = "Born \(day(birthday))"
            if person.deathday == nil {
                var calendar = Calendar(identifier: .gregorian)
                calendar.timeZone = Self.utc
                // Today's local date, as a UTC day, so the age turns over on the birthday itself.
                let today = calendar.date(from: Calendar.current.dateComponents([.year, .month, .day], from: Date())) ?? Date()
                if let age = calendar.dateComponents([.year], from: birthday, to: today).year { born += " (age \(age))" }
            }
            parts.append(born)
        }
        if let place = person.placeOfBirth { parts.append(place) }
        if let death = person.deathday { parts.append("Died \(day(death))") }
        return parts
    }

    private func sorted(_ credits: [MediaItem]) -> [MediaItem] {
        let filtered = filter.map { t in credits.filter { $0.type == t } } ?? credits
        return filtered.sorted { ($0.releaseDate ?? .distantPast) > ($1.releaseDate ?? .distantPast) }
    }
}
