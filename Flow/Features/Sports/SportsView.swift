import SwiftUI
import FlowKit

/// Followed teams with upcoming fixtures and recent results (TheSportsDB).
struct SportsView: View {
    @Environment(AppModel.self) private var model
    @State private var upcoming: [String: [SportsEvent]] = [:]
    @State private var results: [String: [SportsEvent]] = [:]
    /// Teams neither of whose lists could be fetched.
    @State private var failed: Set<String> = []
    @State private var showSearch = false
    @State private var live = LiveTVStore.shared
    /// Games whose hidden score has been uncovered.
    @State private var revealed: Set<String> = []
    @State private var channelsFor: SportsEvent?
    @State private var playing: Channel?

    private var client: SportsClient { SportsClient(apiKey: model.settings.sports.apiKey, http: model.http) }

    private var teamsNote: String {
        let count = model.settings.sports.followedTeams.count
        return count == 1 ? "1 team" : "\(count) teams"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.l) {
                BrowseHead("Sports", note: model.settings.sports.followedTeams.isEmpty ? nil : teamsNote)
                if !model.settings.sports.followedTeams.isEmpty {
                    BrowseToolbar {
                        Button { showSearch = true } label: { Label("Follow a Team", systemImage: "plus") }
                            .buttonStyle(GlassButtonStyle(compact: true))
                    }
                }
                if model.settings.sports.followedTeams.isEmpty {
                    BrowseEmpty(title: "No Teams", message: "Follow teams to see their upcoming fixtures and results here.") {
                        Button { showSearch = true } label: { Label("Follow a Team", systemImage: "plus") }
                            .buttonStyle(GlassButtonStyle(compact: true))
                    }
                }
                ForEach(model.settings.sports.followedTeams) { team in
                    teamSection(team)
                }
            }
            .padding(.bottom, Theme.Space.xl)
        }
        .scrollIndicators(.hidden)
        .browsePage("Sports")
        .sheet(isPresented: $showSearch) { TeamSearchView().environment(model) }
        .flowModal(item: $channelsFor) { event in
            GameChannelsView(event: event)
                .switchTint()
                .environment(model)
        }
        .liveChannelCover($playing, epg: live.epg, autoRotate: model.settings.playback.autoRotate)
        .task(id: model.settings.sports.followedTeams.map(\.id)) { await load() }
    }

    /// A team: its badge, name and league as a section header, then fixtures, then recent results.
    private func teamSection(_ team: SportsTeam) -> some View {
        let next = upcoming[team.id] ?? []
        let last = results[team.id] ?? []
        return VStack(alignment: .leading, spacing: Theme.Space.s) {
            HStack(alignment: .center, spacing: Theme.Space.s) {
                TeamBadge(team: team, side: 40 * Theme.scale)
                VStack(alignment: .leading, spacing: 0) {
                    SectionLabel(team.name)
                    if let league = team.league {
                        Text(league).font(Theme.Typeface.facts).foregroundStyle(Theme.Palette.muted).lineLimit(1)
                    }
                }
                Spacer(minLength: Theme.Space.s)
                Button("Unfollow") {
                    model.settings.sports.followedTeams.removeAll { $0.id == team.id }
                }
                .buttonStyle(QuietButtonStyle())
                // The word's right edge lines up with the page's margin, not with the button's own padding.
                .padding(.trailing, -(Theme.Space.m + 2))
                .accessibilityLabel("Unfollow \(team.name)")
            }
            .padding(.horizontal, Theme.Space.gutter)
            VStack(alignment: .leading, spacing: 0) {
                if next.isEmpty && last.isEmpty {
                    if failed.contains(team.id) {
                        VStack(alignment: .leading, spacing: Theme.Space.s) {
                            Text("Couldn't load this team's games. Check your connection, then try again.")
                                .font(Theme.Typeface.body)
                                .foregroundStyle(Theme.Palette.muted)
                            Button("Try Again") { Task { await load() } }.buttonStyle(GlassButtonStyle(compact: true))
                        }
                        .padding(.vertical, Theme.Space.s)
                        .padding(.horizontal, Theme.Space.xs)
                    } else if upcoming[team.id] != nil {
                        Text("No games listed for this team at the moment.")
                            .font(Theme.Typeface.body)
                            .foregroundStyle(Theme.Palette.muted)
                            .padding(.vertical, Theme.Space.s)
                            .padding(.horizontal, Theme.Space.xs)
                    } else {
                        ghosts
                    }
                }
                ForEach(next.prefix(5)) { event in row(event, team: team) }
                if !last.isEmpty {
                    Text("Recent Results")
                        .font(Theme.Typeface.headline)
                        .foregroundStyle(Theme.Palette.muted)
                        .padding(.top, Theme.Space.l)
                        .padding(.bottom, Theme.Space.xxs)
                        .padding(.horizontal, Theme.Space.xs)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(last.prefix(3)) { event in row(event, team: team) }
                }
            }
            .padding(.horizontal, Theme.Space.gutter - Theme.Space.xs)
        }
        .padding(.top, Theme.Space.m)
    }

    /// Two rows' room while a team's games are on the way.
    private var ghosts: some View {
        VStack(spacing: Theme.Space.xs) {
            ForEach(0..<2, id: \.self) { _ in
                RoundedRectangle(cornerRadius: Theme.Radius.artwork, style: .continuous).fill(Theme.Palette.tint1).frame(height: 56 * Theme.scale)
            }
        }
        .padding(.horizontal, Theme.Space.xs)
        .accessibilityElement()
        .accessibilityLabel("Loading games")
    }

    private func load() async {
        let client = self.client
        let teams = model.settings.sports.followedTeams
        failed = []
        // Every team at once: one after another, the last of several waited for all the rest.
        await withTaskGroup(of: (String, [SportsEvent]?, [SportsEvent]?).self) { group in
            for team in teams {
                group.addTask {
                    async let next = try? client.nextEvents(teamID: team.id)
                    async let last = try? client.lastEvents(teamID: team.id)
                    return await (team.id, next, last)
                }
            }
            // A failed (or cancelled) request keeps what was already showing instead of blanking the team.
            for await (id, next, last) in group {
                if let next { upcoming[id] = next }
                if let last { results[id] = last }
                if next == nil, last == nil, !Task.isCancelled { failed.insert(id) }
                // One of the two answered: what it said stands, and the other isn't still on its way.
                if next == nil, last != nil, upcoming[id] == nil { upcoming[id] = [] }
            }
        }
        // A refresh is the moment to notice matches that have just finished.
        await model.announceResults(results.values.flatMap { $0 })
    }

    /// A game: tap and context menu choose play vs. channel picker. A finished one has nothing to watch, so it only uncovers
    /// its score.
    private func row(_ event: SportsEvent, team: SportsTeam) -> some View {
        let hidden = event.isFinished && !model.settings.sports.showScoreSpoilers && !revealed.contains(event.id)
        return Button {
            if event.isFinished { revealed.insert(event.id) } else { open(event, list: model.settings.sports.chooseChannelOnTap) }
        } label: {
            EventRow(event: event, scoreHidden: hidden, knownLeague: team.league)
        }
        .buttonStyle(EventRowButtonStyle())
        // Apple TV scrolls by what can take focus, so there the last results stay in reach.
        .disabled(event.isFinished && !hidden && !Platform.isTV)
        .contextMenu {
            if hidden {
                Button { revealed.insert(event.id) } label: { Label("Reveal Score", systemImage: "eye") }
            }
            if !event.isFinished {
                Button { open(event, list: false) } label: { Label("Play Best Channel", systemImage: "play.fill") }
                Button { open(event, list: true) } label: { Label("Choose Channel", systemImage: "tv") }
            }
        }
    }

    private func open(_ event: SportsEvent, list: Bool) {
        if list { channelsFor = event } else { Task { await playBest(event) } }
    }

    private func playBest(_ event: SportsEvent) async {
        guard !model.settings.liveTV.providers.isEmpty else {
            model.showToast("Add an IPTV provider in Settings → Live TV")
            return
        }
        await live.load(providers: model.settings.liveTV.providers, refreshHours: model.settings.liveTV.epgRefreshHours, http: model.http)
        if let best = SportsChannelMatcher.matches(for: event, channels: live.channels, epg: live.epg).first {
            playing = best.channel
        } else {
            model.showToast("No channel found for \(event.title)")
        }
    }
}

