import SwiftUI
import FlowKit

// Rows of tiles that open other shelves: where to watch, and what genre.

/// Streaming services as logo tiles; each opens what's popular on that service in the viewer's region.
struct StreamingServicesShelf: View {
    let shelf: ShelfConfig
    @Environment(AppModel.self) private var model
    @State private var services: [StreamingService] = []
    @Environment(\.homeShelfRefresh) private var refresh
    @State private var completed: String?

    var body: some View {
        let key = refresh.map { "\($0)-\(model.settings.metadata.region)-\(model.settings.metadata.language)-\(model.contentVersion)" }
        VStack(spacing: 0) {
            if !services.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    SectionHeader<Route>(shelf.title)
                    FolderRow(ids: services.map(\.id)) {
                        ForEach(services) { service in
                            ServiceTile(service: service, region: model.settings.metadata.region)
                        }
                    }
                }
                .shelfGap()
                .transition(.opacity)
            } else if completed == nil {
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    SectionHeader<Route>(shelf.title)
                    FolderRow(ids: Array(0..<8)) {
                        ForEach(0..<8, id: \.self) { _ in
                            VStack(spacing: Theme.Space.xs) {
                                RoundedRectangle(cornerRadius: Theme.Radius.artwork)
                                    .fill(Theme.Palette.tint1)
                                    .frame(width: Platform.isTV ? FolderTile.width : FolderTile.icon, height: Platform.isTV ? FolderTile.height : FolderTile.icon)
                                if Platform.isTV {
                                    FolderTileLabel(name: "Service").redacted(reason: .placeholder)
                                } else {
                                    Text("Service").font(Theme.Typeface.caption).redacted(reason: .placeholder)
                                }
                            }
                        }
                    }
                }
                .shimmering()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .shelfGap()
            }
        }
        .arrivalFade(while: services.isEmpty)
        .task(id: key) {
            guard let key, completed != key else { return }
            let found = await model.catalog?.streamingServices() ?? []
            guard !Task.isCancelled else { return }
            if services != found { services = found }
            completed = key
        }
    }
}

/// Genres as tiles over a backdrop from a popular title in each. Artwork loads after the row appears;
/// until then (and for genres with none) a gradient stands in.
struct GenresShelf: View {
    let shelf: ShelfConfig
    @Environment(AppModel.self) private var model
    @Environment(\.homeShelfRefresh) private var refresh
    @State private var completed: String?
    @State private var genres = GenreTile.featured
    @State private var artwork: [Int: URL] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            SectionHeader<Route>(shelf.title)
            #if os(tvOS)
            FolderRow(ids: genres.map(\.id)) {
                ForEach(genres) { genre in GenreTileCard(genre: genre, artworkURL: artwork[genre.id]) }
            }
            #else
            // Every genre at once, two across on a phone: there are few, and a row would hide most of them.
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 260), spacing: Theme.Space.s)], spacing: Theme.Space.s) {
                ForEach(genres) { genre in GenreTileCard(genre: genre, artworkURL: artwork[genre.id]) }
            }
            .padding(.horizontal, Theme.Space.gutter)
            #endif
        }
        .shelfGap()
        .task(id: refresh.map { "\($0)-\(model.shelfReloadKey(for: shelf))" }) {
            guard let refresh else { return }
            let key = "\(refresh)-\(model.shelfReloadKey(for: shelf))"
            guard key != completed else { return }
            await loadArtwork(key: key)
        }
    }

    private func loadArtwork(key: String) async {
        guard let catalog = model.catalog else { return }
        let pages = await withTaskGroup(of: (Int, [MediaItem]?).self) { group in
            for genre in GenreTile.featured {
                group.addTask { (genre.id, try? await catalog.discover(genre.query).items) }
            }
            var all: [Int: [MediaItem]] = [:]
            for await (id, items) in group { if let items { all[id] = items } }
            return all
        }
        guard !Task.isCancelled else { return }
        if pages.count == GenreTile.featured.count { completed = key }
        // A film that isn't out yet makes a poor face for a genre.
        let now = Date()
        var found = artwork
        // In the row's order, each genre takes a film no genre before it shows: one hit often leads three of them.
        var taken = Set<String>()
        for genre in GenreTile.featured {
            let faces = (pages[genre.id] ?? []).filter { $0.backdropPath != nil && ($0.releaseDate ?? .distantPast) <= now }
            guard let pick = faces.first(where: { !taken.contains($0.id) }) ?? faces.first, let url = pick.smallBackdropURL else { continue }
            taken.insert(pick.id)
            found[genre.id] = url
        }
        withAnimation(Theme.Motion.fade) {
            artwork = found
            // A genre that came back empty has nothing to open.
            genres = GenreTile.featured.filter { pages[$0.id]?.isEmpty != true }
        }
    }
}

/// The shared scrolling row, with the usual snapping and Mac paging arrows.
private struct FolderRow<ID: Hashable, Content: View>: View {
    let ids: [ID]
    let content: Content

