import SwiftUI
import FlowKit

/// The followed teams' games in one list (TheSportsDB): what's on and coming, then results.
struct SportsView: View {
    @Environment(AppModel.self) private var model
    @State private var upcoming: [String: [SportsEvent]] = [:]
    @State private var results: [String: [SportsEvent]] = [:]
    /// Teams neither of whose lists could be fetched.
    @State private var failed: Set<String> = []
    @State private var loading = true
    @State private var showTeams = false
    @State private var live = LiveTVStore.shared
    /// Games whose hidden score has been uncovered.
    @State private var revealed: Set<String> = []
    @State private var channelsFor: SportsEvent?
    @State private var playing: Channel?

    /// A score is read with its team, so on a wide screen the page keeps to a column.
    private static let column = 520 * Theme.scale

    private var client: SportsClient { SportsClient(apiKey: model.settings.sports.apiKey, http: model.http) }
    private var teams: [SportsTeam] { model.settings.sports.followedTeams }

    private var games: [SportsEvent] {
        SportsEvent.board(upcoming: teams.flatMap { (upcoming[$0.id] ?? []).prefix(5) },
                          results: teams.flatMap { (results[$0.id] ?? []).prefix(3) })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.l) {
                HStack(spacing: Theme.Space.m) {
                    PageTitle("Sports")
                    if !teams.isEmpty {
                        CircleButton(systemImage: "plus", label: "Teams", size: 44 * Theme.scale, onPage: true) { showTeams = true }
                            // The sign, not the room around it, ends where the scores do.
                            .padding(.trailing, -14 * Theme.scale)
                    }
                }
                .frame(maxWidth: Self.column - 2 * Theme.Space.xs)
                .padding(.horizontal, Theme.Space.gutter)
                .padding(.top, Theme.Space.m)
                if teams.isEmpty {
                    Button("Follow a Team") { showTeams = true }
                        .buttonStyle(GlassButtonStyle(compact: true))
                        .padding(.horizontal, Theme.Space.gutter)
                } else {
                    list
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, Theme.Space.xl)
        }
        .scrollIndicators(.hidden)
        .browsePage("Sports")
        .sheet(isPresented: $showTeams) { TeamSearchView().environment(model) }
        .flowModal(item: $channelsFor) { event in
            GameChannelsView(event: event)
                .switchTint()
                .environment(model)
        }
        .liveChannelCover($playing, epg: live.epg, autoRotate: model.settings.playback.autoRotate)
        .task(id: teams.map(\.id)) { await load() }
    }

    private var list: some View {
        let games = self.games
        let missing = teams.filter { failed.contains($0.id) }
        return VStack(alignment: .leading, spacing: 0) {
            // Said, rather than left to be worked out from a page of old results.
            if !loading, missing.isEmpty, !games.isEmpty, games.allSatisfy(\.isFinished) {
                Text("No upcoming games listed yet.")
                    .font(Theme.Typeface.body)
                    .foregroundStyle(Theme.Palette.muted)
                    .padding(.horizontal, Theme.Space.xs)
                    .padding(.bottom, Theme.Space.m)
            }
            ForEach(games) { event in
                row(event)
                    // Results start after a gap; their scores say what they are.
                    .padding(.top, event.id == games.first(where: \.isFinished)?.id && event.id != games.first?.id ? Theme.Space.xl : 0)
            }
            Group {
                if !missing.isEmpty {
                    VStack(alignment: .leading, spacing: Theme.Space.s) {
                        Text("Couldn't load \(missing.map(\.name).formatted(.list(type: .and))).").foregroundStyle(Theme.Palette.muted)
                        Button("Try Again") { Task { await load() } }.buttonStyle(GlassButtonStyle(compact: true))
                    }
                } else if games.isEmpty {
                    if loading { ProgressView() } else { Text("No games listed at the moment.").foregroundStyle(Theme.Palette.muted) }
                }
            }
            .font(Theme.Typeface.body)
            .padding(.vertical, Theme.Space.s)
            .padding(.horizontal, Theme.Space.xs)
        }
        .frame(maxWidth: Self.column, alignment: .leading)
        .padding(.horizontal, Theme.Space.rowGutter)
    }

    private func load() async {
        let client = self.client
        failed = []
        loading = true
        // Every team at once: one after another, the last of several waited for all the rest.
        await withTaskGroup(of: (String, [SportsEvent]?, [SportsEvent]?).self) { group in
            for team in teams {
                group.addTask {
                    async let next = try? client.nextEvents(teamID: team.id)
                    async let last = try? client.lastEvents(teamID: team.id)
                    return await (team.id, next, last)
                }
            }
            // A failed (or cancelled) request keeps what was already showing.
            for await (id, next, last) in group {
                if let next { upcoming[id] = next }
                if let last { results[id] = last }
                if next == nil, last == nil, !Task.isCancelled { failed.insert(id) }
            }
        }
        guard !Task.isCancelled else { return }
        loading = false
        // A refresh is the moment to notice matches that have just finished.
        await model.announceResults(results.values.flatMap { $0 })
    }

    /// A game: tap and context menu choose play vs. channel picker. A finished one has nothing to watch, so it only uncovers
    /// its score.
    private func row(_ event: SportsEvent) -> some View {
        let hidden = event.isFinished && !model.settings.sports.showScoreSpoilers && !revealed.contains(event.id)
        return Button {
            if event.isFinished { revealed.insert(event.id) } else { open(event, list: model.settings.sports.chooseChannelOnTap) }
        } label: {
            EventRow(event: event, scoreHidden: hidden)
        }
        .buttonStyle(BrowseRowStyle())
        // Apple TV scrolls by what can take focus, so there the last results stay in reach.
        .disabled(event.isFinished && !hidden && !Platform.isTV)
        .contextMenu {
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
                        Text("No IPTV Providers")
                    } description: {
                        Text("Add an M3U or W3U playlist, or an Xtream Codes login, in Settings → Live TV to watch games.")
                    }
                } else if live.loading && live.channels.isEmpty {
                    ProgressView("Loading channels…")
                } else if matches.isEmpty {
                    ContentUnavailableView {
                        Text("No Channels Found")
                    } description: {
                        Text("Nothing in your guide is showing \(event.title) around kick-off.")
                    }
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: Theme.Space.s) {
                            SectionHead("Channels")
                            VStack(spacing: 0) {
                                ForEach(matches, id: \.id) { match in
                                    Button { playing = match.channel } label: {
                                        ChannelRow(channel: match.channel, epg: live.epg, showsLogo: matches.contains { $0.channel.logoURL != nil })
                                    }
                                    .buttonStyle(BrowseRowStyle())
                                }
                            }
                            .padding(.horizontal, Theme.Space.rowGutter)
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

/// A game: when, then a line for each side with its score at the end. The side that lost is muted, so who won is read
/// before the numbers are.
struct EventRow: View {
    let event: SportsEvent
    var scoreHidden = false

    var body: some View {
        TimelineView(.everyMinute) { context in
            HStack(alignment: .firstTextBaseline, spacing: Theme.Space.m) {
                when(now: context.date)
                    .font(Theme.Typeface.facts)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(width: 88 * Theme.scale, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    if let home = event.homeTeam, let away = event.awayTeam {
                        side(home, score: event.homeScore, other: event.awayScore)
                        side(away, score: event.awayScore, other: event.homeScore)
                    } else {
                        Text(event.title).lineLimit(2)
                    }
                }
                .font(Theme.Typeface.rowTitle)
                .frame(maxWidth: .infinity, alignment: .leading)
                if event.isFinished, scoreHidden {
                    Text("Show Score").font(Theme.Typeface.facts).rowInk(Theme.Palette.muted).fixedSize()
                }
            }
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
        .rowInk(lost ? Theme.Palette.muted : Theme.Palette.fg)
    }

    /// "On Now", the day over the time of one to come, and the day alone once it is over.
    @ViewBuilder
    private func when(now: Date) -> some View {
        if event.isUnderWay(now: now) {
            Text("On Now").rowInk(Theme.Palette.red)
        } else if let date = event.date {
            VStack(alignment: .leading, spacing: 2) {
                Text(event.dayName(now: now) ?? "")
                if !event.isFinished { Text(date.formatted(date: .omitted, time: .shortened)) }
            }
            .rowInk(Theme.Palette.muted)
        } else {
            Text("Date to come").rowInk(Theme.Palette.muted)
        }
    }

    private func spoken(now: Date) -> String {
        var parts = [event.title]
        if event.isUnderWay(now: now) {
            parts.append("on now")
        } else if let day = event.dayName(now: now) {
            parts.append(day)
            if let date = event.date, !event.isFinished { parts.append(date.formatted(date: .omitted, time: .shortened)) }
        }
        if event.isFinished {
            if scoreHidden { parts.append("score hidden") } else if let h = event.homeScore, let a = event.awayScore { parts.append("\(h) to \(a)") }
        }
        return parts.joined(separator: ", ")
    }
}

/// The teams you follow, and a search for more. Pressing one follows or unfollows it.
struct TeamSearchView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var teams: [SportsTeam] = []
    /// Listed before a search. One that is unfollowed stays until the sheet closes, so a slip can be undone.
    @State private var known: [SportsTeam] = []
    @State private var searching = false
    @State private var failed = false
    /// The name the list on screen answers, so "no teams" is never said of one still being looked up.
    @State private var answered = ""

    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// What to say when there is no list: how to start, that it didn't work, or that nobody is called that.
    private var message: String? {
        guard !term.isEmpty, teams.isEmpty, !searching else { return nil }
        if term.count < 3 { return "Type at least three letters of a team's name." }
        if failed { return "Couldn't reach TheSportsDB. Check your connection, then try again." }
        return answered == term ? "No teams called “\(term)”." : nil
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(term.isEmpty ? known : teams) { team in
                        let following = model.settings.sports.followedTeams.contains { $0.id == team.id }
                        Button { toggle(team, following: following) } label: {
                            HStack(spacing: Theme.Space.m) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(team.name).font(Theme.Typeface.rowTitle).lineLimit(1)
                                    if let league = team.league ?? team.sport {
                                        Text(league).font(Theme.Typeface.caption).rowInk(Theme.Palette.muted).lineLimit(1)
                                    }
                                }
                                Spacer(minLength: 0)
                                if following { Image(systemName: "checkmark").font(Theme.Typeface.headline) }
                            }
                        }
                        .buttonStyle(BrowseRowStyle())
                        .accessibilityLabel(team.name)
                        .accessibilityAddTraits(following ? .isSelected : [])
                    }
                }
                .padding(.horizontal, Theme.Space.rowGutter)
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
            .navigationTitle("Teams")
            .inlineNavigationTitle()
            .sheetDoneButton { dismiss() }
            .onAppear { known = model.settings.sports.followedTeams }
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

    private func toggle(_ team: SportsTeam, following: Bool) {
        if following {
            model.settings.sports.followedTeams.removeAll { $0.id == team.id }
        } else {
            model.settings.sports.followedTeams.append(team)
            if !known.contains(where: { $0.id == team.id }) { known.append(team) }
        }
    }
}
