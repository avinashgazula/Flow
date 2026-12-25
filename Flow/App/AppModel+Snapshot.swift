import Foundation
import FlowKit
#if os(iOS)
import UIKit
import WidgetKit
#endif
#if os(tvOS)
import TVServices
#endif

extension AppModel {
    /// Refreshes what the Home Screen widget and the Apple TV Top Shelf show.
    func publishSnapshot() async {
        guard FlowSnapshot.fileURL != nil else { return }
        let entries = Array(continueWatching.prefix(8))
        let watch = Array(watchlistKeys.prefix(12))
        let items = await hydrate(entries.map(\.key) + watch, limit: 20)
        let byKey = Dictionary(items.compactMap { item in item.key.map { ($0, item) } }, uniquingKeysWith: { a, _ in a })

        let continuing: [FlowSnapshot.Item] = entries.compactMap { entry in
            guard let item = byKey[entry.key] else { return nil }
            let subtitle: String
            if let episode = entry.episode {
                subtitle = entry.isNextUp ? "Next: S\(episode.season), E\(episode.episode)" : "S\(episode.season), E\(episode.episode)"
            } else if let p = entry.progress, let remaining = p.remainingSeconds {
                subtitle = TimeFormat.remaining(remaining)
            } else {
                subtitle = item.year.map(String.init) ?? ""
            }
            return FlowSnapshot.Item(id: entry.id, title: item.title, subtitle: subtitle,
                                     progress: entry.progress.map { $0.percent / 100 },
                                     imageURL: item.backdropURL ?? item.posterURL, posterURL: item.posterURL,
                                     link: SystemIntegration.url(for: entry.key), playLink: SystemIntegration.playURL(for: entry.key))
        }
        let watchlist: [FlowSnapshot.Item] = watch.compactMap { key in
            guard let item = byKey[key] else { return nil }
            return FlowSnapshot.Item(id: key.description, title: item.title, subtitle: item.year.map(String.init) ?? "",
                                     progress: nil, imageURL: item.backdropURL, posterURL: item.posterURL,
                                     link: SystemIntegration.url(for: key), playLink: SystemIntegration.playURL(for: key))
        }

        let theme = settings.general.themeChoice
        func colors(dark: Bool) -> FlowSnapshot.Colors {
            let ink = ThemePalette.tokens(theme, dark: dark)
            return FlowSnapshot.Colors(ground: ink.bg, paper: ink.fg, muted: ink.muted, mark: ink.mark, track: ink.tint3)
        }
        let snapshot = FlowSnapshot(continueWatching: continuing, watchlist: watchlist, updatedAt: Date(),
                                    colors: colors(dark: true), lightColors: colors(dark: false), isAlwaysDark: settings.general.appearance == .system ? nil : settings.general.appearance == .dark)
        #if os(iOS)
        await Task.detached(priority: .utility) { Self.publishGrounds(of: theme) }.value
        #endif
        await withCheckedContinuation { continuation in
            Self.persistence.async {
                snapshot.save()
                continuation.resume()
            }
        }
        #if os(iOS)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
        #if os(tvOS)
        TVTopShelfContentProvider.topShelfContentDidChange()
        #endif
    }

    #if os(iOS)
    /// The widget may use thirty megabytes, and the page's own picture is most of that once it is open. So it gets a square of it,
    /// as large as the largest widget, written once for each theme.
    private nonisolated static func publishGrounds(of theme: ThemeChoice) {
        let written = "flow.widgetGround", now = theme.rawValue + "-1"
        let files = [false, true].compactMap { dark in FlowSnapshot.groundURL(dark: dark).map { (dark, $0) } }
        guard let material = theme.material else {
            for (_, url) in files { try? FileManager.default.removeItem(at: url) }
            UserDefaults.standard.removeObject(forKey: written)
            return
        }
        guard UserDefaults.standard.string(forKey: written) != now || !files.allSatisfy({ FileManager.default.fileExists(atPath: $0.1.path) }) else { return }
        for (dark, url) in files {
            guard let picture = UIImage(named: material.picture(of: theme), in: nil, compatibleWith: UITraitCollection(userInterfaceStyle: dark ? .dark : .light)) else { return }
            let side = 1100.0, scale = side / min(picture.size.width, picture.size.height)
            let size = CGSize(width: picture.size.width * scale, height: picture.size.height * scale)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            let data = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).jpegData(withCompressionQuality: 0.8) { _ in
                picture.draw(in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
            }
            guard (try? data.write(to: url, options: .atomic)) != nil else { return }
        }
        UserDefaults.standard.set(now, forKey: written)
    }
    #endif
}