    init(ids: [ID], @ViewBuilder content: () -> Content) {
        self.ids = ids
        self.content = content()
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: Theme.Space.card) {
                content
            }
            .padding(.horizontal, Theme.Space.gutter)
            .padding(.vertical, Platform.isTV ? 36 : 6)
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollClipDisabled()
        .pagingArrows(ids: ids, itemWidth: FolderTile.width + Theme.Space.card)
    }
}

private enum FolderTile {
    /// Landscape like the other cards, a little narrower so more of the row shows.
    static var width: CGFloat { Platform.landscapeWidth * 0.76 }
    static var height: CGFloat { width * 9 / 16 }
    /// A streaming service off Apple TV: its logo at the size of an app's icon.
    static let icon: CGFloat = 68
}

/// A tile is a ruled picture with its name set under it, as every card is; nothing is drawn over the artwork.
private struct FolderTileLabel: View {
    let name: String

    var body: some View {
        Text(name)
            .font(Theme.Typeface.cardTitle)
            .foregroundStyle(Theme.Palette.fg)
            .lineLimit(1)
            .frame(width: FolderTile.width, alignment: .leading)
    }
}

private struct ServiceTile: View {
    let service: StreamingService
    let region: String

    private var logoURL: URL? { TMDBImage.url(service.logoPath, size: .posterSmall) }
    private var logoSize: CGFloat { FolderTile.height * 0.5 }

    var body: some View {
        #if os(tvOS)
        card
        #else
        NavigationLink(value: Route.shelf(shelf)) {
            VStack(spacing: Theme.Space.xs) {
                Group {
                    if logoURL != nil { RemoteImage(url: logoURL, maxPixel: 240) } else { GeneratedArtwork(title: service.name) }
                }
                .frame(width: FolderTile.icon, height: FolderTile.icon)
                .artworkShape(interactive: true)
                Text(service.name)
                    .font(Theme.Typeface.caption)
                    .foregroundStyle(Theme.Palette.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .frame(width: FolderTile.icon)
            }
        }
        .buttonStyle(CardButtonStyle(lift: 1.04))
        .accessibilityLabel(service.name)
        #endif
    }

    private var card: some View {
        NavigationLink(value: Route.shelf(shelf)) {
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                ZStack {
                    if logoURL != nil {
                        Theme.Palette.tint1
                        RemoteImage(url: logoURL, maxPixel: 200)
                            .frame(width: logoSize, height: logoSize)
                            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.icon, style: .continuous))
                    } else {
                        // No logo to show: the generated poster already carries the name.
                        GeneratedArtwork(title: service.name)
                    }
                }
                .frame(width: FolderTile.width, height: FolderTile.height)
                .artworkShape(interactive: true)
                FolderTileLabel(name: service.name)
            }
        }
        .buttonStyle(CardButtonStyle(lift: 1.04))
        .accessibilityLabel(service.name)
    }

    /// The id is fixed per service and region so the pushed page keeps its identity across redraws.
    private var shelf: ShelfConfig {
        ShelfConfig(id: "service-\(service.id)-\(region)", title: service.name, source: .discover(service.query(region: region)))
    }
}

private struct GenreTileCard: View {
    let genre: GenreTile
    let artworkURL: URL?

    var body: some View {
        #if os(tvOS)
        card
        #else
        NavigationLink(value: Route.shelf(shelf)) {
            // The name over the foot of the picture, which is darkened there so any artwork leaves it readable.
            Theme.Palette.tint2
                .aspectRatio(2.1, contentMode: .fit)
                .overlay { if artworkURL != nil { RemoteImage(url: artworkURL, maxPixel: 600) } }
                .overlay { LinearGradient(colors: [.black.opacity(0.15), .black.opacity(0.75)], startPoint: .top, endPoint: .bottom) }
                .overlay(alignment: .bottomLeading) {
                    Text(genre.name)
                        .font(Theme.Typeface.rowTitle)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .padding(Theme.Space.s)
                }
                .artworkShape(interactive: true)
        }
        .buttonStyle(CardButtonStyle(lift: 1.02))
        .accessibilityLabel(genre.name)
        #endif
    }

    private var card: some View {
        NavigationLink(value: Route.shelf(shelf)) {
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                ZStack {
                    Theme.Palette.tint2
                    if artworkURL != nil {
                        RemoteImage(url: artworkURL, maxPixel: Platform.isTV ? 1000 : 700)
                    }
                }
                .frame(width: FolderTile.width, height: FolderTile.height)
                .artworkShape(interactive: true)
                FolderTileLabel(name: genre.name)
            }
        }
        .buttonStyle(CardButtonStyle(lift: 1.04))
        .accessibilityLabel(genre.name)
    }

    private var shelf: ShelfConfig {
        ShelfConfig(id: "genre-\(genre.id)", title: genre.name, source: .discover(genre.query))
    }
}