/// The channels carrying one game, best match first.
struct GameChannelsView: View {
    let event: SportsEvent
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var live = LiveTVStore.shared
    @State private var playing: Channel?

    private var matches: [ChannelMatch] { SportsChannelMatcher.matches(for: event, channels: live.channels, epg: live.epg) }

    var body: some View {
        NavigationStack {
            Group {
                let matches = self.matches
                if model.settings.liveTV.providers.isEmpty {
                    ContentUnavailableView {
                        Label("No IPTV Providers", systemImage: "tv.and.mediabox")
                    } description: {
                        Text("Add an M3U playlist or Xtream Codes login in Settings → Live TV to watch games.")
                    }
                } else if live.loading && live.channels.isEmpty {
                    ProgressView("Loading channels…")
                } else if matches.isEmpty {
                    ContentUnavailableView {
                        Label("No Channels Found", systemImage: "sportscourt")
                    } description: {
                        Text("Nothing in your guide is showing \(event.title) around kick-off.")
                    }
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: Theme.Space.s) {
                            SectionHead("Channels", note: event.title)
                            VStack(spacing: 0) {
                                ForEach(matches, id: \.id) { match in
                                    Button { playing = match.channel } label: {
                                        ChannelRow(channel: match.channel, epg: live.epg,
                                                   isFavourite: model.settings.liveTV.favouriteChannelIDs.contains(match.channel.id))
                                    }
                                    .buttonStyle(BrowseRowStyle())
                                }
                            }
                            .padding(.horizontal, Theme.Space.gutter)
                        }
                        .padding(.top, Theme.Space.m)
                        .padding(.bottom, Theme.Space.xl)
                    }
                }
            }
            .navigationTitle(event.title)
            .inlineNavigationTitle()
            .toolbar {
                #if !os(tvOS)
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                #endif
            }
            .task(id: model.settings.liveTV.providers) {
                await live.load(providers: model.settings.liveTV.providers, refreshHours: model.settings.liveTV.epgRefreshHours, http: model.http)
            }
            .liveChannelCover($playing, epg: live.epg, autoRotate: model.settings.playback.autoRotate)
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 420)
        #endif
    }
}

