import SwiftUI
import FlowKit

extension DetailTextSize {
    /// nil leaves the system's own size alone.
    var dynamicTypeSize: DynamicTypeSize? {
        switch self {
        case .small: return .small
        case .standard: return nil
        case .large: return .xLarge
        case .extraLarge: return .xxxLarge
        }
    }
}

extension View {
    /// Scales a detail screen's text without touching the rest of the app.
    @ViewBuilder
    func detailTextSize(_ size: DetailTextSize) -> some View {
        if let type = size.dynamicTypeSize {
            dynamicTypeSize(type)
        } else {
            self
        }
    }
}

extension AppModel {
    /// With Episode Spoilers off, an aired episode's still and synopsis stay hidden until it's watched.
    func hidesSpoilers(_ show: MediaItem, _ episode: Episode) -> Bool {
        !settings.general.showEpisodeSpoilers
            && (episode.airDate ?? .distantFuture) <= Date()
            && !isEpisodeWatched(show, episode.ref)
    }
}


// MARK: - Index pieces shared by the title, person and collection pages

extension Theme.Typeface {
    /// A small muted caption above a value: mono semibold, uppercase when set with `detailCaps()`.
    static var detailKey: Font { custom(Theme.Face.monoSemiBold, 12, .caption) }
    /// A big Plex Sans numeral: a rating, an episode number, a resolution.
    static func detailNumeral(_ size: CGFloat) -> Font { custom(Theme.Face.sans, size, .title).monospacedDigit() }
}

extension View {
    /// Mono capitals with the website's tracking (.08em by default) at a font size of `size`.
    func detailCaps(_ em: CGFloat = 0.08, size: CGFloat = 12) -> some View {
        textCase(.uppercase).tracking(em * size * Theme.scale)
    }
}

/// True while the cell it is in is hovered, focused or pressed: text inside draws on-blue, because the cell's fill is blue.
private struct CellLitKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    var cellLit: Bool {
        get { self[CellLitKey.self] }
        set { self[CellLitKey.self] = newValue }
    }
}

/// A cell of a ruled grid, or a row of a ruled list: no chrome of its own (the grid draws the lines), and the whole cell
/// turns blue while hovered, focused (Apple TV) or pressed. Its content reads `cellLit` to swap muted and red text for
/// on-blue, since neither has contrast on the blue.
struct RuledCellStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        RuledCellBody(configuration: configuration)
    }
}

private struct RuledCellBody: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.isFocused) private var focused
    @State private var hovering = false

    var body: some View {
        let lit = focused || hovering || configuration.isPressed
        configuration.label
            .environment(\.cellLit, lit)
            .foregroundStyle(lit ? Theme.Palette.onBlue : Theme.Palette.fg)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(lit ? Theme.Palette.blue : Color.clear)
            .contentShape(Rectangle())
            .animation(Theme.Motion.hover, value: lit)
            #if !os(tvOS)
            .onHover { hovering = $0 }
            #endif
    }
}

/// The page's name, set as the website sets it: giant, uppercase, Archivo, tight. A longer title steps down, and one
/// with a long word steps down until the word fits on a line, so a word is never broken in two.
struct GiantTitle: View {
    let text: String
    /// The page's width, once it is known.
    var width: CGFloat = 0

    /// In points as drawn (Apple TV's scale included).
    private var pixels: CGFloat {
        let base = Theme.Typeface.giantSize * Theme.scale
        let page = width > 0 ? width : (Platform.isPhone ? 390 : 800)
        let usable = page - 2 * Theme.Space.gutter
        let longest = CGFloat(text.split(separator: " ").map(\.count).max() ?? 1)
        let count = text.count
        let byLength: CGFloat = count <= 14 ? 1 : count <= 24 ? 0.8 : 0.62
        // Archivo capitals run about 0.7 em wide.
        let byWord = usable / (0.7 * max(longest, 1))
        return max(base * 0.4, min(base * byLength, byWord))
    }

