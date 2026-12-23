#if os(iOS)
import SwiftUI
import AVKit
import FlowKit

/// A live channel's controls on iPhone and iPad, laid out as the film player's are: Close and where to play it along the
/// top, and along the foot what is on, how far through it is, and the channels either side. They sit on the picture over a
/// shade rather than in a box, which covered a quarter of an iPhone held sideways.
struct LiveControls: View {
    let channel: Channel
    let epg: EPG
    let canZap: Bool
    let isPaused: Bool
    /// Nothing to pause until there is a picture.
    let canPause: Bool
    /// Nil for the built-in decoder, which draws on its own layer: no Picture in Picture or AirPlay from it.
    let pip: AVPictureInPictureController?
    let airPlays: Bool
    let tracks: LiveTracks?
    let close: () -> Void
    let toggle: () -> Void
    let previous: () -> Void
    let next: () -> Void

    var body: some View {
        ZStack {
            LinearGradient(stops: [.init(color: .black.opacity(0.5), location: 0), .init(color: .clear, location: 0.24),
                                   .init(color: .clear, location: 0.5), .init(color: .black.opacity(0.82), location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .allowsHitTesting(false)
            VStack(spacing: 0) {
                HStack {
                    PlayerCluster {
                        ClusterButton(systemImage: "xmark", label: "Close", action: close)
                        if let pip { ClusterButton(systemImage: "pip.enter", label: "Picture in Picture") { pip.startPictureInPicture() } }
                        if airPlays {
                            RoutePicker().frame(width: 44, height: 44).accessibilityLabel("AirPlay")
                        }
                    }
                    Spacer(minLength: 0)
                    if let tracks, tracks.offersChoice { trackMenu(tracks) }
                }
                Spacer(minLength: 0)
                TimelineView(.periodic(from: .now, by: 30)) { context in foot(at: context.date) }
            }
            .padding(.horizontal, Platform.isPhone ? 16 : 28)
            .padding(.vertical, 8)
        }
        // Sideways on a phone the accessibility sizes would cover the picture.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    private func foot(at date: Date) -> some View {
        let (now, upcoming) = epg.nowAndNext(for: channel.epgID, at: date)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .bottom, spacing: Theme.Space.s) {
                if channel.logoURL != nil { ChannelLogo(channel: channel, size: 40).shadow(color: .black.opacity(0.4), radius: 4) }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 7) {
                        Text("LIVE")
                            .font(Theme.Typeface.micro)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color(red: 0.86, green: 0.15, blue: 0.13), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                            .fixedSize()
                        if now != nil { Text(channel.name).font(Theme.Typeface.facts).foregroundStyle(.white.opacity(0.85)).lineLimit(1) }
                    }
                    // Without a guide the channel is the title.
                    Text(now?.title ?? channel.name)
                        .font(Theme.Typeface.titleFace(Platform.isPhone ? 22 : 26, .title3))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    if let upcoming {
                        (Text("Next ") + Text(upcoming.start, style: .time) + Text(" · \(upcoming.title)"))
                            .font(Theme.Typeface.facts)
                            .foregroundStyle(.white.opacity(0.7))
                            .lineLimit(1)
                    }
                }
                .shadow(color: .black.opacity(0.5), radius: 6)
                Spacer(minLength: 8)
                PlayerCluster {
                    ClusterButton(systemImage: isPaused ? "play.fill" : "pause.fill", label: isPaused ? "Play" : "Pause", action: toggle)
                        .disabled(!canPause)
                        .opacity(canPause ? 1 : 0.4)
                    if canZap {
                        ClusterButton(systemImage: "chevron.up", label: "Previous Channel", action: previous)
                        ClusterButton(systemImage: "chevron.down", label: "Next Channel", action: next)
                    }
                }
            }
            if let now {
                HStack(spacing: 10) {
                    Text(now.start, style: .time)
                    ProgressCapsule(value: min(1, max(0, date.timeIntervalSince(now.start) / max(1, now.end.timeIntervalSince(now.start)))), height: 4)
                        .frame(maxWidth: .infinity)
                    Text(now.end, style: .time)
                }
                .font(Theme.Typeface.facts)
                .foregroundStyle(.white.opacity(0.85))
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func trackMenu(_ tracks: LiveTracks) -> some View {
        Menu {
            if tracks.audio.count > 1 {
                Picker("Audio", selection: Binding(get: { tracks.chosenAudio }, set: { tracks.chooseAudio($0) })) {
                    ForEach(Array(tracks.audio.enumerated()), id: \.offset) { index, option in Text(option.displayName).tag(Int?.some(index)) }
                }
            }
            if !tracks.subtitles.isEmpty {
                Picker("Subtitles", selection: Binding(get: { tracks.chosenSubtitle }, set: { tracks.chooseSubtitle($0) })) {
                    Text("Off").tag(Int?.none)
                    ForEach(Array(tracks.subtitles.enumerated()), id: \.offset) { index, option in Text(option.displayName).tag(Int?.some(index)) }
                }
            }
        } label: {
            Image(systemName: "captions.bubble")
                .font(.system(size: 18))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .padding(2)
        .playerCapsule()
        .accessibilityLabel("Audio and Subtitles")
    }
}

/// The sound and subtitles a channel carries, for the channels that carry more than one.
@MainActor @Observable
final class LiveTracks {
    private(set) var audio: [AVMediaSelectionOption] = []
    private(set) var subtitles: [AVMediaSelectionOption] = []
    private(set) var chosenAudio: Int?
    private(set) var chosenSubtitle: Int?
    @ObservationIgnored private var item: AVPlayerItem?
    @ObservationIgnored private var audioGroup: AVMediaSelectionGroup?
    @ObservationIgnored private var subtitleGroup: AVMediaSelectionGroup?

    var offersChoice: Bool { audio.count > 1 || !subtitles.isEmpty }

    func load(from item: AVPlayerItem) async {
        let audible = try? await item.asset.loadMediaSelectionGroup(for: .audible)
        let legible = try? await item.asset.loadMediaSelectionGroup(for: .legible)
        guard !Task.isCancelled else { return }
        self.item = item
        audioGroup = audible
        subtitleGroup = legible
        audio = audible?.options ?? []
        subtitles = (legible?.options ?? []).filter { !$0.hasMediaCharacteristic(.containsOnlyForcedSubtitles) }
        let selection = item.currentMediaSelection
        chosenAudio = audible.flatMap { selection.selectedMediaOption(in: $0) }.flatMap { audio.firstIndex(of: $0) }
        chosenSubtitle = legible.flatMap { selection.selectedMediaOption(in: $0) }.flatMap { subtitles.firstIndex(of: $0) }
    }

    func chooseAudio(_ index: Int?) {
        guard let item, let audioGroup, let index, audio.indices.contains(index) else { return }
        item.select(audio[index], in: audioGroup)
        chosenAudio = index
    }

    func chooseSubtitle(_ index: Int?) {
        guard let item, let subtitleGroup else { return }
        item.select(index.flatMap { subtitles.indices.contains($0) ? subtitles[$0] : nil }, in: subtitleGroup)
        chosenSubtitle = index
    }

    func clear() {
        item = nil
        audioGroup = nil
        subtitleGroup = nil
        audio = []
        subtitles = []
        chosenAudio = nil
        chosenSubtitle = nil
    }
}
#endif
