import Foundation

struct PreviewError: LocalizedError {
    let errorDescription: String?
}

func writePreview(arguments: [String]) throws {
    guard arguments.count == 3 || arguments.count == 4 else {
        throw PreviewError(errorDescription: "Usage: remux-preview <input.mkv> <output.mp4> [full-size-bytes]")
    }
    let input = try Data(contentsOf: URL(fileURLWithPath: arguments[1]), options: .mappedIfSafe)
    let fullSize = arguments.count == 4 ? UInt64(arguments[3]) : UInt64(input.count)
    guard let fullSize, fullSize >= UInt64(input.count) else {
        throw PreviewError(errorDescription: "Full size must be at least the size of the input.")
    }

    let start = ContinuousClock.now
    var preview = MarqueeRemuxPreview()
    defer { marquee_remux_preview_free(&preview) }
    let status = input.withUnsafeBytes { inputBytes in
        marquee_remux_preview(inputBytes.bindMemory(to: UInt8.self).baseAddress, inputBytes.count, fullSize, &preview)
    }
    guard status == 0, let bytes = preview.data else {
        throw PreviewError(errorDescription: "Remux failed with status \(status). See MarqueeRemuxStatus in the C header.")
    }
    let elapsed = start.duration(to: .now)
    let output = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: bytes), count: preview.len, deallocator: .none)
    try output.write(to: URL(fileURLWithPath: arguments[2]), options: .atomic)
    print("Remuxed \(preview.len) bytes in \(elapsed)")
}

do {
    try writePreview(arguments: CommandLine.arguments)
} catch {
    FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
    exit(EXIT_FAILURE)
}
