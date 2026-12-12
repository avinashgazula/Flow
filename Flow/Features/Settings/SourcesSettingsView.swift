import SwiftUI
import FlowKit

struct SourcesSettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        FilmList {
            Section {
                Toggle(isOn: $model.settings.sources.useCustomOrdering) {
                    Label("Use Custom Source Ordering", systemImage: "list.number")
                }
            } footer: { FilmFooter {
                Text("Use custom sorting, filters and a source limit. Category order, provider order and the resolution limit in Playback always apply.")
            } }

            Section {
                NavigationLink(value: Route.settings(.sourceAppearance)) { Label("Source Appearance", systemImage: "textformat") }
            } footer: { FilmFooter { Text("Formatting, title display and badge packs.") } }

            Section {
                ForEach(categoryOrder.wrappedValue) { category in
                    #if os(tvOS)
                    Menu { categoryMenu(category) } label: {
                        let count = model.providerEntries(for: category).count
                        HStack {
                            Label(category.displayName, systemImage: category.systemImage).foregroundStyle(.primary)
                            Spacer()
                            Text(count == 0 ? "Not configured" : "\(count) provider\(count == 1 ? "" : "s")")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .disabled(categoryOrder.wrappedValue.count < 2)
                    #else
                    HStack(spacing: 12) {
                        Image(systemName: category.systemImage).foregroundStyle(Theme.Palette.muted).frame(width: 26)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(category.displayName)
                            let count = model.providerEntries(for: category).count
                            Text(count == 0 ? "Not configured" : "\(count) provider\(count == 1 ? "" : "s")").font(Theme.Typeface.caption).foregroundStyle(Theme.Palette.muted)
                        }
                        Spacer()
                    }
                    .contextMenu { categoryMenu(category) }
                    #endif
                }
                .onMove { categoryOrder.wrappedValue.move(fromOffsets: $0, toOffset: $1) }
            } header: {
                FilmSectionHeader("Category Order")
            } footer: { FilmFooter {
                Text("Categories at the top appear first. You can also reorder providers within each category.")
            } }

            ForEach(categoryOrder.wrappedValue) { category in
                let providers = model.providerEntries(for: category)
                if providers.count > 0 {
                    Section(category.displayName) {
                        ForEach(providers, id: \.id) { provider in
                            #if os(tvOS)
                            if providers.count > 1 {
                                Menu { providerMenu(category, provider.id) } label: {
                                    Label(provider.name, systemImage: category.systemImage).foregroundStyle(.primary)
                                }
                            } else {
                                Label(provider.name, systemImage: category.systemImage)
                            }
                            #else
                            Label(provider.name, systemImage: category.systemImage)
                                .contextMenu { providerMenu(category, provider.id) }
                            #endif
                        }
                        .onMove { from, to in moveProvider(category, from: from, to: to) }
                    }
                }
            }

            Section {
                if Distribution.app.offersAddons {
                    NavigationLink(value: Route.settings(.addons)) {
                        LabeledContent("Stream Add-ons", value: "\(model.settings.sources.addons.count)")
                    }
                }
                Toggle("Remember Last Source", isOn: $model.settings.sources.rememberLastSource)
                Toggle("Auto-Play Best Source", isOn: $model.settings.sources.autoPlayFirstSource)
                FilmPicker("Provider Timeout", selection: $model.settings.sources.timeoutSeconds) {
                    ForEach([5.0, 10, 15, 20, 30], id: \.self) { Text("\(Int($0)) seconds").tag($0) }
                }
            } footer: { FilmFooter {
                Text("Sources are listed in the order your \(Distribution.app.offersAddons ? "add-ons and servers" : "servers and providers") give them. With Remember Last Source on, a title you've played before offers the source you used first, and the next episode of a show comes from the same release when it can.")
            } }

            if model.settings.sources.useCustomOrdering {
                sortRulesSection
                filtersSection
                Section {
                    FilmPicker("Source Limit", selection: Binding(get: { model.settings.sources.resultCap ?? 0 }, set: { model.settings.sources.resultCap = $0 == 0 ? nil : $0 })) {
                        Text("No Limit").tag(0)
                        ForEach([5, 10, 15, 20, 30, 50], id: \.self) { Text("\($0) sources").tag($0) }
                    }
                } footer: { FilmFooter { Text("Shows at most this many sources after sorting and filtering.") } }
            }

            Section {
                Toggle("Play From This Library Only", isOn: $model.settings.sources.playFromLibraryOnly)
            } header: {
                FilmSectionHeader("Library")
            } footer: { FilmFooter {
                Text("When you open a title from Library, check that library first. If it has no sources, search everywhere.")
            } }
        }
        #if os(iOS)
        .toolbar { EditButton().tint(Theme.Palette.text) }
        #endif
    }

    private var sortRulesSection: some View {
        @Bindable var model = model
        return Section {
            ForEach(sortRules) { $rule in
                #if os(tvOS)
                Menu {
                    Button(rule.descending ? "Lowest First" : "Best First") { rule.descending.toggle() }
                    let rules = sortRules.wrappedValue
                    if let index = rules.firstIndex(where: { $0.key == rule.key }) {
                        if index > 0 {
                            Button("Move Up") { sortRules.wrappedValue.move(fromOffsets: [index], toOffset: index - 1) }
                        }
                        if index + 1 < rules.count {
                            Button("Move Down") { sortRules.wrappedValue.move(fromOffsets: [index], toOffset: index + 2) }
                        }
                    }
                    Button("Remove", role: .destructive) { model.settings.sources.sortRules.removeAll { $0.key == rule.key } }
                } label: {
                    HStack {
                        Text(rule.key.title).foregroundStyle(.primary)
                        Spacer()
                        Text(rule.descending ? "Best First" : "Lowest First").foregroundStyle(.secondary)
                    }
                }
                #else
                HStack {
                    Text(rule.key.title)
                    Spacer()
                    Button(rule.descending ? "Best First" : "Lowest First") { rule.descending.toggle() }
                        .buttonStyle(GlassButtonStyle(compact: true))
                }
                .contextMenu {
                    Button(role: .destructive) { model.settings.sources.sortRules.removeAll { $0.key == rule.key } } label: { Label("Remove", systemImage: "trash") }
                }
                #endif
            }
            .onMove { sortRules.wrappedValue.move(fromOffsets: $0, toOffset: $1) }
            .onDelete { sortRules.wrappedValue.remove(atOffsets: $0) }
            let unused = Distribution.app.sortKeys.filter { key in !model.settings.sources.sortRules.contains { $0.key == key } }
            if !unused.isEmpty {
                Menu {
                    ForEach(unused) { key in Button(key.title) { model.settings.sources.sortRules.append(SourceSortRule(key: key)) } }
                } label: { Label("Add Rule", systemImage: "plus") }
            }
        } header: {
            FilmSectionHeader("Sort Rules")
        } footer: { FilmFooter {
            Text("Applied top to bottom within each provider.")
        } }
    }

    private var filtersSection: some View {
        @Bindable var model = model
        return Section(film: "Filters") {
            if Distribution.app.offersAddons {
                Toggle("Hide CAM / TS / Screeners", isOn: $model.settings.sources.filters.excludeCinemaCaptures)
                Toggle("Hide Uncached Torrents", isOn: $model.settings.sources.filters.excludeUncached)
            }
            FilmPicker("Minimum Resolution", selection: $model.settings.sources.filters.minResolution) {
                Text("Any").tag(VideoResolution.unknown)
                ForEach([VideoResolution.sd, .hd720, .hd1080, .uhd4k]) { Text($0.label).tag($0) }
            }
            FilmPicker("Maximum Size", selection: Binding(get: { model.settings.sources.filters.maxSizeGB ?? 0 }, set: { model.settings.sources.filters.maxSizeGB = $0 == 0 ? nil : $0 })) {
                Text("No Limit").tag(0.0)
                ForEach([2.0, 5, 10, 20, 40, 80], id: \.self) { Text("\(Int($0)) GB").tag($0) }
            }
            FilmPicker("Minimum Size", selection: Binding(get: { model.settings.sources.filters.minSizeGB ?? 0 }, set: { model.settings.sources.filters.minSizeGB = $0 == 0 ? nil : $0 })) {
                Text("None").tag(0.0)
                ForEach([0.5, 1, 2, 5], id: \.self) { Text(String(format: "%g GB", $0)).tag($0) }
            }
            KeywordField(title: "Exclude Keywords", values: $model.settings.sources.filters.excludedKeywords)
            KeywordField(title: "Require Any Keyword", values: $model.settings.sources.filters.requiredKeywords)
            KeywordField(title: "Preferred Languages", values: $model.settings.sources.filters.preferredLanguages)
            KeywordField(title: "Exclude Codecs (e.g. AV1)", values: $model.settings.sources.filters.excludedCodecs)
        }
    }

    /// The categories this build offers, in their saved order. Moving them keeps the others (the App Store build's
    /// add-ons) saved at the end, so a setup synced back to a full build loses nothing.
    private var categoryOrder: Binding<[SourceCategory]> {
        Binding(get: { Distribution.app.visibleCategories(model.settings.sources.categoryOrder) },
                set: { shown in model.settings.sources.categoryOrder = shown + model.settings.sources.categoryOrder.filter { !shown.contains($0) } })
    }

    /// The sort rules this build offers, kept the same way.
    private var sortRules: Binding<[SourceSortRule]> {
        let keys = Distribution.app.sortKeys
        return Binding(get: { model.settings.sources.sortRules.filter { keys.contains($0.key) } },
                       set: { shown in model.settings.sources.sortRules = shown + model.settings.sources.sortRules.filter { !keys.contains($0.key) } })
    }

    @ViewBuilder
    private func categoryMenu(_ category: SourceCategory) -> some View {
        let order = categoryOrder.wrappedValue
        if let i = order.firstIndex(of: category) {
            if i > 0 { Button("Move Up") { categoryOrder.wrappedValue.move(fromOffsets: [i], toOffset: i - 1) } }
            if i < order.count - 1 { Button("Move Down") { categoryOrder.wrappedValue.move(fromOffsets: [i], toOffset: i + 2) } }
        }
    }

    @ViewBuilder
    private func providerMenu(_ category: SourceCategory, _ id: String) -> some View {
        let ids = model.providerEntries(for: category).map(\.id)
        if let i = ids.firstIndex(of: id) {
            if i > 0 { Button("Move Up") { moveProvider(category, from: [i], to: i - 1) } }
            if i < ids.count - 1 { Button("Move Down") { moveProvider(category, from: [i], to: i + 2) } }
        }
    }

    private func moveProvider(_ category: SourceCategory, from: IndexSet, to: Int) {
        var ids = model.providerEntries(for: category).map(\.id)
        ids.move(fromOffsets: from, toOffset: to)
        model.settings.sources.providerOrder[category.rawValue] = ids
    }
}