extension View {
    /// The live player over this screen: a sheet on the Mac, full screen elsewhere.
    @ViewBuilder
    func liveChannelCover(_ channel: Binding<Channel?>, epg: EPG, autoRotate: Bool = true) -> some View {
        #if os(macOS)
        sheet(item: channel) { LivePlayerView(channel: $0, epg: epg).darkScope().frame(minWidth: 800, minHeight: 450) }
        #elseif os(iOS)
        rotatingCover(item: channel, startsInLandscape: autoRotate) { LivePlayerView(channel: $0, epg: epg, onClose: $1).darkScope() }
        #else
        fullScreenCover(item: channel) { LivePlayerView(channel: $0, epg: epg).darkScope() }
        #endif
    }
}

private struct EventRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        EventRowChrome(configuration: configuration)
    }
}

private struct EventRowChrome: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.isFocused) private var focused
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        let lit = enabled && (focused || hovering || configuration.isPressed)
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.icon + Theme.Space.xs, style: .continuous)
        configuration.label
            .environment(\.rowLit, lit)
            .foregroundStyle(lit ? Theme.Palette.onHighlight : Theme.Palette.fg)
            .padding(.vertical, Theme.Space.s)
            .padding(.horizontal, Theme.Space.xs)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(lit ? Theme.Palette.highlight : Color.clear, in: shape)
            .contentShape(shape)
            // From the words' edge to the margin, under the section's own header.
            .overlay(alignment: .bottom) {
                Rectangle().fill(lit ? Color.clear : Theme.Palette.separator).frame(height: Theme.Rule.thin).padding(.horizontal, Theme.Space.xs)
            }
            .modifier(PressFeedback(pressed: configuration.isPressed, scale: 0.99))
            .animation(reduceMotion ? .easeOut(duration: 0.12) : (Platform.isTV ? Theme.Motion.snappySpring : Theme.Motion.hover), value: lit)
            #if !os(tvOS)
            .onHover { hovering = $0 }
            #endif
    }
}

