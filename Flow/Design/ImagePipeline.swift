import SwiftUI
import ImageIO
import CoreGraphics
import FlowKit

/// Decodes, downsamples and caches artwork, and extracts each image's ambient colour.
/// Downsampling to display size keeps memory flat while scrolling long shelves.
actor ImagePipeline {
    static let shared = ImagePipeline()

    private final class Box: @unchecked Sendable {
        let image: CGImage
        init(_ image: CGImage) { self.image = image }
    }

    private final class CancelFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false

        func cancel() {
            lock.lock()
            cancelled = true
            lock.unlock()
        }

        var isCancelled: Bool {
            lock.lock()
            defer { lock.unlock() }
            return cancelled
        }
    }

    private final class InflightEntry: @unchecked Sendable {
        let task: Task<CGImage?, Never>
        var waiters = 0
        init(task: Task<CGImage?, Never>) { self.task = task }
    }

    private final class OnceFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var consumed = false

        func take() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if consumed { return false }
            consumed = true
            return true
        }
    }

    nonisolated(unsafe) private let cache: NSCache<NSString, Box> = {
        let c = NSCache<NSString, Box>()
        c.totalCostLimit = 160 * 1024 * 1024
        return c
    }()
    private var inflight: [String: InflightEntry] = [:]
    private var prefetches: [String: Task<CGImage?, Never>] = [:]
    // Bound decode concurrency across all platforms so fast scrolling never saturates CoreGraphics threads.
    private static let decoderQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "app.flow.artwork"
        queue.qualityOfService = .userInitiated
        #if os(macOS)
        queue.maxConcurrentOperationCount = 6
        #else
        queue.maxConcurrentOperationCount = 4
        #endif
        return queue
    }()
    // Speculative prefetches decode on an isolated utility queue so offscreen art never contends with visible slots.
    private static let prefetchDecoderQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "app.flow.artwork.prefetch"
        queue.qualityOfService = .utility
        queue.maxConcurrentOperationCount = 1
        return queue
    }()
    /// The largest size each image has been decoded at, so a smaller request (a poster after the
    /// detail page showed it bigger) is answered from memory instead of decoding again.
    nonisolated(unsafe) private var largest: [String: Int] = [:]
    private let largestLock = NSLock()
    nonisolated(unsafe) private var logoTones: [URL: LogoTone] = [:]
    private let logoTonesLock = NSLock()
    private var colors: [URL: ArtworkColor] = [:]
    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache.shared
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.httpMaximumConnectionsPerHost = 8
        return URLSession(configuration: config)
    }()
    private let prefetchSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache.shared
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.httpMaximumConnectionsPerHost = 2
        return URLSession(configuration: config)
    }()

    /// The signed-in media servers, for the artwork that only loads with their token (see `StreamAuth.artworkHeaders`).
    /// Set by the app model whenever its servers change.
    nonisolated static var servers: [MediaServerConfig] {
        get { serversLock.withLock { serverList } }
        set { serversLock.withLock { serverList = newValue } }
    }
    nonisolated(unsafe) private static var serverList: [MediaServerConfig] = []
    private static let serversLock = NSLock()

    /// Memory-cached, synchronous lookup so cells can render instantly when scrolled back into view.
    nonisolated func cached(_ url: URL, maxPixel: Int) -> CGImage? {
        if let exact = cache.object(forKey: Self.key(url, maxPixel))?.image { return exact }
        let size = largestLock.withLock { largest[url.absoluteString] }
        // A hero-sized texture is expensive to upload when a small image will do.
        guard let size, size > maxPixel, size / 2 < maxPixel else { return nil }
        return cache.object(forKey: Self.key(url, size))?.image
    }

    private static func startFetchTask(url: URL, maxPixel: Int, priority: TaskPriority, session: URLSession, queue: OperationQueue) -> Task<CGImage?, Never> {
        Task.detached(priority: priority) { () -> CGImage? in
            var request = URLRequest(url: url)
            for (name, value) in StreamAuth.artworkHeaders(for: url, servers: Self.servers) { request.setValue(value, forHTTPHeaderField: name) }
            guard let (data, response) = try? await session.data(for: request, delegate: ArtworkRedirects.shared),
                  (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true else { return nil }
            guard !Task.isCancelled else { return nil }
            let cancelFlag = CancelFlag()
            return await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    queue.addOperation {
                        guard !cancelFlag.isCancelled, !Task.isCancelled else {
                            continuation.resume(returning: nil)
                            return
                        }
                        continuation.resume(returning: Self.downsample(data, maxPixel: maxPixel))
                    }
                }
            } onCancel: {
                cancelFlag.cancel()
            }
        }
    }

    private func storeDecoded(_ image: CGImage, url: URL, maxPixel: Int, key: NSString) {
        cache.setObject(Box(image), forKey: key, cost: image.bytesPerRow * image.height)
        largestLock.withLock {
            let keyString = url.absoluteString
            if largest.count >= 500 && largest[keyString] == nil { largest.removeAll(keepingCapacity: true) }
            if (largest[keyString] ?? 0) < maxPixel { largest[keyString] = maxPixel }
        }
    }

    private func finishWait(_ flag: OnceFlag, keyString: String, entry: InflightEntry) {
        guard flag.take() else { return }
        entry.waiters -= 1
        if entry.waiters <= 0, inflight[keyString] === entry {
            inflight[keyString] = nil
            entry.task.cancel()
        }
    }

    func image(_ url: URL, maxPixel: Int) async -> CGImage? {
        let key = Self.key(url, maxPixel)
        let keyString = key as String
        if let hit = cached(url, maxPixel: maxPixel) { return hit }
        let entry: InflightEntry
        if let running = inflight[keyString] {
            entry = running
        } else if let speculative = prefetches.removeValue(forKey: keyString), !speculative.isCancelled {
            // Adopt the in-flight prefetch rather than cancelling and restarting the network request.
            entry = InflightEntry(task: speculative)
            inflight[keyString] = entry
        } else {
            // Detached: decoding is the expensive part, and inheriting the actor would run every
            // image's decode one after another.
            let task = Self.startFetchTask(url: url, maxPixel: maxPixel, priority: .userInitiated, session: session, queue: Self.decoderQueue)
            entry = InflightEntry(task: task)
            inflight[keyString] = entry
        }
        entry.waiters += 1
        let flag = OnceFlag()
        let image = await withTaskCancellationHandler {
            await entry.task.value
        } onCancel: {
            Task { await self.finishWait(flag, keyString: keyString, entry: entry) }
        }
        finishWait(flag, keyString: keyString, entry: entry)
        if let image { storeDecoded(image, url: url, maxPixel: maxPixel, key: key) }
        return image
    }

    /// Warm upcoming artwork in the background without competing with visible UI fetches or decode slots.
    func prefetch(_ urls: [URL], maxPixel: Int, computeLogoTone: Bool = false) {
        for url in urls where cached(url, maxPixel: maxPixel) == nil {
            let key = Self.key(url, maxPixel)
            let keyString = key as String
            guard inflight[keyString] == nil, prefetches[keyString] == nil else { continue }
            let task = Self.startFetchTask(url: url, maxPixel: maxPixel, priority: .utility, session: prefetchSession, queue: Self.prefetchDecoderQueue)
            prefetches[keyString] = task
            Task { [weak self] in
                guard let self else { return }
                let image = await task.value
                await self.finishPrefetch(image, url: url, maxPixel: maxPixel, key: key, keyString: keyString, task: task, computeLogoTone: computeLogoTone)
            }
        }
    }

    private func finishPrefetch(_ image: CGImage?, url: URL, maxPixel: Int, key: NSString, keyString: String, task: Task<CGImage?, Never>, computeLogoTone: Bool) {
        if prefetches[keyString] == task { prefetches[keyString] = nil }
        if !task.isCancelled, let image {
            storeDecoded(image, url: url, maxPixel: maxPixel, key: key)
            if computeLogoTone, cachedLogoTone(url) == nil {
                Task.detached(priority: .utility) { [weak self] in
                    let tone = Self.computeLogoTone(of: image)
                    await self?.storeLogoTone(tone, for: url)
                }
            }
        }
    }

    private func storeLogoTone(_ tone: LogoTone, for url: URL) {
        logoTonesLock.withLock {
            if logoTones.count >= 500 && logoTones[url] == nil { logoTones.removeAll(keepingCapacity: true) }
            logoTones[url] = tone
        }
    }

    func clearMemoryCache() {
        cache.removeAllObjects()
        largestLock.withLock { largest.removeAll() }
        logoTonesLock.withLock { logoTones.removeAll() }
        colors.removeAll()
    }

    nonisolated func cachedLogoTone(_ url: URL) -> LogoTone? {
        logoTonesLock.withLock { logoTones[url] }
    }

    func logoTone(for url: URL, image: CGImage) async -> LogoTone {
        if let cached = cachedLogoTone(url) { return cached }
        let measured = await Task.detached(priority: .userInitiated) { Self.computeLogoTone(of: image) }.value
        storeLogoTone(measured, for: url)
        return measured
    }

    private nonisolated static func computeLogoTone(of image: CGImage) -> LogoTone {
        let width = 48
        let height = max(1, width * image.height / max(1, image.width))
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return .mid }
        var i = 0
        while i + 3 < bytes.count {
            let alpha = Int(bytes[i + 3])
            if alpha > 0, alpha < 255 {
                for c in 0..<3 { bytes[i + c] = UInt8(min(255, Int(bytes[i + c]) * 255 / alpha)) }
            }
            i += 4
        }
        return LogoTone.of(rgba: bytes)
    }

    func color(_ url: URL) async -> ArtworkColor? {
        if let known = colors[url] { return known }
        guard let image = await image(url, maxPixel: 64) else { return nil }
        let color = ArtworkColor(image: image)
        colors[url] = color
        return color
    }

    nonisolated static func key(_ url: URL, _ maxPixel: Int) -> NSString {
        "\(maxPixel)|\(url.absoluteString)" as NSString
    }

    nonisolated static func downsample(_ data: Data, maxPixel: Int) -> CGImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else { return nil }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options)
    }
}

