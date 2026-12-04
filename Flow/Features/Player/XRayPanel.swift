import SwiftUI
import FlowKit

/// X-Ray for one title or episode: its cast and crew, and who the recent dialogue says is around.
@MainActor
@Observable
final class XRayStore {
    let request: PlaybackRequest
    private(set) var cast: [CastMember] = []
    private(set) var crew: [CastMember] = []
    private(set) var inScene: [CastMember] = []
    private(set) var isLoaded = false
    /// False until there are subtitles to read the scene from: the ones showing, or a file fetched for X-Ray.
    private(set) var readsDialogue = false
    @ObservationIgnored private var dialogue: SubtitleDocument?
    @ObservationIgnored private var fetchedDialogue = false

    init(request: PlaybackRequest) { self.request = request }

    func load(model: AppModel) async {
        defer { isLoaded = true }
        guard let catalog = model.catalog, let id = request.item.ids.tmdb else { return }
        // An episode has its own guest stars on top of the regular cast.
        if request.item.type == .show, let ep = request.episodeRef {
            cast = (try? await catalog.episodeCredits(showID: id, season: ep.season, episode: ep.episode)) ?? []
        }
        let detail = try? await catalog.details(request.item.type, id: id)
        if cast.isEmpty { cast = detail?.cast ?? [] }
        crew = (detail?.crew ?? []).filter { ["Director", "Creator"].contains($0.role) }
    }

    /// Reads the last few minutes of dialogue at the playhead for the characters named in it.
    func update(session: PlaybackSession, model: AppModel) async {
        var document = session.subtitle
        var offset = session.subtitleOffset
        if document == nil {
            await fetchDialogue(model: model)
            document = dialogue
            offset = 0
        }
        readsDialogue = document != nil
        guard let document, !cast.isEmpty else { return }
        let now = session.currentTime
        let found = Array(XRay.mentioned(in: document.lines(from: now - XRay.window, to: now, offset: offset), cast: cast).prefix(8))
        if found.map(\.id) != inScene.map(\.id) {
            withAnimation(Theme.Motion.gentle) { inScene = found }
        }
    }

    /// With no subtitles on screen, one file is fetched quietly, once. Hearing-impaired files are
    /// preferred: their speaker labels ("JESSE:") name whoever is talking.
    private func fetchDialogue(model: AppModel) async {
        guard !fetchedDialogue else { return }
        fetchedDialogue = true
        let providers = model.subtitleProviders()
        guard !providers.isEmpty else { return }
        let languages = TrackSelection.subtitleLanguages(model.settings.subtitles)
        let tracks = await SubtitleSearch.search(providers, request: request, languages: languages.isEmpty ? ["en"] : languages, hearingImpaired: true)
        guard let first = tracks.first, let provider = providers.first(where: { $0.name == first.provider }) else { return }
        dialogue = try? await provider.download(first)
    }
}

/// The X-Ray panel beside the picture: who's in the scene, the cast and crew, and the scenes to jump to.
struct XRayPanel: View {
    let session: PlaybackSession
    var close: () -> Void = {}
    @Environment(AppModel.self) private var model
    @State private var store: XRayStore?
    @State private var selected: CastMember?
    @State private var tab = Tab.cast
    /// Once someone picks a tab, X-Ray stops choosing for them.
    @State private var choseTab = false

    /// Like Prime Video's X-Ray: who's in the scene, everyone in the film, its music, and its scenes.
    private enum Tab: String, CaseIterable, Identifiable {
        case scene = "In Scene", cast = "Cast", music = "Music", scenes = "Scenes"
        var id: String { rawValue }
    }