    var body: some View {
        let px = pixels
        Text(text)
            .font(Theme.Typeface.custom(Theme.Face.archivo, px / Theme.scale, .largeTitle))
            .textCase(.uppercase)
            .tracking(-0.03 * px)
            // The website sets it at 0.84 line height; a negative spacing pulls wrapped lines together.
            .lineSpacing(-0.14 * px)
            .foregroundStyle(Theme.Palette.fg)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

/// The facts under a title as one mono line of capitals, a thin rule between the parts.
struct TitleFactsLine: View {
    let parts: [String]

    var body: some View {
        FactsFlow(gap: Theme.Space.s, lineSpacing: Theme.Space.xxs) {
            ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                if index > 0 {
                    Rectangle().fill(Theme.Palette.rule).frame(width: Theme.Rule.thin, height: 14 * Theme.scale)
                }
                Text(part)
                    .font(Theme.Typeface.control)
                    .detailCaps(0.08, size: 13)
                    .foregroundStyle(Theme.Palette.fg)
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(parts.joined(separator: ", "))
    }
}

/// Lays out [text, divider, text, divider, text...] in lines, keeping a divider only between two texts on the same line:
/// one that would end or begin a line is parked out of sight, so a wrapped facts line never shows a dangling "|".
struct FactsFlow: Layout {
    var gap: CGFloat
    var lineSpacing: CGFloat

    /// Indices of the texts (even positions) on each line.
    private func lines(_ subviews: Subviews, width: CGFloat) -> [[Int]] {
        var lines: [[Int]] = [[]]
        var x: CGFloat = 0
        for i in stride(from: 0, to: subviews.count, by: 2) {
            let w = subviews[i].sizeThatFits(.unspecified).width
            let divider = i > 0 ? subviews[i - 1].sizeThatFits(.unspecified).width + gap * 2 : 0
            if !lines[lines.count - 1].isEmpty, x + divider + w > width {
                lines.append([])
                x = 0
            }
            x += (lines[lines.count - 1].isEmpty ? 0 : divider) + w
            lines[lines.count - 1].append(i)
        }
        return lines
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let lines = lines(subviews, width: proposal.width ?? .infinity)
        let height = lines.reduce(CGFloat(0)) { $0 + ($1.map { subviews[$0].sizeThatFits(.unspecified).height }.max() ?? 0) } + lineSpacing * CGFloat(max(0, lines.count - 1))
        let widest = lines.map { line in
            line.enumerated().reduce(CGFloat(0)) { sum, entry in
                sum + subviews[entry.element].sizeThatFits(.unspecified).width
                    + (entry.offset > 0 ? subviews[entry.element - 1].sizeThatFits(.unspecified).width + gap * 2 : 0)
            }
        }.max() ?? 0
        return CGSize(width: proposal.width.map { min($0, widest) } ?? widest, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        // Every divider starts parked; the ones between two texts on a line are brought in as the line is placed.
        for i in stride(from: 1, to: subviews.count, by: 2) {
            subviews[i].place(at: CGPoint(x: -10_000, y: -10_000), proposal: .unspecified)
        }
        for line in lines(subviews, width: bounds.width) {
            let sizes = line.map { subviews[$0].sizeThatFits(.unspecified) }
            let lineHeight = sizes.map(\.height).max() ?? 0
            var x = bounds.minX
            for (n, i) in line.enumerated() {
                if n > 0 {
                    let divider = subviews[i - 1].sizeThatFits(.unspecified)
                    x += gap
                    subviews[i - 1].place(at: CGPoint(x: x, y: y + (lineHeight - divider.height) / 2), proposal: ProposedViewSize(divider))
                    x += divider.width + gap
                }
                subviews[i].place(at: CGPoint(x: x, y: y + (lineHeight - sizes[n].height) / 2), proposal: ProposedViewSize(sizes[n]))
                x += sizes[n].width
            }
            y += lineHeight + lineSpacing
        }
    }
}

/// A page head: the giant title, then its facts line between a thin rule and the 2px rule that closes the head. The
/// rules run edge to edge; the text keeps the page's margin.
struct PageHead: View {
    let title: String
    var facts: [String] = []
    var width: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            GiantTitle(text: title, width: width)
                .padding(.horizontal, Theme.Space.gutter)
                .padding(.bottom, Theme.Space.m)
            if !facts.isEmpty {
                RuleLine(thin: true)
                TitleFactsLine(parts: facts)
                    .padding(.horizontal, Theme.Space.gutter)
                    .padding(.vertical, Theme.Space.s)
            }
            RuleLine()
        }
    }
}

/// A section of a page: its title as a shelf's title is set (Plex Sans semibold, a muted note at its right), then its
/// content. No rule above it: the page's one section gap separates them. A row that scrolls sideways takes
/// `paddedContent: false` and sets its own margin.
struct RuledSection<Content: View>: View {
    let title: String
    var note: String?
    var paddedContent = true
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            SectionHeader<Route>(title, note: note)
            if paddedContent {
                content.padding(.horizontal, Theme.Space.gutter)
            } else {
                content
            }
        }
    }
}

