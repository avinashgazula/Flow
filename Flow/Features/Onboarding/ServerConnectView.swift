import SwiftUI
import FlowKit

/// One step of connecting a server on first launch. Each is a page of its own in a navigation stack, so Back (and the
/// remote's Menu button) returns to the step before, and leaving a step stops whatever it was waiting for.
enum ConnectStep: Hashable {
    case address(MediaServerKind)
    case quickConnect(ServerIdentity, JellyfinQuickConnect.Request)
    case password(ServerIdentity, note: String?)
    case plexCode
    case plexServers([PlexClient.DiscoveredServer])
}

/// The screenshot tour's way to open the sign-in at one of its steps, with a made-up code and nothing waiting.
enum WelcomeTour: String {
    case kinds, address, quickConnect, password, plexCode
}

/// Connecting a Jellyfin, Emby or Plex server, as the welcome screen's main way in. Jellyfin offers Quick Connect first (a code
/// approved from a phone already signed in, the easy way on Apple TV), with a username and password as the other way; Emby
/// asks for a username and password; Plex shows a code to enter at plex.tv/link and then which server to use.
struct ServerConnectView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var path: [ConnectStep] = []

    var body: some View {
        NavigationStack(path: $path) {
            KindStep(path: $path)
                .navigationDestination(for: ConnectStep.self) { step in
                    switch step {
                    case .address(let kind): AddressStep(kind: kind, path: $path)
                    case .quickConnect(let identity, let request): QuickConnectStep(identity: identity, request: request, path: $path, done: finish)
                    case .password(let identity, let note): PasswordStep(identity: identity, note: note, done: finish)
                    case .plexCode: PlexCodeStep(path: $path)
                    case .plexServers(let servers): PlexServersStep(servers: servers, done: finish)
                    }
                }
                .sheetDismissButton { dismiss() }
        }
        .onAppear(perform: openTourStep)
        .accessibilityIdentifier("server-connect")
    }

    /// Saves the server and leaves the welcome screen: Home fills from the server's library.
    private func finish(_ config: MediaServerConfig) {
        var settings = model.settings
        settings.mediaServers.servers.removeAll { $0.baseURL == config.baseURL && $0.userID == config.userID && $0.machineID == config.machineID }
        settings.mediaServers.servers.append(config)
        settings.mediaServers.setHomeRow(true, for: config.id)
        let category = SourceCategory.mediaServers.rawValue
        settings.sources.providerOrder[category, default: []].append(config.id)
        model.settings = settings
        model.previewOnboarding = false
        dismiss()
        Task { await model.refreshLibrary(force: true) }
    }

    private func openTourStep() {
        guard let tour = model.welcomeTour else { return }
        let identity = ServerIdentity(kind: .jellyfin, name: DemoServer.name, baseURL: URL(string: "http://192.168.1.20:8096")!)
        switch tour {
        case .kinds: path = []
        case .address: path = [.address(.jellyfin)]
        case .quickConnect: path = [.address(.jellyfin), .quickConnect(identity, JellyfinQuickConnect.Request(code: DemoServer.quickConnectCode, secret: ""))]
        case .password: path = [.address(.emby), .password(ServerIdentity(kind: .emby, name: "Attic", baseURL: identity.baseURL), note: nil)]
        case .plexCode: path = [.plexCode]
        }
    }
}

// MARK: - Page

/// A step's page: its title and one sentence, then what to do, in a column that keeps to a reading width.
private struct StepPage<Content: View>: View {
    let title: String
    let line: String
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.l) {
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    Text(title)
                        .font(Theme.Typeface.pageTitle)
                        .foregroundStyle(Theme.Palette.fg)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Text(line)
                        .font(Theme.Typeface.reading)
                        .foregroundStyle(Theme.Palette.muted)
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                }
                content
            }
            .frame(maxWidth: 620 * Theme.scale, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: Platform.isTV ? .center : .leading)
            .padding(.horizontal, Theme.Space.gutter)
            .padding(.top, Platform.isTV ? Theme.Space.xl : Theme.Space.m)
            .padding(.bottom, Theme.Space.xl)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Theme.Palette.bg.ignoresSafeArea())
        .inlineNavigationTitle()
    }
}

