import SwiftUI
import FlowKit

struct ShelvesSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var editing: ShelfConfig?
    @State private var addingDiscover = false
    @State private var addingList = false
    /// Shelves read from the clipboard, awaiting confirmation before they replace the current ones.
    @State private var importedShelves: [ShelfConfig]?

    var body: some View {
        @Bindable var model = model
        FilmList {
            Section {
                ForEach($model.settings.shelves) { $shelf in
                    #if os(tvOS)
                    Toggle(isOn: $shelf.enabled) {
                        HStack {
                            Image(systemName: icon(shelf.source)).foregroundStyle(.secondary).frame(width: 24)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(shelf.title)
                                Text(subtitle(shelf.source)).font(Theme.Typeface.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .contextMenu { rowMenu(shelf) }
                    #else
                    HStack {
                        Image(systemName: icon(shelf.source)).foregroundStyle(Theme.Palette.muted).frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(shelf.title)
                            Text(subtitle(shelf.source)).font(Theme.Typeface.caption).foregroundStyle(Theme.Palette.muted)
                        }
                        Spacer()
                        Toggle("", isOn: $shelf.enabled).labelsHidden()
                    }
                    .contextMenu { rowMenu(shelf) }
                    #endif
                }
                .onMove { model.settings.shelves.move(fromOffsets: $0, toOffset: $1) }
                .onDelete { offsets in
                    let removable = offsets.filter { !isBuiltIn(model.settings.shelves[$0]) }
                    model.settings.shelves.remove(atOffsets: IndexSet(removable))
                }
            } header: {
                FilmSectionHeader("Home Shelves")
            } footer: { FilmFooter {
                #if os(tvOS)
                Text("Select a row to turn it on or off, or move it up or down.")
                #else
                Text("Turn rows on or off and drag to reorder. Long-press for more options.")
                #endif
            } }

            Section(film: "Add Shelf") {
                Button { addingDiscover = true } label: { Label("Discover Shelf…", systemImage: "sparkles.rectangle.stack") }
                Button { addingList = true } label: { Label("List Shelf…", systemImage: "list.bullet.rectangle") }
                let missing = BuiltInShelf.allCases.filter { b in !model.settings.shelves.contains { $0.source == .builtIn(b) } }
                if !missing.isEmpty {
                    Menu {
                        ForEach(missing, id: \.self) { b in
                            Button(b.title) { model.settings.shelves.append(.builtIn(b)) }
                        }
                    } label: { Label("Built-in Shelf", systemImage: "plus.rectangle.on.rectangle") }
                }
                Button("Restore Defaults", role: .destructive) { model.settings.shelves = ShelfConfig.defaults }
            }

            Section {
                FilmPicker("Primary Source", selection: $model.settings.general.heroSource) {
                    ForEach(HeroSource.allCases) { Text($0.title).tag($0) }
                }
                FilmPicker("Secondary Source", selection: $model.settings.general.heroSecondarySource) {
                    Text("None").tag(HeroSource?.none)
                    ForEach(HeroSource.allCases) { Text($0.title).tag(HeroSource?.some($0)) }
                }
                Toggle("Rotate Top Picks", isOn: $model.settings.general.heroAutoAdvance)
            } header: {
                FilmSectionHeader("Top Pick")
            } footer: { FilmFooter {
                Text("Home leads with the first titles from these sources and turns through up to ten of them; what you are watching stays in Up Next. Rotation pauses while you scroll, touch, point at or focus on the top of Home, and never runs with Reduce Motion or VoiceOver on.")
            } }

            let enabledServers = model.settings.mediaServers.servers.filter(\.enabled)
            if !enabledServers.isEmpty {
                Section {
                    ForEach(enabledServers) { server in
                        Toggle(server.name, isOn: Binding(
                            get: { model.settings.mediaServers.showsHomeRow(for: server.id) },
                            set: { model.settings.mediaServers.setHomeRow($0, for: server.id) }
                        ))
                    }
                } header: {
                    FilmSectionHeader("Server Home Rows")
                } footer: { FilmFooter {
                    Text("Adds a row to Home showing a server's own libraries and collections, in the order and with the covers set on that server. Your other shelves stay.")
                } }
            }

            #if !os(tvOS)
            Section {
                Button("Copy to Clipboard") { exportShelves() }
                Button("Import from Clipboard") { importShelves() }
            } header: {
                FilmSectionHeader("Import / Export")
            } footer: { FilmFooter {
                Text("Copy your Home rows to share or save them. Pasting replaces your current rows.")
            } }
            #endif
        }
        #if os(iOS)
        .toolbar { EditButton().tint(Theme.Palette.text) }
        #endif
        .sheet(isPresented: $addingDiscover) {
            DiscoverShelfEditor(shelf: nil).environment(model)
        }
        .sheet(item: $editing) { shelf in
            DiscoverShelfEditor(shelf: shelf).environment(model)
        }
        .sheet(isPresented: $addingList) {
            ListShelfPicker().environment(model)
        }
        .alert("Replace Shelves?", isPresented: Binding(get: { importedShelves != nil }, set: { if !$0 { importedShelves = nil } }), presenting: importedShelves) { shelves in
            Button("Replace", role: .destructive) { model.settings.shelves = shelves }
            Button("Cancel", role: .cancel) {}
        } message: { shelves in
            Text("Your current shelves will be replaced by the \(shelves.count) from the clipboard.")
        }
    }

    private func exportShelves() {
        guard let data = try? SettingsCodec.encode(model.settings.shelves, pretty: true) else { return }
        Platform.copyToPasteboard(String(decoding: data, as: UTF8.self))
        model.showToast("Shelves copied")
    }

    private func importShelves() {
        guard let text = Platform.pasteboardString(), let shelves = try? JSONDecoder.flow.decode([ShelfConfig].self, from: Data(text.utf8)), !shelves.isEmpty else {
            model.showToast("The clipboard doesn't hold shelves")
            return
        }
        importedShelves = shelves
    }

    @ViewBuilder
    private func rowMenu(_ shelf: ShelfConfig) -> some View {
        if let index = model.settings.shelves.firstIndex(of: shelf) {
            if index > 0 {
                Button { model.settings.shelves.move(fromOffsets: [index], toOffset: index - 1) } label: { Label("Move Up", systemImage: "arrow.up") }
            }
            if index < model.settings.shelves.count - 1 {
                Button { model.settings.shelves.move(fromOffsets: [index], toOffset: index + 2) } label: { Label("Move Down", systemImage: "arrow.down") }
            }
            if case .discover = shelf.source {
                Button { editing = shelf } label: { Label("Edit", systemImage: "slider.horizontal.3") }
            }
            if !isBuiltIn(shelf) {
                Button(role: .destructive) { model.settings.shelves.remove(at: index) } label: { Label("Delete", systemImage: "trash") }
            }
        }
    }

    private func isBuiltIn(_ shelf: ShelfConfig) -> Bool {
        if case .builtIn = shelf.source { return true }
        return false
    }

    private func icon(_ source: ShelfSource) -> String {
        switch source {
        case .builtIn(let builtIn): return builtIn.isFolder ? "folder" : "star"
        case .discover: return "sparkles"
        case .traktList: return "checkmark.circle"
        case .mdblist: return "star.square.on.square"
        case .mediaServerLibrary: return "server.rack"
        }
    }

    private func subtitle(_ source: ShelfSource) -> String {
        switch source {
        case .builtIn: return "Built-in"
        case .discover(let q):
            var parts = [q.type == .movie ? "Movies" : "Shows", q.sort.title]
            if !q.genres.isEmpty { parts.append(q.genres.map { TMDBGenres.name(for: $0, type: q.type) }.joined(separator: ", ")) }
            if q.targetsFuture { parts.append("Upcoming") }
            return "Discover · " + parts.joined(separator: " · ")
        case .traktList(let user, let slug): return "Trakt · \(user)/\(slug)"
        case .mdblist(let id): return "MDBList · #\(id)"
        case .mediaServerLibrary: return "Media Server Library"
        }
    }
}

struct DiscoverShelfEditor: View {
    let shelf: ShelfConfig?
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var query = DiscoverQuery()
    @State private var showFilters = false

    var body: some View {
        NavigationStack {
            FilmForm {
                TextField("Shelf Title", text: $title)
                FilmPicker("Type", selection: $query.type) {
                    Text("Movies").tag(MediaType.movie)
                    Text("TV Shows").tag(MediaType.show)
                }
                Button("Filters…") { showFilters = true }
                Section(film: "Preview") {
                    DiscoverPreview(query: query)
                }
            }
            .flowPageTitle(shelf == nil ? "New Discover Shelf" : "Edit Shelf")
            .inlineNavigationTitle()
            .sheetDismissButton("Cancel") { dismiss() }
            .sheetSaveButton(disabled: title.trimmingCharacters(in: .whitespaces).isEmpty) { save() }
            .sheet(isPresented: $showFilters) { DiscoverFilterView(query: $query).environment(model) }
            .onAppear {
                if let shelf, case .discover(let q) = shelf.source {
                    title = shelf.title
                    query = q
                }
            }
        }
    }

    private func save() {
        if let shelf, let index = model.settings.shelves.firstIndex(where: { $0.id == shelf.id }) {
            model.settings.shelves[index].title = title
            model.settings.shelves[index].source = .discover(query)
        } else {
            model.settings.shelves.append(ShelfConfig(title: title, source: .discover(query)))
        }
        dismiss()
    }
}

private struct DiscoverPreview: View {
    let query: DiscoverQuery
    @Environment(AppModel.self) private var model
    @State private var items: [MediaItem] = []

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(items.prefix(12)) { item in
                    RemoteImage(url: item.posterURL, fallbackURL: item.tmdbPosterURL).frame(width: 60, height: 90).artworkShape()
                }
            }
        }
        .frame(height: 96)
        .task(id: query) { items = (try? await model.catalog?.discover(query))?.items ?? [] }
    }
}