    private var tabs: [Tab] { Tab.allCases.filter { $0 != .scenes || !session.chapters.isEmpty } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Label("X-Ray", systemImage: "person.crop.rectangle.stack")
                    .font(Theme.Typeface.heading)
                    .foregroundStyle(Theme.Palette.fg)
                Spacer()
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(PlayerButtonStyle())
                .accessibilityLabel("Close X-Ray")
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 10)
            tabBar
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if let store { content(store) } else { ProgressView().frame(maxWidth: .infinity).padding(.top, 40) }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .id(tab)
            }
            .scrollIndicators(.hidden)
        }
        .frame(width: Platform.isPhone ? 300 : 360)
        .frame(maxHeight: .infinity, alignment: .top)
        .playerPanel()
        .environment(\.colorScheme, .dark)
        .task(id: session.request.id) { await reload() }
        .task(id: session.request.id) { await follow() }
        .sheet(item: $selected) { member in
            XRayPersonSheet(member: member).environment(model)
        }
        .onChange(of: selected) { _, member in
            // Reading about someone shouldn't mean missing the scene they're in.
            if member != nil { session.pausePlayback() }
        }
    }

    private var tabBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            // Capsules like the system player's, the current one white.
            HStack(spacing: 8) {
                ForEach(tabs) { option in
                    Button(option.rawValue) {
                        choseTab = true
                        withAnimation(Theme.Motion.snappy) { tab = option }
                    }
                    .buttonStyle(PlayerChipStyle(current: tab == option))
                    .accessibilityAddTraits(tab == option ? .isSelected : [])
                }
            }
            .padding(2)
        }
        .onChange(of: store?.inScene.isEmpty) { _, empty in
            // Opens on whoever's in the scene once X-Ray knows, unless a tab has been picked.
            if empty == false, !choseTab { withAnimation(Theme.Motion.snappy) { tab = .scene } }
        }
    }

    @ViewBuilder
    private func content(_ store: XRayStore) -> some View {
        switch tab {
        case .scene:
            if !store.inScene.isEmpty {
                note("Named in the last few minutes of dialogue")
                ForEach(store.inScene) { member in row(member) }
            } else if store.isLoaded && !store.readsDialogue {
                note("Turn on subtitles, or add a subtitle service in Settings, and X-Ray shows who's in each scene.")
            } else {
                note("No one's been named in the last few minutes.")
            }
        case .cast:
            if store.cast.isEmpty {
                note(store.isLoaded ? "No cast listed for this title." : "Loading…")
            }
            ForEach(store.cast) { member in row(member) }
            if !store.crew.isEmpty {
                SectionLabel("Crew").padding(.top, 8)
                ForEach(store.crew) { member in row(member) }
            }
        case .music:
            music
        case .scenes:
            ForEach(Array(session.chapters.enumerated()), id: \.element.id) { index, chapter in
                Button { session.seek(toChapter: chapter) } label: {
                    HStack(spacing: 12) {
                        Text(TimeFormat.clock(chapter.start))
                            .font(Theme.Typeface.time)
                            .foregroundStyle(Theme.Palette.red)
                            .frame(width: 66, alignment: .leading)
                        Text(chapter.title.isEmpty ? "Chapter \(index + 1)" : chapter.title)
                            .font(Theme.Typeface.body)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(PlayerRowStyle())
            }
        }
    }

    @ViewBuilder
    private var music: some View {
        Button { session.songs.identify(session) } label: {
            HStack(spacing: 12) {
                Image(systemName: "shazam.logo.fill")
                    .font(.system(size: 20))
                    .symbolEffect(.variableColor.iterative, isActive: session.songs.isListening)
                    .frame(width: 44, height: 44)
                    .foregroundStyle(Theme.Palette.onBlue)
                    .background(Theme.Palette.blue)
                Text(session.songs.isListening ? "Listening…" : "Identify Song")
                    .font(Theme.Typeface.headline)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(session.songs.isListening)
        if session.songs.found.isEmpty {
            note("Songs Shazam names while you watch are kept here, each a tap from where it played.")
        }
        ForEach(session.songs.found) { song in
            Button { session.seek(to: song.at) } label: {
                HStack(spacing: 12) {
                    RemoteImage(url: song.item.artworkURL, maxPixel: 200, fallbackTitle: song.title)
                        .frame(width: 44, height: 44)
                        .artworkShape()
                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.title).font(Theme.Typeface.headline).lineLimit(1)
                        Text([song.artist, TimeFormat.clock(song.at)].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(Theme.Typeface.caption).foregroundStyle(Theme.Palette.muted).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PlayerRowStyle())
            .accessibilityHint("Goes back to where it played")
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(Theme.Typeface.caption)
            .foregroundStyle(Theme.Palette.faint)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ member: CastMember) -> some View {
        Button { selected = member } label: { XRayPersonRow(member: member) }
            .buttonStyle(PlayerRowStyle())
    }

    private func reload() async {
        let fresh = XRayStore(request: session.request)
        store = fresh
        await fresh.load(model: model)
        await fresh.update(session: session, model: model)
    }

    /// Keeps "In This Scene" current while the panel is open.
    private func follow() async {
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            guard !Task.isCancelled, let store, store.request.id == session.request.id else { continue }
            await store.update(session: session, model: model)
        }
    }
}

struct XRayPersonRow: View {
    let member: CastMember

    var body: some View {
        HStack(spacing: 12) {
            XRayFace(member: member, size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(member.name).font(Theme.Typeface.headline).lineLimit(1)
                if !member.role.isEmpty {
                    Text(member.role).font(Theme.Typeface.caption).foregroundStyle(Theme.Palette.muted).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.Palette.textTertiary)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(member.role.isEmpty ? member.name : "\(member.name) as \(member.role)")
    }
}

/// A cast member's photo, or their initials in colour.
struct XRayFace: View {
    let member: CastMember
    let size: CGFloat

    var body: some View {
        Group {
            if member.profilePath != nil {
                RemoteImage(url: TMDBImage.url(member.profilePath, size: .profile), maxPixel: 200)
            } else {
                Monogram(name: member.name, fontSize: size * 0.34)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }
}

/// Who someone is, without leaving the film: photo, character, age, a short biography and what else they're in.
struct XRayPersonSheet: View {
    let member: CastMember
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var person: Person?
    @State private var showFullBio = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.l) {
                    HStack(alignment: .center, spacing: Theme.Space.m) {
                        XRayFace(member: member, size: 96 * Theme.scale)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(member.name).font(Theme.Typeface.title)
                            if !member.role.isEmpty {
                                Text(member.role).font(Theme.Typeface.headline).foregroundStyle(Theme.Palette.textSecondary)
                            }
                            if let line = lifeLine { Text(line).font(Theme.Typeface.caption).foregroundStyle(Theme.Palette.textTertiary) }
                        }
                    }
                    if let bio = person?.biography, !bio.isEmpty {
                        Text(bio)
                            .font(Theme.Typeface.body)
                            .foregroundStyle(Theme.Palette.textSecondary)
                            .lineLimit(showFullBio ? nil : 6)
                            .onTapGesture { withAnimation(Theme.Motion.gentle) { showFullBio.toggle() } }
                    }
                    if let credits = person?.credits, !credits.isEmpty {
                        VStack(alignment: .leading, spacing: Theme.Space.s) {
                            Text("Also In").font(Theme.Typeface.sectionTitle).displayTracking()
                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(alignment: .top, spacing: 12) {
                                    ForEach(credits.prefix(20)) { item in
                                        FilmCard(art: .poster(item), strip: model.posterPrint(for: item, runtime: item.runtimeMinutes),
                                                 title: item.title, width: 96 * Theme.scale, spoken: item.title)
                                    }
                                }
                            }
                            .scrollClipDisabled()
                        }
                    } else if person == nil {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                }
                .padding(Theme.Space.gutter)
            }
            .navigationTitle(member.name)
            .inlineNavigationTitle()
            .sheetDoneButton { dismiss() }
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
        .task { person = try? await model.catalog?.person(member.id) }
    }

    /// "Born April 12, 1985 (age 41)" — in UTC, which is how TMDb dates birthdays.
    private var lifeLine: String? {
        guard let born = person?.birthday else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let style = Date.FormatStyle(date: .long, time: .omitted, timeZone: calendar.timeZone)
        let end = person?.deathday ?? Date()
        let age = calendar.dateComponents([.year], from: born, to: end).year ?? 0
        if let died = person?.deathday { return "\(born.formatted(style)) – \(died.formatted(style)) (age \(age))" }
        return "Born \(born.formatted(style)) (age \(age))"
    }
}

#if os(tvOS)
/// X-Ray as a tab in Apple TV's info panel: who's in the scene, then the rest of the cast, as faces five to a row.
struct XRayTVPanel: View {
    let session: PlaybackSession
    let model: AppModel
    let returnToCastTab: () -> Void
    @State private var store: XRayStore?
    @State private var visible = false

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 32, alignment: .top), count: 5)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let store {
                let people = store.inScene + store.cast.filter { member in !store.inScene.contains { $0.id == member.id } }
                if people.isEmpty {
                    Text(store.isLoaded ? "No cast listed for this title." : "Loading…")
                        .font(.system(size: 26)).foregroundStyle(Theme.Palette.textSecondary)
                } else {
                    let firstRow = Set(people.prefix(columns.count).map(\.id))
                    Text(store.inScene.isEmpty ? "Cast" : "In this scene, then the full cast")
                        .font(Theme.Typeface.interface(.semibold, 20 / Theme.scale, .headline))
                        .foregroundStyle(Theme.Palette.textSecondary)
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVGrid(columns: columns, spacing: 28) {
                            ForEach(people.prefix(30)) { member in
                                Button {} label: {
                                    VStack(spacing: 10) {
                                        XRayFace(member: member, size: 170)
                                        // A plain button tints its words blue at rest; the names stay in the panel's text colour.
                                        Text(member.name).font(.system(size: 24, weight: .semibold)).foregroundStyle(Theme.Palette.text).lineLimit(1)
                                        Text(member.role).font(.system(size: 20)).foregroundStyle(Theme.Palette.textSecondary).lineLimit(1)
                                    }
                                    .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.plain)
                                // Up from the first row returns to Cast even if another tab
                                // is physically closer to this column.
                                .onMoveCommand(perform: firstRow.contains(member.id) ? { direction in
                                    if direction == .up { returnToCastTab() }
                                } : nil)
                            }
                        }
                        .padding(.vertical, 24)
                    }
                    .scrollClipDisabled()
                }
            }
        }
        .padding(.horizontal, 80)
        .padding(.vertical, 32)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .task(id: session.request.id) {
            let fresh = XRayStore(request: session.request)
            store = fresh
            await fresh.load(model: model)
        }
        // Only while the tab is showing, so subtitles aren't fetched for a panel nobody opened.
        .task(id: "\(session.request.id)-\(visible)") {
            while visible && !Task.isCancelled {
                if let store { await store.update(session: session, model: model) }
                try? await Task.sleep(nanoseconds: 10_000_000_000)
            }
        }
    }
}
#endif