/// A problem, in red, saying what to do next.
private struct StepError: View {
    let message: String?
    var body: some View {
        if let message {
            Text(message)
                .font(Theme.Typeface.control)
                .foregroundStyle(Theme.Palette.red)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("connect-error")
        }
    }
}

/// A code to read across a room: large monospaced figures with room between them.
private struct BigCode: View {
    let code: String
    var body: some View {
        Text(code)
            .font(Theme.Typeface.custom(Theme.Face.monoSemiBold, Platform.isPhone ? 44 : 56, .largeTitle))
            .tracking(6 * Theme.scale)
            .foregroundStyle(Theme.Palette.fg)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            #if !os(tvOS)
            .textSelection(.enabled)
            #endif
            .accessibilityLabel(code.map(String.init).joined(separator: " "))
            .accessibilityIdentifier("connect-code")
    }
}

/// Waiting for something that happens elsewhere, said plainly.
private struct Waiting: View {
    let text: String
    var body: some View {
        HStack(spacing: Theme.Space.s) {
            ProgressView()
            Text(text).font(Theme.Typeface.control).foregroundStyle(Theme.Palette.muted)
        }
    }
}

// MARK: - Which server

private struct KindStep: View {
    @Binding var path: [ConnectStep]

    var body: some View {
        StepPage(title: "Connect to Your Server", line: "Marquee plays your own library. Choose the server it lives on.") {
            VStack(spacing: 0) {
                row(.jellyfin, symbol: "server.rack", detail: "Sign in with Quick Connect or a password")
                row(.emby, symbol: "externaldrive.connected.to.line.below", detail: "Sign in with a username and password")
                row(.plex, symbol: "play.rectangle", detail: "Sign in with a code at plex.tv/link", ruled: false)
            }
        }
    }

    private func row(_ kind: MediaServerKind, symbol: String, detail: String, ruled: Bool = true) -> some View {
        Button {
            path.append(kind == .plex ? .plexCode : .address(kind))
        } label: {
            HStack(spacing: Theme.Space.s) {
                RowIcon(systemName: symbol)
                VStack(alignment: .leading, spacing: 2) {
                    Text(kind.displayName).font(Theme.Typeface.headline)
                    Text(detail).font(Theme.Typeface.caption).rowInk(Theme.Palette.muted)
                }
                Spacer(minLength: 0)
                RowChevron()
            }
            .frame(minHeight: 44 * Theme.scale)
        }
        .buttonStyle(BrowseRowStyle(ruled: ruled))
        .accessibilityIdentifier("connect-kind-\(kind.rawValue)")
    }
}

// MARK: - Address

private struct AddressStep: View {
    let kind: MediaServerKind
    @Binding var path: [ConnectStep]
    @Environment(AppModel.self) private var model
    @State private var address = ""
    @State private var working = false
    @State private var error: String?
    @FocusState private var fieldFocused: Bool

    private var example: String { kind == .emby ? "192.168.1.20:8096 or https://emby.example.com" : "192.168.1.20:8096 or https://jellyfin.example.com" }

