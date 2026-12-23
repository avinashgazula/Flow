import SwiftUI
import FlowKit

/// Online subtitle search (OpenSubtitles, SubDL, Wyzie, SubSource) plus timing offset.
struct SubtitlePickerView: View {
    let session: PlaybackSession
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var tracks: [SubtitleTrackInfo] = []
    @State private var loading = true
    @State private var loadingTrack: String?
    /// Which language's results are listed: empty for the viewer's preferred languages, else one language code.
    @State private var language = ""

    /// The preferred languages first, then the common ones, each once.
    private var languageChoices: [String] {
        var seen = Set<String>()
        let common = ["en", "es", "fr", "de", "it", "pt", "nl", "sv", "da", "no", "fi", "pl", "tr", "ar", "hi", "ja", "ko", "zh"]
        return (model.settings.subtitles.preferredLanguages + common).filter { seen.insert($0).inserted }
    }

    var body: some View {
        NavigationStack {
            FilmList {
                Section {
                    Button {
                        Task { await session.turnOffSubtitles(); dismiss() }
                    } label: {
                        HStack {
                            Text("Off")
                            Spacer()
                            if !session.showsSubtitles { Image(systemName: "checkmark") }
                        }
                    }
                }
                Section(film: "Timing") {
                    HStack {
                        Text("Offset")
                        Spacer()
                        if abs(session.subtitleOffset) > 0.01 {
                            Button("Reset") { session.subtitleOffset = 0 }
                                .font(Theme.Typeface.caption)
                                .foregroundStyle(Theme.Palette.muted)
                                .padding(.trailing, 4)
                        }
                        Button { session.subtitleOffset -= 0.25 } label: {
                            Image(systemName: "minus.circle")
                                #if !os(tvOS)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                                #endif
                        }
                        .accessibilityLabel("Earlier by a Quarter Second")
                        Text(String(format: "%+.2fs", session.subtitleOffset)).monospacedDigit().frame(minWidth: 70)
                        Button { session.subtitleOffset += 0.25 } label: {
                            Image(systemName: "plus.circle")
                                #if !os(tvOS)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                                #endif
                        }
                        .accessibilityLabel("Later by a Quarter Second")
                    }
                    .buttonStyle(.borderless)
                    #if !os(tvOS)
                    .sensoryFeedback(.selection, trigger: session.subtitleOffset)
                    #endif
                }
                Section {
                    FilmPicker("Language", selection: $language) {
                        Text("Preferred Languages").tag("")
                        ForEach(languageChoices, id: \.self) { code in
                            Text(LanguageName.display(code)).tag(code)
                        }
                    }
                    #if os(tvOS)
                    // Apple TV's own style lays every language side by side, a letter each.
                    .pickerStyle(.navigationLink)
                    #endif
                    if loading {
                        HStack { ProgressView(); Text("Searching…").foregroundStyle(.secondary) }
                    } else if tracks.isEmpty {
                        Text(model.subtitleProviders().isEmpty
                             ? "Add a subtitle source key in Settings → Account → Subtitle Sources."
                             : "No subtitles found.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(tracks) { track in
                        Button {
                            loadingTrack = track.id
                            Task {
                                await session.selectSubtitle(track)
                                loadingTrack = nil
                                dismiss()
                            }
                        } label: {
                            HStack {
                                // "English · OpenSubtitles" over the release it was timed to, which is what tells two apart.
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        // Downloaded from a subtitle site, as opposed to the stream's own tracks.
                                        Image(systemName: "arrow.down.circle").font(.caption).foregroundStyle(.secondary)
                                            .accessibilityLabel("Downloaded")
                                        Text("\(track.languageName) · \(track.provider)").font(Theme.Typeface.rowTitle).foregroundStyle(Theme.Palette.fg).lineLimit(1)
                                        if track.hearingImpaired {
                                            Image(systemName: "ear").font(.caption).accessibilityLabel("For the hard of hearing")
                                        }
                                    }
                                    if !track.release.isEmpty {
                                        Text(track.release).font(Theme.Typeface.caption).foregroundStyle(Theme.Palette.muted).lineLimit(1).truncationMode(.middle)
                                    }
                                }
                                Spacer()
                                if loadingTrack == track.id { ProgressView() }
                                else if session.subtitleTrack?.id == track.id { Image(systemName: "checkmark") }
                            }
                        }
                    }
                } header: {
                    FilmSectionHeader("Online")
                }
            }
            .navigationTitle("Subtitles")
            .inlineNavigationTitle()
            .sheetDoneButton { dismiss() }
            .task(id: language) {
                loading = true
                let found = await SubtitleSearch.search(model.subtitleProviders(), request: session.request,
                                                        languages: language.isEmpty ? model.settings.subtitles.preferredLanguages : [language],
                                                        hearingImpaired: model.settings.subtitles.subtitleType == .sdh)
                guard !Task.isCancelled else { return }
                tracks = found
                loading = false
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 520)
        #elseif os(tvOS)
        // Wide enough to read the release a file was timed to.
        .frame(minWidth: 1100, minHeight: 800)
        #endif
    }
}