/// A team's badge, or its initials in a tinted circle when the service has none.
struct TeamBadge: View {
    let team: SportsTeam
    let side: CGFloat

    var body: some View {
        if let url = team.badgeURL {
            RemoteImage(url: url, contentMode: .fit)
                .frame(width: side, height: side)
                .accessibilityHidden(true)
        } else {
            PersonPortrait(name: team.name, path: nil, side: side)
        }
    }
}

/// A game as a small scoreboard: its day and time, then a line for each side with its score in a column at the end. The
/// side that lost is muted, so who won is read before the numbers are.
struct EventRow: View {
    let event: SportsEvent
    var scoreHidden = false
    /// The league the section already names, so a row says only when a game is in another one.
    var knownLeague: String?
    @Environment(\.rowLit) private var lit

    private var ink: Color { lit ? Theme.Palette.onHighlight : Theme.Palette.fg }
    private var quiet: Color { lit ? Theme.Palette.onHighlight : Theme.Palette.muted }
    private var league: String? { event.league == knownLeague ? nil : event.league }

    var body: some View {
        TimelineView(.everyMinute) { context in
            HStack(alignment: .center, spacing: Theme.Space.m) {
                when(now: context.date)
                    .frame(width: 88 * Theme.scale, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    if let home = event.homeTeam, let away = event.awayTeam {
                        side(home, score: event.homeScore, other: event.awayScore)
                        side(away, score: event.awayScore, other: event.homeScore)
                    } else {
                        Text(event.title).font(Theme.Typeface.rowTitle).lineLimit(2)
                    }
                    if let league {
                        Text(league).font(Theme.Typeface.caption).foregroundStyle(quiet).lineLimit(1)
                    }
                }
                // On a wide page the scores stay beside the names rather than across the room from them.
                .frame(maxWidth: 360 * Theme.scale, alignment: .leading)
                if event.isFinished, scoreHidden {
                    Label("Show Score", systemImage: "eye.slash")
                        .font(Theme.Typeface.micro)
                        .foregroundStyle(quiet)
                        .padding(.horizontal, 10 * Theme.scale)
                        .padding(.vertical, 5 * Theme.scale)
                        .background(lit ? Theme.Palette.onHighlight.opacity(0.18) : Theme.Palette.tint2, in: Capsule())
                        .fixedSize()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken(now: context.date))
        }
    }

    private func side(_ name: String, score: Int?, other: Int?) -> some View {
        let lost = !scoreHidden && (score ?? 0) < (other ?? 0)
        return HStack(spacing: Theme.Space.s) {
            Text(name).lineLimit(1)
            Spacer(minLength: 0)
            if let score, !scoreHidden { Text("\(score)").monospacedDigit() }
        }
        .font(Theme.Typeface.rowTitle)
        .foregroundStyle(lost ? quiet : ink)
    }

    /// The day over the time; "On Now" while it is being played, and the day alone once it is over.
    @ViewBuilder
    private func when(now: Date) -> some View {
        if let date = event.date {
            let live = event.isUnderWay(now: now)
            VStack(alignment: .leading, spacing: 2) {
                Text(live ? "On Now" : event.dayName(now: now) ?? "")
                    .fontWeight(live ? .semibold : nil)
                    .foregroundStyle(live && !lit ? Theme.Palette.red : quiet)
                if !event.isFinished { Text(date.formatted(date: .omitted, time: .shortened)).foregroundStyle(quiet) }
            }
            .font(Theme.Typeface.facts)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        } else {
            Text("Date to come").font(Theme.Typeface.facts).foregroundStyle(quiet)
        }
    }

    private func spoken(now: Date) -> String {
        var parts = [event.title]
        if event.isUnderWay(now: now) { parts.append("on now") } else if let day = event.dayName(now: now) { parts.append(day) }
        if let date = event.date, !event.isFinished { parts.append(date.formatted(date: .omitted, time: .shortened)) }
        if let league { parts.append(league) }
        if event.isFinished {
            if scoreHidden { parts.append("score hidden") } else if let h = event.homeScore, let a = event.awayScore { parts.append("\(h) to \(a)") }
        }
        return parts.joined(separator: ", ")
    }
}

struct TeamSearchView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var teams: [SportsTeam] = []
    @State private var searching = false
    @State private var failed = false
    /// The name the list on screen answers, so "no teams" is never said of one still being looked up.
    @State private var answered = ""

    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// What to say when there is no list: how to start, that it didn't work, or that nobody is called that.
    private var message: String? {
        guard teams.isEmpty, !searching else { return nil }
        if term.count < 3 { return "Type at least three letters of a team's name." }
        if failed { return "Couldn't reach TheSportsDB. Check your connection, then try again." }
        return answered == term ? "No teams called “\(term)”." : nil
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(teams) { team in
                        let following = model.settings.sports.followedTeams.contains { $0.id == team.id }
                        Button {
                            if !model.settings.sports.followedTeams.contains(where: { $0.id == team.id }) {
                                model.settings.sports.followedTeams.append(team)
                            }
                            dismiss()
                        } label: {
                            HStack(spacing: Theme.Space.m) {
                                TeamBadge(team: team, side: 36 * Theme.scale)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(team.name).font(Theme.Typeface.rowTitle).lineLimit(1)
                                    Text([team.sport, team.league, team.country].compactMap { $0 }.joined(separator: " · "))
                                        .font(Theme.Typeface.caption)
                                        .rowInk(Theme.Palette.muted)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 0)
                                if following {
                                    Label("Following", systemImage: "checkmark").font(Theme.Typeface.facts).rowInk(Theme.Palette.muted)
                                }
                            }
                        }
                        .buttonStyle(BrowseRowStyle())
                    }
                }
                .padding(.horizontal, Theme.Space.gutter)
                .padding(.vertical, Theme.Space.m)
            }
            .overlay {
                if searching { ProgressView() } else if let message {
                    Text(message)
                        .font(Theme.Typeface.body)
                        .foregroundStyle(Theme.Palette.muted)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, Theme.Space.gutter)
                }
            }
            .searchable(text: $query, prompt: "Team name")
            .navigationTitle("Follow a Team")
            .inlineNavigationTitle()
            .sheetDismissButton("Cancel") { dismiss() }
            .task(id: term) {
                failed = false
                guard term.count >= 3 else { teams = []; searching = false; return }
                try? await Task.sleep(nanoseconds: 400_000_000)
                guard !Task.isCancelled else { return }
                searching = true
                let found = try? await SportsClient(apiKey: model.settings.sports.apiKey, http: model.http).searchTeams(term)
                // A newer keystroke owns the list and the spinner now.
                guard !Task.isCancelled else { return }
                teams = found ?? []
                failed = found == nil
                answered = term
                searching = false
            }
        }
    }
}