/// Cells in rows that share 1px rules. `framed` draws the grid's own left and right edges under a thin top rule (About,
/// Cast); unframed leaves the sides open under the 2px rule (the ratings). Each cell gets the full height of its row
/// and its column's number.
struct RuledGrid<Item, Cell: View>: View {
    let items: [Item]
    let columns: Int
    var framed = true
    let cell: (Item, Int) -> Cell

    init(items: [Item], columns: Int, framed: Bool = true, @ViewBuilder cell: @escaping (Item, Int) -> Cell) {
        self.items = items
        self.columns = max(columns, 1)
        self.framed = framed
        self.cell = cell
    }

    private var rows: [[Item]] {
        stride(from: 0, to: items.count, by: columns).map { Array(items[$0..<min($0 + columns, items.count)]) }
    }

    var body: some View {
        let rows = rows
        VStack(spacing: 0) {
            ForEach(rows.indices, id: \.self) { r in
                HStack(spacing: 0) {
                    ForEach(0..<columns, id: \.self) { c in
                        if c < rows[r].count {
                            cell(rows[r][c], c)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                                .overlay(alignment: .leading) {
                                    // Between cells (and, when framed, at the grid's left edge).
                                    if c > 0 || framed { Rectangle().fill(Theme.Palette.rule).frame(width: Theme.Rule.thin) }
                                }
                        } else {
                            Color.clear.frame(maxWidth: .infinity)
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .ruledRow()
            }
        }
        .overlay(alignment: .top) {
            Rectangle().fill(Theme.Palette.rule).frame(height: framed ? Theme.Rule.thin : Theme.Rule.heavy)
        }
        .overlay(alignment: .trailing) {
            if framed { Rectangle().fill(Theme.Palette.rule).frame(width: Theme.Rule.thin) }
        }
    }
}

extension Platform {
    /// How many cells a ruled grid of ordinary width has per row: a phone is too narrow for three names side by
    /// side, so it gets two; everything wider three.
    static var ruledColumns: Int { isPhone ? 2 : 3 }
}

/// Everything factual about a title in one ruled grid at the foot of its page: the essentials (release, runtime,
/// seasons, director, rating) always, the rest (status, language, country, money, companies, network) when
/// Settings → General → About is on.
struct AboutSection: View {
    let detail: MediaDetail
    var essentialsOnly = false
    var airDatesInLocalTimeZone = true

    private var rows: [(label: String, value: String)] {
        var rows: [(label: String, value: String)] = []
        let item = detail.item
        if let date = item.releaseDate {
            rows.append((item.type == .movie ? "Released" : "First Aired", AirDateFormatting.string(for: date, localTimeZone: airDatesInLocalTimeZone)))
        }
        if let runtime = item.runtimeMinutes, runtime > 0 { rows.append(("Runtime", TimeFormat.runtime(runtime))) }
        if let seasons = detail.numberOfSeasons { rows.append(("Seasons", String(seasons))) }
        let directors = detail.crew.filter { $0.role == "Director" || $0.role == "Creator" }.map(\.name)
        if !directors.isEmpty { rows.append((item.type == .movie ? (directors.count > 1 ? "Directors" : "Director") : "Created By", directors.joined(separator: ", "))) }
        if let certification = item.certification, !certification.isEmpty { rows.append(("Rated", certification)) }
        guard !essentialsOnly else { return rows }
        if let status = detail.item.status, !status.isEmpty { rows.append(("Status", Self.statusLabel(status))) }
        if let lang = detail.item.originalLanguage, !lang.isEmpty {
            rows.append(("Original Language", Locale.current.localizedString(forLanguageCode: lang) ?? lang))
        }
        let countries = (detail.originCountries ?? []).map { Locale.current.localizedString(forRegionCode: $0) ?? $0 }
        if !countries.isEmpty { rows.append((countries.count > 1 ? "Countries" : "Country", countries.joined(separator: ", "))) }
        if let budget = detail.budget, budget > 0 { rows.append(("Budget", CompactMoney.string(budget))) }
        if let revenue = detail.revenue, revenue > 0 { rows.append(("Revenue", CompactMoney.string(revenue))) }
        if let companies = detail.productionCompanies, !companies.isEmpty { rows.append(("Production", companies.joined(separator: ", "))) }
        if !detail.networks.isEmpty { rows.append((detail.networks.count > 1 ? "Networks" : "Network", detail.networks.joined(separator: ", "))) }
        return rows
    }

    var isEmpty: Bool { rows.isEmpty }

    /// TMDb says "Returning Series"; the row's label already says it's a show.
    static func statusLabel(_ status: String) -> String {
        status == "Returning Series" ? "Returning" : status
    }

    /// Name over value in even columns, with no lines: the space between them does the dividing.
    var body: some View {
        RuledSection(title: "About") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Theme.Space.l, alignment: .topLeading), count: Platform.ruledColumns),
                      alignment: .leading, spacing: Theme.Space.m) {
                ForEach(rows.indices, id: \.self) { index in
                let row = rows[index]
                VStack(alignment: .leading, spacing: 4) {
                    Text(row.label)
                        .font(Theme.Typeface.detailKey)
                        .detailCaps(0.08)
                        .foregroundStyle(Theme.Palette.muted)
                    Text(row.value)
                        .font(Theme.Typeface.body)
                        .foregroundStyle(Theme.Palette.fg)
                        .multilineTextAlignment(.leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

/// What viewers on TMDB and Trakt wrote, as ruled cards that open to the full text.
struct ReviewsSection: View {
    let reviews: [Review]
    let textSize: DetailTextSize
    @State private var selected: Review?

    private var cardWidth: CGFloat { 320 * Theme.scale }

    private var sources: String {
        Array(Set(reviews.map(\.source.name))).sorted().joined(separator: " & ")
    }

    var body: some View {
        RuledSection(title: "Reviews", note: "From \(sources)", paddedContent: false) {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: Platform.isTV ? 44 : Theme.Space.s) {
                    ForEach(reviews) { review in
                        Button { selected = review } label: { ReviewCard(review: review).frame(width: cardWidth) }
                            .buttonStyle(CardButtonStyle())
                    }
                }
                .padding(.horizontal, Theme.Space.gutter)
                .padding(.vertical, Platform.isTV ? 24 : 2)
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollClipDisabled()
            .pagingArrows(ids: reviews.map(\.id), itemWidth: cardWidth + Theme.Space.card)
        }
        .sheet(item: $selected) { review in
            ReviewSheet(review: review).detailTextSize(textSize)
        }
    }
}

/// One review as a card of a fixed size: the byline at one height, then five lines of the text whether it fills them or
/// not, so a row of reviews is a row of equal boxes. The whole text opens in a sheet.
struct ReviewCard: View {
    let review: Review

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            ReviewByline(review: review)
            Text(review.text)
                .font(Theme.Typeface.reading)
                .foregroundStyle(Theme.Palette.fg)
                .lineLimit(5, reservesSpace: true)
                .lineSpacing(3)
                .multilineTextAlignment(.leading)
        }
        .padding(Theme.Space.m)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Theme.Palette.bg)
        .ruleFrame(width: Theme.Rule.thin)
        .contentShape(Rectangle())
    }
}

/// Initial, author, source and date, with the score and spoiler tags beside them.
private struct ReviewByline: View {
    let review: Review

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Space.s) {
            Text(String(review.author.prefix(1)).uppercased())
                .font(Theme.Typeface.heading)
                .foregroundStyle(Theme.Palette.red)
                .frame(width: 36 * Theme.scale, height: 36 * Theme.scale)
                .overlay(Rectangle().strokeBorder(Theme.Palette.rule, lineWidth: Theme.Rule.thin))
                // The author's name follows; their initial on its own says nothing.
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(review.author)
                    .font(Theme.Typeface.custom(Theme.Face.sans, 17, .headline))
                    .textCase(.uppercase)
                    .lineLimit(1)
                Text(meta)
                    .font(Theme.Typeface.facts)
                    .detailCaps()
                    .foregroundStyle(Theme.Palette.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 4) {
                // A byline is as tall as its initial, with or without a score and a spoiler tag beside it.
                if let rating = review.rating {
                    Text("\(rating)/10")
                        .font(Theme.Typeface.detailNumeral(20))
                        .foregroundStyle(Theme.Palette.red)
                        .accessibilityLabel("Rated \(rating) out of 10")
                }
                if review.spoiler {
                    Text("Spoilers")
                        .font(Theme.Typeface.micro)
                        .detailCaps(0.08, size: 11)
                        .foregroundStyle(Theme.Palette.warn)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .overlay(Rectangle().strokeBorder(Theme.Palette.warn, lineWidth: Theme.Rule.thin))
                }
            }
        }
        .frame(height: 44 * Theme.scale, alignment: .top)
    }

