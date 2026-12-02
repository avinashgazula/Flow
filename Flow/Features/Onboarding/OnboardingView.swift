import SwiftUI
import FlowKit

/// First run: the wordmark ticket, the app's name in the page-title style with an italic serif line under it, then the one
/// way in that matters, Connect to Your Server, as the pill, with the other ways in (a Marquee Account, the sample data) as
/// list rows beside or under it. No key is asked for: a TMDB key is an optional extra in Settings → Metadata.
struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    @State private var connecting = false
    @State private var loggingIn = false
    @FocusState private var focus: Choice?

    private enum Choice: Hashable { case connect, account, sample }

    /// The name's size: larger than a page title, as the one word on the first screen.
    private static var wordSize: CGFloat { Platform.isPhone ? 48 : 60 }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    bar
                    hero
                    // Side by side where the window is wide enough (Mac, iPad, Apple TV); stacked on a phone.
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: Theme.Space.xl) {
                            primary.frame(minWidth: 340 * Theme.scale, maxWidth: 560 * Theme.scale, alignment: .leading)
                            alternatives.frame(minWidth: 300 * Theme.scale, maxWidth: 460 * Theme.scale)
                        }
                        VStack(alignment: .leading, spacing: Theme.Space.xl) {
                            primary
                            alternatives
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Theme.Space.gutter)
                    .padding(.top, Theme.Space.l)
                    .padding(.bottom, Theme.Space.xl)
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(Theme.Palette.bg.ignoresSafeArea())
            #if !os(macOS)
            .toolbar(.hidden, for: .navigationBar)
            #endif
            // Apple TV starts on the main way in, so a press of the remote begins it.
            .defaultFocus($focus, .connect)
            .flowModal(isPresented: $connecting) {
                ServerConnectView().environment(model)
            }
            .flowModal(isPresented: $loggingIn) {
                NavigationStack { AccountLogInView(isSheet: true) }.environment(model)
            }
            .onAppear { if model.welcomeTour != nil { connecting = true } }
            .onChange(of: model.welcomeTour) { _, tour in connecting = tour != nil }
        }
        .accessibilityIdentifier("welcome")
    }

    /// The top bar: the wordmark ticket.
    private var bar: some View {
        HStack(spacing: 0) {
            Wordmark(size: 22)
                .padding(.horizontal, Theme.Space.l)
                .frame(minHeight: 56 * Theme.scale)
            Spacer(minLength: 0)
        }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            Text("Marquee")
                .font(Theme.Typeface.custom(Theme.Face.sans, Self.wordSize, .largeTitle))
                .tracking(-0.01 * Self.wordSize * Theme.scale)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .foregroundStyle(Theme.Palette.fg)
                .accessibilityAddTraits(.isHeader)
            Text(Distribution.app.offersAddons
                 ? "Your Jellyfin, Emby and Plex servers, stream add-ons and live TV, in one place. Marquee hosts no content: it plays what you already have."
                 : "Your Jellyfin, Emby and Plex servers, file shares and live TV, in one place. Marquee hosts no content: it plays what you already have.")
                .font(Theme.Typeface.readingItalic)
                .lineSpacing(5)
                .foregroundStyle(Theme.Palette.fg)
                .frame(maxWidth: 560 * Theme.scale, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Theme.Space.gutter)
        .padding(.top, Theme.Space.l)
        .padding(.bottom, Theme.Space.s)
    }

    /// The way in for nearly everyone: their own server.
    private var primary: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            Button { connecting = true } label: {
                Label("Connect to Your Server", systemImage: "server.rack")
            }
            .buttonStyle(PrimaryButtonStyle())
            .focused($focus, equals: .connect)
            .accessibilityIdentifier("welcome-connect")
            Text("Jellyfin, Emby or Plex. Sign in once and your library, Continue Watching and Next Up are here.")
                .font(Theme.Typeface.caption)
                .foregroundStyle(Theme.Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, Theme.Space.xxs)
        }
    }

    /// The other ways in, as list rows: a symbol in a tinted square, the words, a chevron.
    private var alternatives: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            VStack(spacing: 0) {
                Button { loggingIn = true } label: { alternative("Log In to a Marquee Account", symbol: "person.crop.circle") }
                    .buttonStyle(BrowseRowStyle())
                    .focused($focus, equals: .account)
                    .accessibilityIdentifier("welcome-account")
                Button(action: exploreSample) { alternative("Explore with Sample Data", symbol: "sparkles.tv") }
                    .buttonStyle(BrowseRowStyle(ruled: false))
                    .focused($focus, equals: .sample)
                    .accessibilityIdentifier("welcome-sample")
            }
            Text("No TMDB key needed. Add one any time in Settings → Metadata for trending titles, release calendars and cast pages.")
                .font(Theme.Typeface.caption)
                .foregroundStyle(Theme.Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func alternative(_ title: String, symbol: String) -> some View {
        HStack(spacing: Theme.Space.s) {
            RowIcon(systemName: symbol)
            Text(title)
                .font(Theme.Typeface.headline)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            RowChevron()
        }
        .frame(minHeight: 36 * Theme.scale)
    }

    private func exploreSample() {
        // Already on sample data (the tour, the UI tests): just leave the welcome screen.
        if model.isDemo { model.previewOnboarding = false } else { model.setDemoMode(true) }
    }
}