    var body: some View {
        StepPage(title: "Your \(kind.displayName) Server", line: "Enter the address you open \(kind.displayName) with in a browser. Marquee checks what's there before asking you to sign in.") {
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                TextField("Server Address", text: $address, prompt: Text(example).foregroundStyle(Theme.Palette.muted))
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    .submitLabel(.continue)
                    #endif
                    #if os(macOS)
                    .textFieldStyle(.plain)
                    #else
                    .textContentType(.URL)
                    #endif
                    .font(Theme.Typeface.input)
                    .quietField(focused: fieldFocused)
                    .focused($fieldFocused)
                    .onSubmit { Task { await check() } }
                    .accessibilityIdentifier("connect-address")
                StepError(message: error)
                Button {
                    Task { await check() }
                } label: {
                    if working { ProgressView().tint(Theme.Palette.bg) } else { Text("Continue") }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty || working)
                .padding(.top, Theme.Space.xs)
                .accessibilityIdentifier("connect-continue")
            }
        }
        .onAppear {
            if model.welcomeTour == .address { address = "192.168.1.20:8096"; return }
            // On Apple TV the field opens the full-screen keyboard; focus waits for a press there instead.
            if !Platform.isTV { fieldFocused = true }
        }
    }

    private func check() async {
        guard var url = ServerAddress.normalize(address) else {
            withAnimation(Theme.Motion.state) { error = "Enter a local server address or an HTTPS URL, such as \(example)." }
            return
        }
        // The sample data's pretend server answers to any address with "demo" in it.
        if model.isDemo, let demo = DemoServer.address(for: url) { url = demo }
        working = true
        defer { working = false }
        error = nil
        do {
            let identity = try await ServerIdentity.identify(url, http: model.http)
            switch identity.kind {
            case .plex:
                // A Plex server at the address: Plex signs in through plex.tv, not the address.
                path.append(.plexCode)
            case .emby:
                path.append(.password(identity, note: nil))
            case .jellyfin:
                let quickConnect = JellyfinQuickConnect(baseURL: identity.baseURL, deviceID: model.deviceID, deviceName: Platform.deviceName, http: model.http)
                guard try await quickConnect.isEnabled() else {
                    path.append(.password(identity, note: ServerSignInError.quickConnectDisabled.errorDescription))
                    return
                }
                do {
                    path.append(.quickConnect(identity, try await quickConnect.initiate()))
                } catch ServerSignInError.quickConnectDisabled {
                    path.append(.password(identity, note: ServerSignInError.quickConnectDisabled.errorDescription))
                }
            }
        } catch {
            withAnimation(Theme.Motion.state) { self.error = ServerSignInError.classify(error, host: url.host ?? address).errorDescription }
        }
    }
}

// MARK: - Quick Connect

private struct QuickConnectStep: View {
    let identity: ServerIdentity
    @State var request: JellyfinQuickConnect.Request
    @Binding var path: [ConnectStep]
    let done: (MediaServerConfig) -> Void
    @Environment(AppModel.self) private var model
    @State private var error: String?
    @State private var expired = false
    @State private var renewing = false
    /// Off while the password page is over this one, so an approval can't sign in from behind it.
    @State private var polling = true

    private struct PollKey: Hashable { var request: JellyfinQuickConnect.Request; var polling: Bool }

    init(identity: ServerIdentity, request: JellyfinQuickConnect.Request, path: Binding<[ConnectStep]>, done: @escaping (MediaServerConfig) -> Void) {
        self.identity = identity
        _request = State(initialValue: request)
        _path = path
        self.done = done
    }

    private var client: JellyfinQuickConnect {
        JellyfinQuickConnect(baseURL: identity.baseURL, deviceID: model.deviceID, deviceName: Platform.deviceName, http: model.http)
    }