    private var meta: String {
        guard let date = review.date else { return review.source.name }
        return "\(review.source.name) · \(date.formatted(date: .abbreviated, time: .omitted))"
    }
}

struct ReviewSheet: View {
    let review: Review
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    ReviewByline(review: review)
                    RuleLine()
                    Text(review.text)
                        .font(Theme.Typeface.reading)
                        .lineSpacing(5)
                        .multilineTextAlignment(.leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Theme.Space.m)
            }
            .background(Theme.Palette.bg)
            .flowPageTitle("Review")
            .inlineNavigationTitle()
            .sheetDismissButton("Close") { dismiss() }
        }
        .presentationDetents([.medium, .large])
    }
}

/// The scores chosen in Settings → Metadata → Ratings Shown, in that order, as one even row: each the service's mark and
/// its score side by side, in equal columns with no boxes, so every score lines up with the next whatever its length. More
/// than a line holds share their lines evenly (`TitleHead.ratingColumns`). Tapping one opens that site's page for the title
/// when Tap a Rating is on. A custom icon pack (Settings) replaces the marks.
struct RatingsRow: View {
    let ratings: Ratings
    /// The title, so a score can open its site's page when Tap a Rating is on.
    var item: MediaItem?
    /// Centred under a phone's logo; from the leading edge in a wide page's column.
    var centered = true
    /// One evenly spaced line of marks and scores, as Apple TV sets them before the year and genres, instead of columns.
    var inline = false
    @Environment(AppModel.self) private var model