/// Comma-separated list editor.
struct KeywordField: View {
    let title: String
    @Binding var values: [String]
    @State private var text = ""

    var body: some View {
        TextField(title, text: $text, prompt: Text(title))
            .autocorrectionDisabled()
            .onAppear { text = values.joined(separator: ", ") }
            .onSubmit { commit() }
            .onChange(of: text) { _, _ in commit() }
    }

    private func commit() {
        values = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}

struct SourceAppearanceView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        FilmForm {
            Section {
                if Distribution.app.offersAddons {
                    Toggle("Show Add-on Formatting", isOn: $model.settings.sources.appearance.showRawText)
                }
                FilmPicker("Title", selection: titleDisplay) {
                    ForEach(Distribution.app.titleDisplays) { Text($0.title).tag($0) }
                }
                FilmPicker("Badges", selection: $model.settings.sources.appearance.badgePack) {
                    ForEach(BadgePack.allCases) { Text($0.rawValue.capitalized).tag($0) }
                }
                Toggle("Show File Size", isOn: $model.settings.sources.appearance.showSize)
                Toggle("Compact Rows", isOn: $model.settings.sources.appearance.compact)
            } footer: { FilmFooter {
                Text((Distribution.app.offersAddons ? "Show the add-on’s description or a shorter summary. " : "")
                     + "Badges show picture and sound formats. Minimal shows up to two.")
            } }
            Section(film: "Preview") {
                SourceRow(source: Self.sample, appearance: model.sourceSettings.appearance)
                    .listRowInsets(EdgeInsets())
            }
        }
    }

    /// The Title choice, shown as this build draws it ("Add-on Text" reads as Provider Name in the App Store build).
    private var titleDisplay: Binding<SourceTitleDisplay> {
        Binding(get: { model.sourceSettings.appearance.titleDisplay }, set: { model.settings.sources.appearance.titleDisplay = $0 })
    }

    static var sample: StreamSource {
        #if APP_STORE
        serverSample
        #else
        addonSample
        #endif
    }

    /// A file on a home server, as the App Store build lists one.
    static let serverSample: StreamSource = {
        let text = "Movie\n1080p H264 SDR\nEnglish AAC 2.0"
        return StreamSource(id: "sample", category: .mediaServers, providerID: "sample", providerName: DemoSourceProvider.serverName, title: text, detail: "Movie",
                            filename: "Movie (2026).mkv", location: .url(URL(string: "https://example.invalid")!, headers: [:]),
                            traits: StreamParser.parse(text, "3.98 GB"))
    }()

    #if !APP_STORE
    static let addonSample: StreamSource = {
        let text = "AIOStreams\n🧿 1080p 🎫\nWEB-DL\n🔊 AAC\n📦 3.98 GB\n🌎 English"
        return StreamSource(id: "sample", category: .addons, providerID: "sample", providerName: "AIOStreams", title: text, detail: text,
                            filename: "Movie.2026.1080p.WEB-DL.AAC.H264-GROUP.mkv", location: .url(URL(string: "https://example.invalid")!, headers: [:]),
                            traits: StreamParser.parse(text, "Movie.2026.1080p.WEB-DL.AAC.H264-GROUP.mkv"))
    }()
    #endif
}