    var body: some View {
        StepPage(title: "Approve This Code", line: "On a phone or computer already signed in to \(identity.name), open Settings → Quick Connect and enter this code.") {
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                BigCode(code: request.spokenCode)
                if expired {
                    StepError(message: ServerSignInError.codeExpired(.jellyfin).errorDescription)
                } else {
                    StepError(message: error)
                    Waiting(text: "Waiting for approval…")
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Theme.Space.s) { actions }
                    VStack(alignment: .leading, spacing: Theme.Space.s) { actions }
                }
                .padding(.top, Theme.Space.xs)
            }
        }
        .task(id: PollKey(request: request, polling: polling)) { if polling { await wait() } }
        .onAppear { polling = true }
    }

    @ViewBuilder
    private var actions: some View {
        if expired {
            Button {
                Task { await renew() }
            } label: {
                if renewing { ProgressView().tint(Theme.Palette.bg) } else { Text("Get a New Code") }
            }
            .buttonStyle(PrimaryButtonStyle())
            .accessibilityIdentifier("connect-new-code")
        }
        Button("Use Username and Password") {
            polling = false
            path.append(.password(identity, note: nil))
        }
            .buttonStyle(GlassButtonStyle())
            .accessibilityIdentifier("connect-use-password")
    }

    private func wait() async {
        guard model.welcomeTour == nil else { return }
        do {
            let config = try await client.waitForApproval(request, name: identity.name)
            done(config)
        } catch is CancellationError {
        } catch ServerSignInError.codeExpired {
            withAnimation(Theme.Motion.state) { expired = true }
        } catch {
            guard !Task.isCancelled else { return }
            withAnimation(Theme.Motion.state) { self.error = ServerSignInError.classify(error, host: identity.baseURL.host ?? identity.name).errorDescription }
        }
    }

    private func renew() async {
        renewing = true
        defer { renewing = false }
        do {
            request = try await client.initiate()
            error = nil
            withAnimation(Theme.Motion.state) { expired = false }
        } catch {
            withAnimation(Theme.Motion.state) { self.error = ServerSignInError.classify(error, host: identity.baseURL.host ?? identity.name).errorDescription }
        }
    }
}

// MARK: - Username and password

private struct PasswordStep: View {
    let identity: ServerIdentity
    let note: String?
    let done: (MediaServerConfig) -> Void
    @Environment(AppModel.self) private var model
    @State private var username = ""
    @State private var password = ""
    @State private var working = false
    @State private var error: String?

    var body: some View {
        StepPage(title: "Sign In to \(identity.name)", line: note ?? "Use the username and password you sign in to \(identity.kind.displayName) with.") {
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                TextField("Username", text: $username, prompt: Text("Username").foregroundStyle(Theme.Palette.muted))
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    #if os(macOS)
                    .textFieldStyle(.plain)
                    #endif
                    .textContentType(.username)
                    .font(Theme.Typeface.input)
                    .quietField()
                    .accessibilityIdentifier("connect-username")
                SecureField("Password", text: $password, prompt: Text("Password").foregroundStyle(Theme.Palette.muted))
                    #if os(macOS)
                    .textFieldStyle(.plain)
                    #endif
                    .textContentType(.password)
                    .font(Theme.Typeface.input)
                    .quietField()
                    .onSubmit { Task { await signIn() } }
                    .accessibilityIdentifier("connect-password")
                StepError(message: error)
                Button {
                    Task { await signIn() }
                } label: {
                    if working { ProgressView().tint(Theme.Palette.bg) } else { Text("Sign In") }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(username.trimmingCharacters(in: .whitespaces).isEmpty || working)
                .padding(.top, Theme.Space.xs)
                .accessibilityIdentifier("connect-sign-in")
            }
        }
        .onAppear { if model.welcomeTour == .password { username = "sam" } }
    }

    private func signIn() async {
        working = true
        defer { working = false }
        error = nil
        do {
            let config = try await JellyfinClient.signIn(kind: identity.kind, baseURL: identity.baseURL, username: username.trimmingCharacters(in: .whitespaces),
                                                         password: password, deviceID: model.deviceID, deviceName: Platform.deviceName,
                                                         name: identity.name, http: model.http)
            done(config)
        } catch {
            withAnimation(Theme.Motion.state) { self.error = ServerSignInError.classify(error, host: identity.baseURL.host ?? identity.name).errorDescription }
        }
    }
}

// MARK: - Plex

private struct PlexCodeStep: View {
    @Binding var path: [ConnectStep]
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State private var code: String?
    @State private var pin: PlexClient.Pin?
    @State private var expired = false
    @State private var error: String?
    @State private var attempt = 0

