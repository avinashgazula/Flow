import SwiftUI
import FlowKit

/// What a page lies on: the theme's paper and, in the four themes taken from the app icons, the leather or marble they are made of.
/// It fills the screen and stays put while the page scrolls over it. With Increase Contrast on it is the plain paper, so
/// that nothing runs behind the words. scripts/render-materials.py draws the pictures.
struct PageGround: View {
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Theme.Palette.bg
            .overlay {
                if contrast != .increased, let material = ThemeState.shared.choice.material {
                    switch material {
                    case .leather:
                        Image(decorative: material.picture(of: ThemeState.shared.choice))
                            .resizable(resizingMode: .tile)
                    case .marble:
                        Image(decorative: material.picture(of: ThemeState.shared.choice))
                            .resizable()
                            .scaledToFill()
                    }
                }
            }
            .clipped()
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The top of the page's own ground laid over what scrolls beneath it, fading out downwards: the same stretch of stone or hide as the one
/// behind it, so only the content seems to go. It fills the page it is put over, and draws no more than the strip.
struct PageGroundFade: View {
    let height: CGFloat

    static let stops: [Gradient.Stop] = [.init(color: .black, location: 0), .init(color: .black.opacity(0.85), location: 0.6), .init(color: .clear, location: 1)]

    var body: some View {
        GeometryReader { proxy in
            PageGround()
                .frame(width: proxy.size.width, height: proxy.size.height)
                .frame(height: height, alignment: .top)
                .clipped()
                .mask(LinearGradient(stops: Self.stops, startPoint: .top, endPoint: .bottom))
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The foot of a lead picture (and its left side on a wide screen) going over into the page. On plain paper the page's colour rises
/// over the picture (`HeroFade`). On leather or marble that would end in a flat band with a hard edge, so there the picture
/// itself fades away, by the same amounts, and what shows is the ground behind it.
struct HeroMelt: ViewModifier {
    let wide: Bool
    var column = false
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        if contrast != .increased, ThemeState.shared.choice.material != nil {
            content
                .mask(LinearGradient(stops: kept(HeroFade.rising), startPoint: .top, endPoint: .bottom))
                .mask(LinearGradient(stops: wide ? kept(column ? HeroFade.column : HeroFade.side) : [.init(color: .black, location: 0)],
                                     startPoint: .leading, endPoint: .trailing))
        } else {
            content
        }
    }

    private func kept(_ shades: [HeroFade.Shade]) -> [Gradient.Stop] {
        shades.map { .init(color: .black.opacity(1 - $0.amount), location: $0.location) }
    }
}
