#if !os(macOS)
import AVFoundation
import AVKit
import CoreMedia

/// The stream's own subtitles as text, kept back from Apple's player so Marquee draws them. Left to that player, a change of
/// font or size waited for the next line, or in an MP4 never came, and every line sat in a grey box whatever the viewer had
/// chosen. A picture in a small window or on another screen has only what Apple's player draws, so there it gets them back.
/// Not on the Mac, whose full screen is a window of the system player's own.
@MainActor
@Observable
final class StreamCaptions: NSObject, AVPlayerItemLegibleOutputPushDelegate {
    struct Lines: Equatable {
        /// Lines the stream puts in the upper half, clear of names and signs at the foot of the picture.
        var top: AttributedString?
        var bottom: AttributedString?
        var isEmpty: Bool { top == nil && bottom == nil }
    }

    private(set) var lines = Lines()
    @ObservationIgnored private weak var item: AVPlayerItem?
    @ObservationIgnored private var output: AVPlayerItemLegibleOutput?
    @ObservationIgnored private var shownOption: AVMediaSelectionOption?
    @ObservationIgnored private var inSmallWindow = false { didSet { share() } }
    private var elsewhere: Bool { inSmallWindow || onAnotherScreen }
    #if DEBUG
    var drawnByTheSystem: Bool { elsewhere }
    #endif
    #if os(iOS)
    @ObservationIgnored private(set) weak var window: AVPictureInPictureController?
    #endif
    /// AirPlay, or a display on a cable.
    @ObservationIgnored var onAnotherScreen = false { didSet { share() } }

    /// Takes over from here on for this item; whatever the last one showed goes.
    func attach(to item: AVPlayerItem) {
        clear()
        self.item = item
        output = nil
        shownOption = nil
        share()
    }

    /// Keeps the lines from Apple's player, or lets it draw them, as things stand.
    private func share() {
        guard let item else { return }
        if elsewhere { clear() }
        if let output {
            // One output for the whole film: with it taken away and put back, the line Apple's player had drawn stayed for good.
            if output.suppressesPlayerRendering == elsewhere {
                output.suppressesPlayerRendering = !elsewhere
                if !elsewhere { readAgain(item) }
            }
            return
        }
        let output = AVPlayerItemLegibleOutput()
        output.suppressesPlayerRendering = !elsewhere
        output.textStylingResolution = .sourceAndRulesOnly
        output.setDelegate(self, queue: .main)
        item.add(output)
        self.output = output
    }

    /// Taking the lines back makes Apple's player drop those it had already read, so a stream lost what was said in the next
    /// quarter of a minute. Choosing the same subtitle again has it read them once more.
    private func readAgain(_ item: AVPlayerItem) {
        Task { [weak self] in
            guard let group = try? await item.asset.loadMediaSelectionGroup(for: .legible),
                  let self, self.item === item, !elsewhere,
                  let option = item.currentMediaSelection.selectedMediaOption(in: group) else { return }
            item.select(nil, in: group)
            item.select(option, in: group)
        }
    }

    /// The player only speaks up at the next line, so one that was on screen goes as soon as its subtitle does.
    func selectionChanged(to option: AVMediaSelectionOption?) {
        if option == nil || (shownOption != nil && shownOption != option) { clear() }
        shownOption = option
    }

    func clear() {
        if !lines.isEmpty { lines = Lines() }
    }

    nonisolated func legibleOutput(_ output: AVPlayerItemLegibleOutput, didOutputAttributedStrings strings: [NSAttributedString],
                                   nativeSampleBuffers: [Any], forItemTime itemTime: CMTime) {
        let next = Self.lines(strings)
        let sender = ObjectIdentifier(output)
        MainActor.assumeIsolated {
            guard self.output.map(ObjectIdentifier.init) == sender, !elsewhere, next != lines else { return }
            lines = next
        }
    }

    /// After a jump or another choice of track, what was on screen no longer belongs there.
    nonisolated func outputSequenceWasFlushed(_ output: AVPlayerItemOutput) {
        let sender = ObjectIdentifier(output)
        MainActor.assumeIsolated {
            guard self.output.map(ObjectIdentifier.init) == sender else { return }
            clear()
        }
    }

    private nonisolated static func lines(_ strings: [NSAttributedString]) -> Lines {
        let position = NSAttributedString.Key(kCMTextMarkupAttribute_OrthogonalLinePositionPercentageRelativeToWritingDirection as String)
        var top: [AttributedString] = [], bottom: [AttributedString] = []
        for string in strings {
            guard !string.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            let text = emphasised(string)
            let percent = (string.attribute(position, at: 0, effectiveRange: nil) as? NSNumber)?.doubleValue
            if let percent, percent < 50 { top.append(text) } else { bottom.append(text) }
        }
        return Lines(top: joined(top), bottom: joined(bottom))
    }

    private nonisolated static func joined(_ parts: [AttributedString]) -> AttributedString? {
        guard var all = parts.first else { return nil }
        for part in parts.dropFirst() { all += AttributedString("\n") + part }
        return all
    }

    /// The film's own italics and bold, which say who is off screen or what is stressed. The rest of the look is the viewer's.
    private nonisolated static func emphasised(_ string: NSAttributedString) -> AttributedString {
        let italic = NSAttributedString.Key(kCMTextMarkupAttribute_ItalicStyle as String)
        let bold = NSAttributedString.Key(kCMTextMarkupAttribute_BoldStyle as String)
        var text = AttributedString()
        string.enumerateAttributes(in: NSRange(location: 0, length: string.length)) { attributes, range, _ in
            var run = AttributedString(string.attributedSubstring(from: range).string)
            var intent: InlinePresentationIntent = []
            if (attributes[italic] as? NSNumber)?.boolValue == true { intent.insert(.emphasized) }
            if (attributes[bold] as? NSNumber)?.boolValue == true { intent.insert(.stronglyEmphasized) }
            if !intent.isEmpty { run.inlinePresentationIntent = intent }
            text += run
        }
        return text
    }
}

#if os(iOS)
extension StreamCaptions {
    /// The small window of the picture now on screen, or none (the built-in player has no such window). A window that goes with its
    /// picture needn't say that it closed, and the subtitles stayed the system's from then on, in its grey box.
    func follow(_ controller: AVPictureInPictureController?) {
        guard window !== controller else { return }
        window = controller
        controller?.delegate = self
        if controller?.isPictureInPictureActive != true, inSmallWindow { inSmallWindow = false }
    }
}

extension StreamCaptions: AVPictureInPictureControllerDelegate {
    nonisolated func pictureInPictureControllerWillStartPictureInPicture(_ controller: AVPictureInPictureController) {
        MainActor.assumeIsolated { inSmallWindow = true }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        MainActor.assumeIsolated { inSmallWindow = false }
    }

    nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController, failedToStartPictureInPictureWithError error: any Error) {
        MainActor.assumeIsolated { inSmallWindow = false }
    }
}
#endif
#endif