/// A server that wants its token for artwork may answer with a redirect to wherever the picture really is (a metadata
/// add-on's image host): the token stays behind when the redirect leaves the server.
private final class ArtworkRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    static let shared = ArtworkRedirects()

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        guard let from = task.originalRequest?.url, let to = request.url else { return request }
        let sameOrigin = from.scheme?.lowercased() == to.scheme?.lowercased() && from.host?.lowercased() == to.host?.lowercased() && from.port == to.port
        if sameOrigin { return request }
        var stripped = request
        for name in ["X-Emby-Token", "X-Plex-Token", "Authorization"] { stripped.setValue(nil, forHTTPHeaderField: name) }
        return stripped
    }
}

/// The dominant, saturation-weighted colour of an image, tuned for use as a background glow.
struct ArtworkColor: Hashable, Sendable {
    let red: Double
    let green: Double
    let blue: Double

    init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    init(image: CGImage) {
        let size = 24
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        let space = CGColorSpaceCreateDeviceRGB()
        pixels.withUnsafeMutableBytes { buffer in
            if let ctx = CGContext(data: buffer.baseAddress, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                                   space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                ctx.interpolationQuality = .medium
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
            }
        }
        var r = 0.0, g = 0.0, b = 0.0, total = 0.0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let pr = Double(pixels[i]) / 255, pg = Double(pixels[i + 1]) / 255, pb = Double(pixels[i + 2]) / 255
            let maxC = max(pr, pg, pb), minC = min(pr, pg, pb)
            let saturation = maxC == 0 ? 0 : (maxC - minC) / maxC
            // Favour vivid, mid-bright pixels; ignore near-black letterboxing and blown highlights.
            let weight = 0.04 + saturation * saturation * (maxC > 0.12 && maxC < 0.97 ? 1 : 0.15)
            r += pr * weight; g += pg * weight; b += pb * weight; total += weight
        }
        guard total > 0 else { self.init(red: 0.2, green: 0.2, blue: 0.25); return }
        self.init(red: r / total, green: g / total, blue: b / total)
    }

    /// Normalised to a rich but dark tone that white text always reads on.
    var glow: Color {
        let maxC = max(red, green, blue, 0.001)
        let target = 0.62
        let k = target / maxC
        return Color(red: min(1, red * k), green: min(1, green * k), blue: min(1, blue * k))
    }

    var base: Color { Color(red: red, green: green, blue: blue) }
}

