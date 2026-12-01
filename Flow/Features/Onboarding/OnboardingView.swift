import SwiftUI
import FlowKit

/// First run: the wordmark ticket, the app's name in the page-title style with an italic serif line under it, then the TMDB
/// key field in a rounded field, Continue and the sample data as pills, and the other ways in as list rows.
struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    @State private var key = ""
    @State private var checking = false
    @State private var error: String?
    @State private var importing = false
    @State private var joiningSync = false
    @State private var loggingIn = false
    @State private var creatingAccount = false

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
                            form.frame(minWidth: 340 * Theme.scale, maxWidth: 640 * Theme.scale)
                            alternatives.frame(minWidth: 300 * Theme.scale, maxWidth: 460 * Theme.scale)
                        }
                        VStack(alignment: .leading, spacing: Theme.Space.xl) {
                            form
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
            .flowModal(isPresented: $importing) {
                NavigationStack { ImportSetupView() }.environment(model)
            }
            .flowModal(isPresented: $joiningSync) {
                NavigationStack { SyncJoinView(isSheet: true) }.environment(model)
            }
            .flowModal(isPresented: $loggingIn) {
                NavigationStack { AccountLogInView(isSheet: true) }.environment(model)
            }
            .flowModal(isPresented: $creatingAccount) {
                NavigationStack { AccountCreateView(isSheet: true) }.environment(model)
            }
        }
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

    private var form: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            SectionLabel("TMDB API Key")
            SecureField("API key or read-access token", text: $key)
                .accessibilityIdentifier("onboarding-key")
                #if os(macOS)
                // The Mac's own bezel would draw a second box inside the rounded one.
                .textFieldStyle(.plain)
                #endif
                .font(Theme.Typeface.input)
                .foregroundStyle(Theme.Palette.fg)
                .frame(height: 48 * Theme.scale)
                .quietField()
                .onSubmit { Task { await verify() } }
            if let error {
                Text(error)
                    .font(Theme.Typeface.control)
                    .foregroundStyle(Theme.Palette.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Marquee uses TMDB for posters, cast and details. A free key takes a minute at themoviedb.org → Settings → API. It stays on this device.")
                .font(Theme.Typeface.caption)
                .foregroundStyle(Theme.Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.Space.s) { actions }
                VStack(alignment: .leading, spacing: Theme.Space.s) { actions }
            }
            .padding(.top, Theme.Space.xs)
        }
    }

    @ViewBuilder
    private var actions: some View {
        Button {
            Task { await verify() }
        } label: {
            if checking { ProgressView().tint(Theme.Palette.bg) } else { Text("Continue") }
        }
        .buttonStyle(PrimaryButtonStyle())
        .disabled(key.trimmingCharacters(in: .whitespaces).isEmpty || checking)
        Button("Explore with Sample Data") { model.setDemoMode(true) }
            .buttonStyle(GlassButtonStyle())
    }

    /// The other ways in, as list rows: a symbol in a tinted square, the words, a chevron.
    private var alternatives: some View {
        VStack(spacing: 0) {
            Button { loggingIn = true } label: { alternative("Log In to Your Account", symbol: "person.crop.circle") }
                .buttonStyle(BrowseRowStyle())
            Button { creatingAccount = true } label: { alternative("Create an Account", symbol: "person.badge.plus") }
                .buttonStyle(BrowseRowStyle())
            Button { importing = true } label: { alternative("I Have a Setup From Another Device", symbol: "square.and.arrow.down") }
                .buttonStyle(BrowseRowStyle())
            Button { joiningSync = true } label: { alternative("Join Marquee Sync", symbol: "arrow.triangle.2.circlepath") }
                .buttonStyle(BrowseRowStyle(ruled: false))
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

    private func verify() async {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        checking = true
        defer { checking = false }
        do {
            _ = try await TMDBClient(credential: trimmed, http: model.http).genres(.movie)
            model.credentials.tmdbAPIKey = trimmed
            await model.start()
        } catch {
            withAnimation { self.error = "That key didn't work. Check it and try again." }
        }
    }
}
