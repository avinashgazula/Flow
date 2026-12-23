#if !os(tvOS)
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The picture each film was left on, for the screen that opens it again. Small copies in the caches folder, on this device
/// only: they show what was being watched, so they are never synced, and clearing the cache clears them.
enum LastFrames {
    private static let limit = 40
    private static let width = 960
    private static let queue = DispatchQueue(label: "app.flow.lastframes", qos: .utility)

    private static var folder: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("FlowLastFrames", isDirectory: true)
    }

    private static func file(_ id: String) -> URL { folder.appendingPathComponent(StableHash.hex(id) + ".jpg") }

    static func save(_ image: CGImage, for id: String) {
        queue.async {
            guard let small = scaled(image) else { return }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            guard let out = CGImageDestinationCreateWithURL(file(id) as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return }
            CGImageDestinationAddImage(out, small, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
            CGImageDestinationFinalize(out)
            prune()
        }
    }

    static func image(for id: String) async -> CGImage? {
        await withCheckedContinuation { done in
            queue.async {
                guard let source = CGImageSourceCreateWithURL(file(id) as CFURL, nil) else { return done.resume(returning: nil) }
                done.resume(returning: CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary))
            }
        }
    }

    static func remove(_ id: String) { queue.async { try? FileManager.default.removeItem(at: file(id)) } }

    private static func scaled(_ image: CGImage) -> CGImage? {
        guard image.width > width else { return image }
        let height = max(1, image.height * width / image.width)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    private static func prune() {
        let key = URLResourceKey.contentModificationDateKey
        guard let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [key]), files.count > limit else { return }
        func date(_ url: URL) -> Date { (try? url.resourceValues(forKeys: [key]).contentModificationDate) ?? .distantPast }
        for old in files.sorted(by: { date($0) > date($1) }).dropFirst(limit) { try? FileManager.default.removeItem(at: old) }
    }
}
#endif