    private var metadata: MetadataSettings { model.settings.metadata }
    /// Only while a pack URL is set, so clearing the field brings the plain marks straight back.
    private var iconPack: RatingIconPack? { metadata.ratingIconPackURL == nil ? nil : model.ratingIconPack }

    /// The sources with a score for this title, in the order chosen.
    private var shown: [RatingSource] { metadata.ratingsShown.filter { text(for: $0) != nil } }
    /// A phone holds four to a line; everything else all seven.
    private var perLine: Int { Platform.isPhone ? 4 : 7 }

    var body: some View {
        let sources = shown
        if inline {
            HStack(spacing: Theme.Space.s) {
                ForEach(sources) { source in score(source) }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Ratings")
            .task(id: metadata.ratingIconPackURL) { await model.loadRatingIconPack() }
        } else {
            columns(sources)
        }
    }

    private func columns(_ sources: [RatingSource]) -> some View {
        let columns = TitleHead.ratingColumns(count: sources.count, perLine: perLine)
        // A column is as wide as the widest score needs and no wider on a wide page, so a short row doesn't spread across it.
        let width: CGFloat? = Platform.isPhone ? nil : 112 * Theme.scale
        return LazyVGrid(columns: Array(repeating: GridItem(width.map { .fixed($0) } ?? .flexible(), spacing: 0), count: columns),
                  alignment: centered ? .center : .leading, spacing: Theme.Space.xs) {
            ForEach(sources) { source in score(source) }
        }
        .frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Ratings")
        .task(id: metadata.ratingIconPackURL) { await model.loadRatingIconPack() }
    }

    @ViewBuilder
    private func score(_ source: RatingSource) -> some View {
        if let value = text(for: source) {
            if let link = reviewsURL(for: source) {
                Button { model.openExternally(link) } label: { RatingCell(source: source, value: value, icon: iconPack?[source], centered: centered, inline: inline) }
                    .buttonStyle(RuledCellStyle())
                    .accessibilityHint("Opens \(source.title)")
            } else {
                RatingCell(source: source, value: value, icon: iconPack?[source], centered: centered, inline: inline)
            }
        }
    }

    /// Nil when the source has no score for this title (MyAnimeList never does: Marquee has no score source for it).
    private func text(for source: RatingSource) -> String? {
        switch source {
        case .imdb: return ratings.imdb.map { String(format: "%.1f", $0) }
        case .tomatometer: return ratings.rottenTomatoes.map { "\($0)%" }
        case .popcornmeter: return ratings.popcorn.map { "\($0)%" }
        case .metacritic: return ratings.metacritic.map { "\($0)" }
        case .tmdb: return ratings.tmdb.flatMap { $0 > 0 ? String(format: "%.1f", $0) : nil }
        case .letterboxd: return ratings.letterboxd.map { String(format: "%.1f", $0) }
        case .trakt: return ratings.trakt.map { "\($0)%" }
        case .mal: return nil
        }
    }

    /// Apple TV can't open web pages.
    private func reviewsURL(for source: RatingSource) -> URL? {
        #if os(tvOS)
        return nil
        #else
        guard metadata.tapRatingOpensReviews, let item else { return nil }
        return RatingLinks.url(for: source, item: item)
        #endif
    }
}

/// One score: the service's mark, then the number in red Plex Sans, on one line at one height.
private struct RatingCell: View {
    let source: RatingSource
    let value: String
    let icon: URL?
    /// Centred in its column under a phone's logo; from the column's leading edge on a wide page, so the first score
    /// starts on the same edge as the words above and below it.
    var centered = true
    /// Only as wide as the mark and score, in a line rather than a column.
    var inline = false
    @Environment(\.cellLit) private var lit