/// Artwork view: downsampled, cached, cross-fades in, and falls back to generated art.
struct RemoteImage: View {
    @Environment(\.arrivalAnimation) private var arrivalAnimation
    let url: URL?
    var contentMode: ContentMode = .fill
    /// Longest edge to decode, in pixels. Keep close to the on-screen size.
    var maxPixel: Int = 720
    /// When set, a typographic poster is drawn if the image is missing or fails.
    var fallbackTitle: String?
    /// Tried when `url` fails, e.g. the plain poster behind an enhanced one.
    var fallbackURL: URL?
    /// False over another picture, which shows until this one is there.
    var fillsWhileLoading = true
    /// How the picture comes in, when not as every other does. Reduce Motion still wins.
    var arrival: Animation?

    @State private var image: CGImage?
    @State private var loadedURL: URL?
    @State private var failed = false

    var body: some View {
        let displayImage = (loadedURL == url ? image : nil) ?? url.flatMap { ImagePipeline.shared.cached($0, maxPixel: maxPixel) }
        // A failure belongs to the address that failed, not to the one that replaced it.
        let failed = failed && loadedURL == url
        // Always take exactly the offered size: a `.fill` image's natural size must never
        // leak into layout (it would widen whole columns).
        Color.clear
            .overlay {
                if let displayImage {
                    Image(decorative: displayImage, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: contentMode)
                        .transition(.opacity)
                } else if failed || url == nil, let fallbackTitle {
                    GeneratedArtwork(title: fallbackTitle)
                } else if fillsWhileLoading {
                    Rectangle().fill(failed || url == nil ? Theme.Palette.surface : Theme.Palette.tint2)
                        .overlay {
                            if failed && fallbackTitle == nil {
                                Image(systemName: "photo").foregroundStyle(Theme.Palette.textTertiary)
                            }
                        }
                }
            }
            .clipped()
            .task(id: url) { await load() }
    }