    var body: some View {
        StepPage(title: "Sign In With Plex", line: "On any phone or computer, go to plex.tv/link and enter this code. Marquee then finds the servers on your account.") {
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                if let code {
                    HStack(alignment: .center, spacing: Theme.Space.l) {
                        BigCode(code: code)
                        if let qr = QRCode.image(for: PlexClient.linkURL(code: code).absoluteString) {
                            qr.interpolation(.none).resizable()
                                .frame(width: 120 * Theme.scale, height: 120 * Theme.scale)
                                .padding(Theme.Space.xs)
                                .background(.white, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
                                .accessibilityLabel("QR code for plex.tv/link")
                        }
                    }
                }
                if expired {
                    StepError(message: ServerSignInError.codeExpired(.plex).errorDescription)
                } else if let error {
                    StepError(message: error)
                } else {
                    Waiting(text: code == nil ? "Getting a code…" : "Waiting for plex.tv…")
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Theme.Space.s) { actions }
                    VStack(alignment: .leading, spacing: Theme.Space.s) { actions }
                }
                .padding(.top, Theme.Space.xs)
            }
        }
        .task(id: attempt) { await link() }
    }

    @ViewBuilder
    private var actions: some View {
        if expired || error != nil {
            Button("Get a New Code") { attempt += 1 }
                .buttonStyle(PrimaryButtonStyle())
                .accessibilityIdentifier("connect-new-code")
        }
        #if !os(tvOS)
        // Apple TV has no browser; everywhere else the link can open here, with the code already in it.
        if let code, !expired {
            Button { openURL(PlexClient.linkURL(code: code)) } label: { Label("Open plex.tv/link", systemImage: "arrow.up.right.square") }
                .buttonStyle(GlassButtonStyle())
                .accessibilityIdentifier("connect-open-plex")
        }
        #endif
    }

    private func link() async {
        if model.welcomeTour == .plexCode { code = "K7Q2"; return }
        expired = false
        error = nil
        code = nil
        do {
            let (pin, device) = try await PlexClient.createPin(clientIdentifier: model.deviceID, http: model.http)
            self.pin = pin
            withAnimation(Theme.Motion.state) { code = device.userCode }
            let token = try await PlexClient.pollPin(pin, clientIdentifier: model.deviceID, expiresIn: device.expiresIn, http: model.http)
            let servers = try await PlexClient.discoverServers(userToken: token, clientIdentifier: model.deviceID, http: model.http)
            guard !servers.isEmpty else { throw ServerSignInError.noPlexServers }
            path.append(.plexServers(servers))
        } catch is CancellationError {
        } catch ServerSignInError.codeExpired {
            withAnimation(Theme.Motion.state) { expired = true }
        } catch {
            guard !Task.isCancelled else { return }
            withAnimation(Theme.Motion.state) { self.error = ServerSignInError.classify(error, host: "plex.tv").errorDescription }
        }
    }
}

private struct PlexServersStep: View {
    let servers: [PlexClient.DiscoveredServer]
    let done: (MediaServerConfig) -> Void
    @Environment(AppModel.self) private var model
    @State private var working: String?
    @State private var error: String?

    var body: some View {
        StepPage(title: "Choose a Server", line: "Your Plex account has \(servers.count) servers. Choose the one to watch from; you can add the others in Settings → Media Servers.") {
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                VStack(spacing: 0) {
                    ForEach(servers) { server in
                        Button { Task { await choose(server) } } label: {
                            HStack(spacing: Theme.Space.s) {
                                RowIcon(systemName: "server.rack")
                                Text(server.name).font(Theme.Typeface.headline)
                                Spacer(minLength: 0)
                                if working == server.id { ProgressView() } else { RowChevron() }
                            }
                            .frame(minHeight: 44 * Theme.scale)
                        }
                        .buttonStyle(BrowseRowStyle(ruled: server.id != servers.last?.id))
                        .disabled(working != nil)
                    }
                }
                StepError(message: error)
            }
        }
        .task {
            // One server needs no choosing.
            if servers.count == 1, let only = servers.first { await choose(only) }
        }
    }

    private func choose(_ server: PlexClient.DiscoveredServer) async {
        working = server.id
        defer { working = nil }
        do {
            done(try await PlexClient.config(for: server, clientIdentifier: model.deviceID, http: model.http))
        } catch {
            withAnimation(Theme.Motion.state) { self.error = "Couldn't reach \(server.name) at any of its addresses. Check that it's on, then try again." }
        }
    }
}