    private var markHeight: CGFloat { (Platform.isPhone ? 15 : 17) * Theme.scale }

    var body: some View {
        HStack(alignment: .center, spacing: 6 * Theme.scale) {
            Group {
                if let icon {
                    RemoteImage(url: icon, contentMode: .fit, maxPixel: 96)
                        .frame(width: 24 * Theme.scale, height: markHeight)
                } else {
                    // Simple Icons marks (scripts/make-rating-marks.mjs), template images so they take the text colour.
                    Image("Rating-\(source.rawValue)")
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 26 * Theme.scale, maxHeight: markHeight)
                        .foregroundStyle(lit ? Theme.Palette.onBlue : Theme.Palette.fg)
                }
            }
            .accessibilityHidden(true)
            Text(value)
                .font(Theme.Typeface.detailNumeral(Platform.isPhone ? 17 : 19))
                .foregroundStyle(lit ? Theme.Palette.onBlue : Theme.Palette.red)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: inline ? nil : .infinity, alignment: centered ? .center : .leading)
        .frame(height: 36 * Theme.scale)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(source.spokenScore(value))
    }
}

extension View {
    /// A light tap when a toggle flips (iOS 17+).
    @ViewBuilder
    func sensoryFeedbackIfAvailable<T: Equatable>(_ trigger: T) -> some View {
        #if os(iOS)
        sensoryFeedback(.selection, trigger: trigger)
        #else
        self
        #endif
    }
}

/// The streaming services, rentals and stores carrying the title in the viewer's region, as a ruled grid: a row for each
/// way to watch, a bordered logo for each service.
struct WhereToWatch: View {
    let availability: Availability
    @Environment(AppModel.self) private var model

    private var rows: [(kind: Availability.Kind, providers: [WatchProvider])] {
        let offers = availability.offers
        return [Availability.Kind.stream, .free, .rent, .buy].compactMap { kind in
            let list = offers.filter { $0.kind == kind }.map(\.provider)
            return list.isEmpty ? nil : (kind, list)
        }
    }

    /// Each way to watch as a small muted name over its services' logos, with no lines between them.
    var body: some View {
        RuledSection(title: "Where to Watch", note: "Data from JustWatch") {
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                ForEach(rows, id: \.kind) { row in
                    VStack(alignment: .leading, spacing: Theme.Space.xs) {
                        kindLabel(row.kind)
                        services(row.providers, kind: row.kind)
                    }
                }
            }
        }
    }

    private func kindLabel(_ kind: Availability.Kind) -> some View {
        Text(kind.label)
            .font(Theme.Typeface.detailKey)
            .detailCaps(0.08)
            .foregroundStyle(Theme.Palette.muted)
    }

    private func services(_ providers: [WatchProvider], kind: Availability.Kind) -> some View {
        WrappingRow(spacing: Theme.Space.xs, lineSpacing: Theme.Space.xs) {
            ForEach(providers, id: \.providerId) { provider in tile(provider, kind: kind) }
        }
        .padding(.vertical, Platform.isTV ? Theme.Space.xs : 0)
    }

    private func tile(_ provider: WatchProvider, kind: Availability.Kind) -> some View {
        Button {
            #if !os(tvOS)
            if let link = availability.link { model.openExternally(link) }
            #endif
        } label: {
            RemoteImage(url: TMDBImage.url(provider.logoPath, size: .posterSmall), maxPixel: 160, fallbackTitle: provider.providerName)
                .frame(width: 56 * Theme.scale, height: 56 * Theme.scale)
                .clipped()
        }
        .buttonStyle(CardButtonStyle())
        .accessibilityLabel("\(provider.providerName), \(kind.label)")
    }
}
