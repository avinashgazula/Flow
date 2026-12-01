import Foundation

/// Which build of Marquee is running, and what it offers. The sideloaded betas and the website are `.full`. The App Store
/// build is `.appStore`: it plays only what the viewer serves themselves (media servers, WebDAV shares and IPTV
/// providers), so it leaves out stream add-ons and everything only they reach (torrents, debrid, cache markers), and it
/// doesn't use release-scene wording (CAM, WEB-DL, REMUX…) or search for films still in cinemas.
///
/// FlowKit can't see the app's compile conditions, so the policy lives here as plain data and the app picks the case.
/// Settings are never rewritten to match: an App Store build ignores add-ons a synced setup carries, so syncing back
/// can't delete them from the viewer's other devices.
public enum Distribution: String, Sendable, CaseIterable {
    case full
    case appStore

    /// Whether Stremio-style stream add-ons (and the torrent and debrid handling only they need) are offered.
    public var offersAddons: Bool { self == .full }

    /// Whether release-scene labels are shown: CAM/TS/TC and the release type parsed from a file name (WEB-DL, REMUX…).
    public var showsReleaseLabels: Bool { self == .full }

    /// The source categories this build lists, in Settings and in the picker.
    public var sourceCategories: [SourceCategory] {
        offersAddons ? SourceCategory.allCases : SourceCategory.allCases.filter { $0 != .addons }
    }

    /// A saved category order with the categories this build doesn't offer left out.
    public func visibleCategories(_ order: [SourceCategory]) -> [SourceCategory] {
        order.filter(sourceCategories.contains)
    }

    /// The sort rules offered. Release quality, cache state and seeders only mean something for add-on results.
    public var sortKeys: [SourceSortKey] {
        offersAddons ? SourceSortKey.allCases : SourceSortKey.allCases.filter { ![.quality, .cached, .seeders].contains($0) }
    }

    /// How a source row's title can be chosen. "Add-on Text" needs add-ons.
    public var titleDisplays: [SourceTitleDisplay] {
        offersAddons ? SourceTitleDisplay.allCases : SourceTitleDisplay.allCases.filter { $0 != .addonName }
    }

    /// The Source Appearance this build draws with: the saved one, minus choices it doesn't offer.
    public func appearance(_ saved: SourceAppearance) -> SourceAppearance {
        guard !offersAddons else { return saved }
        var out = saved
        out.showRawText = false
        if !titleDisplays.contains(out.titleDisplay) { out.titleDisplay = .provider }
        return out
    }

    /// The sort rules and filters in force: rules this build doesn't offer are dropped, and the torrent filter is off.
    public func sourceSettings(_ saved: SourceSettings) -> SourceSettings {
        guard !offersAddons else { return saved }
        var out = saved
        out.categoryOrder = visibleCategories(saved.categoryOrder)
        out.sortRules = saved.sortRules.filter { sortKeys.contains($0.key) }
        out.filters.excludeUncached = false
        out.appearance = appearance(saved.appearance)
        return out
    }

    /// Whether this build shows `source` at all.
    public func allows(_ source: StreamSource) -> Bool {
        guard !offersAddons else { return true }
        if source.category == .addons { return false }
        if case .torrent = source.location { return false }
        return true
    }

    /// `source` as this build shows it: without release-scene labels, cache markers or seeders when those aren't offered.
    public func presented(_ source: StreamSource) -> StreamSource {
        guard !showsReleaseLabels else { return source }
        var out = source
        out.traits.quality = .unknown
        out.traits.releaseGroup = nil
        out.traits.isCached = nil
        out.traits.seeders = nil
        return out
    }

    /// The sources this build lists, as it shows them.
    public func prepare(_ sources: [StreamSource]) -> [StreamSource] {
        guard self != .full else { return sources }
        return sources.filter(allows).map(presented)
    }

    /// The label a release type gets, or nil when there is none or this build doesn't show them.
    public func releaseLabel(_ traits: StreamTraits) -> String? {
        guard showsReleaseLabels, traits.quality != .unknown else { return nil }
        return traits.quality.rawValue
    }

    /// Whether Play searches the viewer's sources for a film at this point in its release. The App Store build shows a
    /// film that is in cinemas or not out yet as information only.
    public func searchesSources(for status: HomeRelease.Status) -> Bool {
        guard !offersAddons else { return true }
        switch status {
        case .available, .unknown: return true
        case .inCinemas, .upcoming: return false
        }
    }
}