#if !APP_STORE
struct AddonsSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var manifestText = ""
    @State private var adding = false
    @State private var error: String?

    var body: some View {
        @Bindable var model = model
        FilmList {
            Section {
                ForEach($model.settings.sources.addons) { $addon in
                    #if os(tvOS)
                    Toggle(isOn: $addon.enabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(addon.name).font(Theme.Typeface.headline)
                            Text(addon.manifestURL.host ?? "").font(Theme.Typeface.caption).foregroundStyle(.secondary)
                        }
                    }
                    .contextMenu {
                        Button(role: .destructive) { model.settings.sources.addons.removeAll { $0.id == addon.id } } label: { Label("Remove", systemImage: "trash") }
                    }
                    #else
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(addon.name).font(Theme.Typeface.headline)
                            Text(addon.manifestURL.host ?? "").font(Theme.Typeface.caption).foregroundStyle(Theme.Palette.muted)
                        }
                        Spacer()
                        Toggle("", isOn: $addon.enabled).labelsHidden()
                    }
                    .contextMenu {
                        Button { Platform.copyToPasteboard(addon.manifestURL.absoluteString) } label: { Label("Copy Manifest URL", systemImage: "doc.on.doc") }
                        Button(role: .destructive) { model.settings.sources.addons.removeAll { $0.id == addon.id } } label: { Label("Remove", systemImage: "trash") }
                    }
                    #endif
                }
                .onDelete { model.settings.sources.addons.remove(atOffsets: $0) }
                .onMove { model.settings.sources.addons.move(fromOffsets: $0, toOffset: $1) }
            } header: {
                FilmSectionHeader("Installed")
            }
            Section {
                TextField("Manifest URL", text: $manifestText, prompt: Text(verbatim: "https://…/manifest.json"))
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    #endif
                #if !os(tvOS)
                Button("Paste") { manifestText = Platform.pasteboardString() ?? manifestText }
                #endif
                Button {
                    Task { await add() }
                } label: { HStack { Text("Install Add-on"); if adding { Spacer(); ProgressView() } } }
                .disabled(manifestText.isEmpty || adding)
                if let error { Text(error).font(Theme.Typeface.caption).foregroundStyle(Theme.Palette.red) }
            } header: {
                FilmSectionHeader("Add")
            } footer: { FilmFooter {
                Text("Paste the manifest link from a Stremio-compatible add-on's configure page (for example AIOStreams). Only add-ons that provide streams are used.")
            } }
        }
        #if os(iOS)
        .toolbar { EditButton().tint(Theme.Palette.text) }
        #endif
    }

    private func add() async {
        let trimmed = manifestText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed.hasPrefix("stremio://") ? "https://" + trimmed.dropFirst("stremio://".count) : trimmed) else {
            error = "That link doesn't look right."
            return
        }
        adding = true
        defer { adding = false }
        do {
            let manifest = try await AddonClient.fetchManifest(url, http: model.http)
            guard manifest.resources.contains(where: { r in
                switch r {
                case .name(let n): return n == "stream"
                case .detailed(let n, _, _): return n == "stream"
                }
            }) else {
                error = "\(manifest.name) doesn't provide streams."
                return
            }
            let config = AddonConfig(manifestURL: url, name: manifest.name)
            model.settings.sources.addons.removeAll { $0.id == config.id }
            model.settings.sources.addons.append(config)
            manifestText = ""
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}
#endif
