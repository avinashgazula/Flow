import SwiftUI
import FlowKit

/// Every category or language of a playlist on one page, with how many channels each has: a provider can have hundreds, which no
/// row of chips or menu can hold. Opened from Live TV's Categories and Languages.
struct LiveFilterPicker: View {
    struct Option: Identifiable, Hashable {
        let name: String
        let count: Int
        var id: String { name }
    }

    let title: String
    /// What choosing nothing is called ("All Categories").
    let everything: String
    /// The ones offered first: chosen lately, or the viewer's own languages.
    let suggested: [String]
    let options: [Option]
    let selected: String?
    let choose: (String?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    #if os(tvOS)
    @FocusState private var focused: String?
    #endif

    private var columns: [GridItem] {
        #if os(tvOS)
        Array(repeating: GridItem(.flexible(), spacing: Theme.Space.m), count: 4)
        #else
        [GridItem(.adaptive(minimum: 260), spacing: Theme.Space.m)]
        #endif
    }

    var body: some View {
        let found = search.isEmpty ? options : options.filter { $0.name.localizedCaseInsensitiveContains(search) }
        let first = search.isEmpty ? suggested.compactMap { name in options.first { $0.name == name } } : []
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Theme.Space.m) {
                        #if os(tvOS)
                        PageTitle(title).padding(.bottom, Theme.Space.s)
                        #endif
                        if search.isEmpty { row(everything, count: nil, chosen: selected == nil, key: "all") { pick(nil) } }
                        if !first.isEmpty {
                            heading("Suggested")
                            grid(first, key: "suggested")
                            heading("All")
                        }
                        grid(found, key: "option")
                        if found.isEmpty {
                            Text("Nothing here is called that. Try a shorter name.")
                                .font(Theme.Typeface.reading)
                                .foregroundStyle(Theme.Palette.muted)
                                .padding(.horizontal, Theme.Space.xs)
                        }
                    }
                    .padding(.horizontal, Platform.isTV ? Theme.Space.gutter : Theme.Space.rowGutter)
                    .padding(.vertical, Theme.Space.m)
                }
                .scrollIndicators(.hidden)
                .onAppear {
                    // Opens where the choice is, not at the top of a list of hundreds.
                    if let selected, !first.contains(where: { $0.name == selected }) { proxy.scrollTo("option-\(selected)", anchor: .center) }
                }
            }
            #if os(tvOS)
            .defaultFocus($focused, selected.map { name in (first.contains { $0.name == name } ? "suggested-" : "option-") + name } ?? "all")
            .ignoresSafeArea(.container, edges: .horizontal)
            #else
            .searchable(text: $search, prompt: "Find in \(title)")
            .navigationTitle(title)
            .inlineNavigationTitle()
            .sheetDoneButton { dismiss() }
            #endif
            .background(PageGround())
        }
        #if os(macOS)
        .frame(minWidth: 620, minHeight: 520)
        #endif
    }

    private func heading(_ words: String) -> some View {
        Text(words)
            .font(Theme.Typeface.heading)
            .accessibilityAddTraits(.isHeader)
            .padding(.horizontal, Theme.Space.xs)
            .padding(.top, Theme.Space.s)
    }

    private func grid(_ options: [Option], key: String) -> some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: Platform.isTV ? Theme.Space.xs : 0) {
            ForEach(options) { option in
                row(option.name, count: option.count, chosen: option.name == selected, key: "\(key)-\(option.name)") { pick(option.name) }
            }
        }
        #if os(tvOS)
        .focusSection()
        #endif
    }

    private func row(_ name: String, count: Int?, chosen: Bool, key: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Theme.Space.s) {
                Text(name).font(Theme.Typeface.rowTitle).lineLimit(1)
                Spacer(minLength: Theme.Space.s)
                if chosen { Image(systemName: "checkmark").font(Theme.Typeface.headline).accessibilityHidden(true) }
                if let count { Text(count.formatted()).font(Theme.Typeface.caption.monospacedDigit()).rowInk(Theme.Palette.muted) }
            }
        }
        .buttonStyle(BrowseRowStyle())
        #if os(tvOS)
        .focused($focused, equals: key)
        #endif
        .id(key)
        .accessibilityLabel(count.map { "\(name), \($0) \($0 == 1 ? "channel" : "channels")" } ?? name)
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityIdentifier("filter-\(name)")
    }

    private func pick(_ name: String?) {
        choose(name)
        dismiss()
    }
}

#if os(tvOS)
/// Finding a channel on Apple TV: a page of its own, because the system's keyboard takes the top third of whatever it is on.
struct ChannelSearchView: View {
    let store: LiveTVStore
    /// Shown before anything is typed: favourites, then what was watched last.
    let suggested: [Channel]
    let onTune: (Channel) -> Void
    @State private var query = ""
    @State private var found: [Channel] = []
    @State private var answered = ""
    @State private var playing: Channel?

    /// As many as anyone walks through with a remote before typing another letter.
    private static let limit = 60

    private var term: String { query.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        let shown = term.isEmpty ? suggested : found
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if term.isEmpty, !suggested.isEmpty {
                        Text("Your Channels")
                            .font(Theme.Typeface.heading)
                            .accessibilityAddTraits(.isHeader)
                            .padding(.horizontal, Theme.Space.xs)
                            .padding(.bottom, Theme.Space.s)
                    }
                    ForEach(shown) { channel in
                        Button {
                            onTune(channel)
                            playing = channel
                        } label: {
                            ChannelRow(channel: channel, epg: store.epg, showsLogo: shown.contains { $0.logoURL != nil })
                        }
                        .buttonStyle(BrowseRowStyle())
                        .accessibilityIdentifier("channel-\(channel.name)")
                    }
                    if !term.isEmpty, answered == term, found.isEmpty {
                        BrowseEmpty(title: "No Channels", message: "No channel is called that. Try a shorter name.")
                    }
                }
                .padding(.horizontal, Theme.Space.gutter)
                .padding(.vertical, Theme.Space.m)
            }
            .scrollIndicators(.hidden)
            .searchable(text: $query, prompt: "Channel name")
            .background(PageGround())
        }
        .task(id: term) {
            guard !term.isEmpty else { found = []; answered = ""; return }
            try? await Task.sleep(for: .milliseconds(150))
            guard let result = try? await store.lineup.filtered(group: nil, favourites: [], favouritesOnly: false, search: term),
                  !Task.isCancelled else { return }
            found = Array(result.visible.prefix(Self.limit))
            answered = term
        }
        .fullScreenCover(item: $playing) { channel in
            LivePlayerView(channel: channel, epg: store.epg, lineup: shown, onTune: onTune).darkScope()
        }
    }
}
#endif
