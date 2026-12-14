import SwiftUI
import FlowKit

/// First run keeps server setup, account sign-in and the demo in the same focus order.
struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    @State private var connecting = false
    @State private var loggingIn = false
    @FocusState private var focus: Choice?

    private enum Choice: Hashable { case connect, account, sample }

    private static var wordSize: CGFloat { Platform.isPhone ? 38 : 52 }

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

    /// The top bar: the wordmark.
    private var bar: some View {
        HStack(spacing: 0) {
            Wordmark(size: 22)
                .padding(.horizontal, Theme.Space.gutter)
                .frame(minHeight: 56 * Theme.scale)
            Spacer(minLength: 0)
        }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            Text("Connect your library")
                .font(Theme.Typeface.titleFace(Self.wordSize, .largeTitle))
                .tracking(-0.01 * Self.wordSize * Theme.scale)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(Theme.Palette.fg)
                .accessibilityAddTraits(.isHeader)
            Text("Sign in to Jellyfin, Emby or Plex to watch your movies and shows.")
                .font(Theme.Typeface.body)
                .foregroundStyle(Theme.Palette.muted)
                .frame(maxWidth: 560 * Theme.scale, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Theme.Space.gutter)
        .padding(.top, Theme.Space.l)
        .padding(.bottom, Theme.Space.s)
    }

    /// The way in for nearly everyone: their own server.
    private var primary: some View {
        Button { connecting = true } label: {
            Text("Connect to Server")
        }
        .buttonStyle(PrimaryButtonStyle())
        .focused($focus, equals: .connect)
        .accessibilityIdentifier("welcome-connect")
    }

    /// The other ways in, as plain rows.
    private var alternatives: some View {
        VStack(spacing: 0) {
            Button { loggingIn = true } label: { alternative("Log In to a Marquee Account") }
                .buttonStyle(BrowseRowStyle())
                .focused($focus, equals: .account)
                .accessibilityIdentifier("welcome-account")
            Button(action: exploreSample) { alternative("Explore with Sample Data") }
                .buttonStyle(BrowseRowStyle())
                .focused($focus, equals: .sample)
                .accessibilityIdentifier("welcome-sample")
        }
        // The words, not the row's lit shape, line up with the heading.
        .padding(.horizontal, -Theme.Space.xs)
    }

    private func alternative(_ title: String) -> some View {
        Text(title)
            .font(Theme.Typeface.headline)
            .multilineTextAlignment(.leading)
    }

    private func exploreSample() {
        // Already on sample data (the tour, the UI tests): just leave the welcome screen.
        if model.isDemo { model.previewOnboarding = false } else { model.setDemoMode(true) }
    }
}