    private func load() async {
        guard let url else { image = nil; loadedURL = nil; return }
        if let hit = ImagePipeline.shared.cached(url, maxPixel: maxPixel) {
            if image !== hit || loadedURL != url {
                image = hit
                loadedURL = url
            }
            return
        }
        // What was here for another address isn't shown for this one (`body` looks at `loadedURL`), so a new card has nothing to
        // change yet: each change here drew every card of a row once more, just as the row came into view.
        if image != nil { image = nil }
        var loaded = await ImagePipeline.shared.image(url, maxPixel: maxPixel)
        if loaded == nil, !Task.isCancelled, let fallbackURL, fallbackURL != url {
            loaded = await ImagePipeline.shared.image(fallbackURL, maxPixel: maxPixel)
        }
        // A download that failed once stayed blank until the card was scrolled away and back.
        if loaded == nil, !Task.isCancelled {
            loadedURL = url
            failed = true
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            loaded = await ImagePipeline.shared.image(url, maxPixel: maxPixel)
        }
        guard !Task.isCancelled else { return }
        withAnimation(arrivalAnimation == nil ? nil : arrival ?? arrivalAnimation) {
            image = loaded
            loadedURL = url
            failed = loaded == nil
        }
        #if DEBUG && !os(macOS)
        if loaded != nil { BrowseCheck.shown(maxPixel: maxPixel) }
        #endif
    }
}

/// A plain panel carrying the title, for titles without artwork: flat ink, set in system type.
struct GeneratedArtwork: View {
    let title: String

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .bottomLeading) {
                Theme.Palette.control
                Text(title)
                    .font(Theme.Typeface.artworkTitle(max(11, proxy.size.width * 0.115)))
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .lineLimit(4)
                    .minimumScaleFactor(0.5)
                    .padding(proxy.size.width * 0.09)
            }
        }
    }
}

/// The page ground. It once took a wash of colour from the artwork; now it is the theme's own ground,
/// so the artwork arguments stay (every screen still passes them) and nothing is drawn from them.
struct AmbientBackground: View {
    let url: URL?
    var intensity: Double = 1

    var body: some View {
        PageGround()
    }
}
