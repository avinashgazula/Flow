#if os(iOS)
import SwiftUI
import FlowKit

/// Fine control over how subtitles look and when they appear, plus playback speed, in a sheet so the
/// picture stays put behind it.
struct AdvancedPlayerOptions: View {
    let session: PlaybackSession
    let media: PlayerMediaOptions
    let showSearch: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// The boost while the slider is held; applied on release, since each change reloads the stream.
    @State private var boostDraft: Double?

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            FilmForm {
                Section {
                    SubtitleOverlay(text: "The quick brown fox jumps over the lazy dog.", settings: model.settings.subtitles)
                        .frame(height: 96)
                        .background(LinearGradient(colors: [.gray, .black], startPoint: .top, endPoint: .bottom))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                        .accessibilityHidden(true)
                    LabeledContent("Current", value: media.subtitleSummary(for: session))
                    delay
                    VStack(alignment: .leading, spacing: 4) {
                        LabeledContent("Size", value: String(format: "%.0f%%", model.settings.subtitles.fontScale * 100))
                        Slider(value: $model.settings.subtitles.fontScale, in: 0.5...2.0, step: 0.05)
                    }
                    FilmPicker("Font", selection: $model.settings.subtitles.font) {
                        ForEach(SubtitleFont.allCases) { Text($0.title).tag($0) }
                    }
                    FilmPicker("Colour", selection: $model.settings.subtitles.color) {
                        ForEach(SubtitleColor.allCases) { Text($0.title).tag($0) }
                    }
                    FilmPicker("Edge", selection: $model.settings.subtitles.edgeStyle) {
                        ForEach(SubtitleEdgeStyle.allCases) { Text($0.title).tag($0) }
                    }
                    FilmPicker("Background", selection: Binding(get: { model.settings.subtitles.background.choice }, set: { model.settings.subtitles.background = $0 })) {
                        ForEach(SubtitleBackground.choices) { Text($0.title).tag($0) }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        LabeledContent("Position", value: positionLabel(model.settings.subtitles.verticalPosition))
                        Slider(value: $model.settings.subtitles.verticalPosition, in: 0...0.4, step: 0.02)
                    }
                    Button("Get More Subtitles…") {
                        dismiss()
                        showSearch()
                    }
                } header: {
                    FilmSectionHeader("Subtitles")
                } footer: { FilmFooter {
                    Text("Font, size, colour, edge, background and position apply to every subtitle except the pictures some discs use. Weight, opacity and ASS styling are in Settings.")
                } }
                Section {
                    volumeBoost
                } header: {
                    FilmSectionHeader("Audio")
                } footer: { FilmFooter {
                    Text(session.volumeBoostHeadroom > 0
                         ? "Gives back the loudness Dolby Digital soundtracks hold in reserve: this one plays up to \(session.volumeBoostHeadroom) dB louder. Applies straight away and stays on for other films."
                         : "Volume Boost works on Dolby Digital and Dolby Digital Plus soundtracks in MKV files that leave headroom in their mix.")
                } }
                Section(film: "Playback") {
                    FilmPicker("Speed", selection: Binding(get: { media.speed }, set: { media.setSpeed($0) })) {
                        ForEach(PlaybackSpeed.choices, id: \.self) { Text(PlaybackSpeed.label($0)).tag($0) }
                    }
                }
            }
            .navigationTitle("Advanced Options")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Close")
                        // Paper, not the stock tint: yellow is for the next action and selection.
                        .tint(Theme.Palette.text)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
    }

    /// Nudges in quarter-second steps, which is as fine as a person can judge by eye.
    private var delay: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Delay")
                Spacer()
                if abs(session.subtitleOffset) > 0.01 {
                    Button("Reset") { session.subtitleOffset = 0 }
                        .font(Theme.Typeface.caption)
                        .foregroundStyle(Theme.Palette.muted)
                        .padding(.trailing, 4)
                }
                Button { session.subtitleOffset -= 0.25 } label: {
                    Image(systemName: "minus.circle")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Show subtitles earlier")
                Text(String(format: "%+.2f s", session.subtitleOffset))
                    .monospacedDigit()
                    .frame(minWidth: 72)
                Button { session.subtitleOffset += 0.25 } label: {
                    Image(systemName: "plus.circle")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Show subtitles later")
            }
            .buttonStyle(.borderless)
            .sensoryFeedback(.selection, trigger: session.subtitleOffset)
            .disabled(!session.canDelaySubtitles)
            Text("Positive shows subtitles later. Only for subtitles Marquee loads itself.")
                .font(Theme.Typeface.caption)
                .foregroundStyle(Theme.Palette.textSecondary)
            if session.canAutoSync {
                Button { session.autoSyncSubtitles() } label: {
                    HStack {
                        Label("Auto-sync (Beta)", systemImage: "waveform")
                        Spacer()
                        if session.isAutoSyncing { ProgressView() }
                    }
                }
                .disabled(session.isAutoSyncing)
            }
        }
    }

    /// In whole decibels up to what this soundtrack can give: anything past its headroom changes nothing.
    private var volumeBoost: some View {
        let headroom = session.volumeBoostHeadroom
        let current = boostDraft.map { Int($0.rounded()) } ?? min(model.settings.playback.volumeBoostDB, headroom)
        return VStack(alignment: .leading, spacing: 4) {
            LabeledContent("Volume Boost", value: current > 0 ? "+\(current) dB" : "Off")
            if headroom > 0 {
                Slider(value: Binding(get: { boostDraft ?? Double(current) }, set: { boostDraft = $0 }), in: 0...Double(headroom), step: 1) { editing in
                    guard !editing, let draft = boostDraft else { return }
                    session.setVolumeBoost(Int(draft.rounded()))
                    boostDraft = nil
                }
            }
        }
    }

    private func positionLabel(_ value: Double) -> String {
        value <= 0 ? "Default" : String(format: "+%.0f%%", value * 100)
    }
}
#endif