/// Adds Trakt, MDBList or media-server library shelves.
struct ListShelfPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var traktLists: [TraktClient.ListSummary] = []
    @State private var mdbLists: [MDBListClient.UserList] = []
    @State private var libraries: [(MediaServerConfig, MediaLibrary)] = []
    #if os(tvOS)
    @State private var loadingLibraries = true
    #endif
    @State private var traktUser = ""
    @State private var traktSlug = ""

    var body: some View {
        NavigationStack {
            FilmForm {
                if model.trakt != nil {
                    Section(film: "Trakt") {
                        ForEach(traktLists, id: \.ids.slug) { list in
                            Button(list.name) { add(list.name, .traktList(user: "me", slug: list.ids.slug)) }
                        }
                        TextField("Username", text: $traktUser).autocorrectionDisabled()
                        TextField("List slug", text: $traktSlug).autocorrectionDisabled()
                        Button("Add Public List") { add(traktSlug, .traktList(user: traktUser, slug: traktSlug)) }
                            .disabled(traktUser.isEmpty || traktSlug.isEmpty)
                    }
                }
                if model.mdblist != nil {
                    Section(film: "MDBList") {
                        if mdbLists.isEmpty { Text("No lists found").foregroundStyle(Theme.Palette.muted) }
                        ForEach(mdbLists) { list in
                            Button("\(list.name) (\(list.itemCount))") { add(list.name, .mdblist(id: list.id)) }
                        }
                    }
                }
                if !libraries.isEmpty {
                    Section(film: "Media Server Libraries") {
                        ForEach(libraries, id: \.1.id) { server, library in
                            Button("\(library.name) — \(server.name)") { add(library.name, .mediaServerLibrary(serverID: server.id, libraryID: library.id)) }
                        }
                    }
                }
                if model.trakt == nil && model.mdblist == nil && model.mediaServers.isEmpty {
                    Text("Connect Trakt, add an MDBList key or a media server to add list shelves.").foregroundStyle(Theme.Palette.muted)
                }
                #if os(tvOS)
                if !model.mediaServers.isEmpty && libraries.isEmpty {
                    Text(loadingLibraries ? "Loading libraries…" : "No libraries found.")
                }
                // There may be no lists at all. Keep one reachable action while loading and after an empty response.
                Button("Cancel") { dismiss() }
                #endif
            }
            .flowPageTitle("Add List Shelf")
            .inlineNavigationTitle()
            .sheetDismissButton("Cancel") { dismiss() }
            .task {
                if model.credentials.traktToken != nil { traktLists = (try? await model.trakt?.myLists()) ?? [] }
                mdbLists = (try? await model.mdblist?.myLists()) ?? []
                var found: [(MediaServerConfig, MediaLibrary)] = []
                for server in model.mediaServers {
                    for library in (try? await server.libraries()) ?? [] { found.append((server.config, library)) }
                }
                libraries = found
                #if os(tvOS)
                loadingLibraries = false
                #endif
            }
        }
    }

    private func add(_ title: String, _ source: ShelfSource) {
        model.settings.shelves.append(ShelfConfig(title: title, source: source))
        dismiss()
    }
}
