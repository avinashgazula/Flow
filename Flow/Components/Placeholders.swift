import SwiftUI
import FlowKit

// What stands where titles are still loading. Each takes the room of the card it waits for, words included, so nothing
// below moves when the titles arrive.

/// The room a `PosterFilmCard` takes: its poster, and the lines under it that the settings ask for.
struct PosterCardGhost: View {
    /// Nil fills a grid column, as the card does.
    var width: CGFloat? = Platform.posterWidth
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Color.clear.aspectRatio(2.0 / 3.0, contentMode: .fit).fixedSize(horizontal: false, vertical: true)
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.artwork, style: .continuous).fill(Theme.Palette.tint2))
                .frame(width: width)
            VStack(alignment: .leading, spacing: 2) {
                if model.settings.general.showPosterTitles {
                    // A phone's poster keeps two lines for a name (see `FilmCard`).
                    GhostWords(lines: Platform.isPhone ? 2 : 1, font: Theme.Typeface.cardTitle, share: 0.8)
                }
                GhostWords(font: Theme.Typeface.facts, share: 0.4)
            }
        }
        .accessibilityHidden(true)
    }
}

/// A bar where a line of words will be, in exactly that line's height.
struct GhostWords: View {
    var lines = 1
    let font: Font
    /// How much of the width the bar runs across.
    let share: CGFloat

    var body: some View {
        Text(verbatim: lines > 1 ? " \n " : " ")
            .font(font)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay {
                GeometryReader { proxy in
                    let line = proxy.size.height / CGFloat(lines)
                    Capsule().fill(Theme.Palette.tint2)
                        .frame(width: proxy.size.width * share, height: line * 0.5)
                        .offset(y: line * 0.25)
                }
            }
    }
}

/// A `PosterGrid` still loading: the same columns, about a screenful of them.
struct PosterGridPlaceholder: View {
    var count = Platform.isPhone ? 12 : 18

    var body: some View {
        LazyVGrid(columns: PosterGrid.columns, spacing: Theme.Space.cardRow) {
            ForEach(0..<count, id: \.self) { _ in PosterCardGhost(width: nil) }
        }
        .padding(.horizontal, Theme.Space.gutter)
        .shimmering()
        .loadingLabel()
    }
}

/// A shelf still loading: its heading, and a row of the cards it will hold.
struct ShelfPlaceholder: View {
    let title: String
    /// Stills rather than posters (Up Next, Upcoming).
    var landscape = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            SectionHeader<Route>(title)
            HStack(alignment: .top, spacing: Theme.Space.card) {
                ForEach(0..<8, id: \.self) { _ in
                    if landscape { LandscapeCardGhost(width: Platform.landscapeWidth) } else { PosterCardGhost() }
                }
            }
            .padding(.horizontal, Theme.Space.gutter)
            // As much air as the row itself leaves for a card to grow in focus.
            .padding(.vertical, Platform.isTV ? 36 : 6)
            // The minimum lets the row be narrower than its posters, so it never widens the page it is loading on.
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .clipped()
            .shimmering()
        }
        .loadingLabel("Loading \(title)")
    }
}

/// List rows still loading: a picture and two lines each, as in Watch History.
struct RowsPlaceholder: View {
    var count = 8

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            ForEach(0..<count, id: \.self) { _ in
                HStack(spacing: Theme.Space.m) {
                    RoundedRectangle(cornerRadius: Theme.Radius.artwork, style: .continuous)
                        .frame(width: 96 * Theme.scale, height: 54 * Theme.scale)
                    VStack(alignment: .leading, spacing: Theme.Space.xs) {
                        Capsule().frame(width: 180 * Theme.scale, height: 12 * Theme.scale)
                        Capsule().frame(width: 90 * Theme.scale, height: 10 * Theme.scale)
                    }
                }
            }
        }
        .foregroundStyle(Theme.Palette.tint2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Theme.Space.gutter)
        .shimmering()
        .loadingLabel()
    }
}

extension EnvironmentValues {
    var arrivalAnimation: Animation? { accessibilityReduceMotion ? nil : Theme.Motion.fade }
}

private struct ArrivalFade: ViewModifier {
    let waiting: Bool
    @Environment(\.arrivalAnimation) private var animation

    func body(content: Content) -> some View {
        content.animation(animation, value: waiting)
    }
}

extension View {
    func arrivalFade(while waiting: Bool) -> some View {
        modifier(ArrivalFade(waiting: waiting))
    }

    /// Grey shapes say nothing to VoiceOver, where a spinner said it was in progress.
    func loadingLabel(_ label: String = "Loading") -> some View {
        accessibilityElement(children: .ignore).accessibilityLabel(Text(label))
    }
}
