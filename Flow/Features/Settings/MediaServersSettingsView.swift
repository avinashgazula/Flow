import SwiftUI
import FlowKit

struct MediaServersSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var adding = false
    @State private var editing: MediaServerConfig?
    @State private var reachable: [String: Bool] = [:]

    var body: some View {
        @Bindable var model = model
        FilmList {
            Section {
                ForEach($model.settings.mediaServers.servers) { $server in
                    HStack(spacing: 12) {
                        Button { editing = server } label: {
                            HStack(spacing: 12) {
                                Circle().fill(reachable[server.id] == false ? Theme.Palette.mark : reachable[server.id] == true ? Theme.Palette.fg : Theme.Palette.faint)
                                    .frame(width: 9, height: 9)
                                Image(systemName: "server.rack").foregroundStyle(Theme.Palette.muted)
                                // The name has the line to itself; what kind of server it is and where share the quiet line
                                // under it, as on the website, so a longer name isn't cut short beside coloured tags.
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(server.name).font(Theme.Typeface.headline).foregroundStyle(Theme.Palette.fg).lineLimit(1)
                                    Text([server.kind.displayName, server.isRemote ? "Remote" : "Local", server.baseURL.host ?? server.baseURL.absoluteString]
                                        .joined(separator: " · "))
                                        .font(Theme.Typeface.caption).foregroundStyle(Theme.Palette.muted).lineLimit(1)
                                }
                            }
                            // The whole row up to the switch opens the server.
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        // A switch with its label hidden still asks for every point it's offered; it gets only its own.
                        Toggle("", isOn: $server.enabled).labelsHidden().fixedSize()
                    }
                    .contextMenu {
                        Button { editing = server } label: { Label("Rename", systemImage: "pencil") }
                        Button(role: .destructive) { remove(server.id) } label: { Label("Remove", systemImage: "trash") }
                    }
                }
                .onDelete { model.settings.mediaServers.servers.remove(atOffsets: $0) }
            } header: {
                FilmSectionHeader("Servers")
            } footer: { FilmFooter {
                Text("Choose a server to rename it. Swipe to remove. Toggle to enable or disable.")
            } }

            Section {
                Button { adding = true } label: { Label("Add Server", systemImage: "plus.circle.fill") }
            } footer: { FilmFooter {
                Text("Connect your Jellyfin, Emby, or Plex media server to stream from your own library.")
            } }

            Section {
                Toggle("Show Badge on Posters", isOn: $model.settings.mediaServers.showBadgeOnPosters)
            } header: { FilmSectionHeader("Display") } footer: { FilmFooter {
                Text("Adds a small server icon to the top-right of any poster whose content is available on one of your media servers.")
            } }
            Section {
                Toggle("Only Show My Server's Content", isOn: $model.settings.mediaServers.onlyShowServerContent)
            } footer: { FilmFooter {
                Text("Hides every movie and show that isn't in your media server library — across Home, Search, and Discover. Live TV channels are unaffected.")
            } }
            Section {
                Toggle("Use Server Artwork", isOn: $model.settings.mediaServers.useServerArtwork)
            } footer: { FilmFooter {
                Text("Uses posters and backdrops from your media server for titles in its library. Everything else — and all text details — still comes from TMDB.")
            } }
            Section {
                Toggle("Track Only With Your Tracking Service", isOn: $model.settings.mediaServers.trackOnlyWithTracker)
            } footer: { FilmFooter {
                Text("Ignores the media server's own watched state, resume position and Continue Watching, and stops reporting playback to it. Progress comes only from your tracking service. The server still provides artwork and streams.")
            } }
            Section {
                Button("Refresh Library Index") { Task { await model.refreshServerIndex() } }
                LabeledContent("Indexed Titles", value: "\(model.serverKeys.count)")
            }

            SeerrSettingsSection()
        }
        .sheet(isPresented: $adding) { AddServerView().environment(model) }
        .sheet(item: $editing) { server in MediaServerEditor(config: server).environment(model) }
        .task(id: model.settings.mediaServers.servers.map(\.id)) { await probe() }
    }

    private func remove(_ id: String) {
        model.settings.mediaServers.servers.removeAll { $0.id == id }
    }

    private func probe() async {
        for server in model.settings.mediaServers.servers {
            let client = model.makeServerClient(server)
            reachable[server.id] = (try? await client.libraries()) != nil
        }
    }
}

/// Renames a connected server. Its address and sign-in come from signing in, so they're shown here, not edited.
struct MediaServerEditor: View {
    @State var config: MediaServerConfig
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    private var name: String { config.name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            FilmForm {
                Section {
                    TextField("Name", text: $config.name, prompt: Text(config.kind.displayName))
                        .onSubmit { if !name.isEmpty { save() } }
                } footer: { FilmFooter {
                    Text("What Marquee calls this server on Home, in your Library and in the list of sources.")
                } }
                Section {
                    LabeledContent("Type", value: config.kind.displayName)
                    LabeledContent("Address", value: config.baseURL.host ?? config.baseURL.absoluteString)
                    if let username = config.username, !username.isEmpty { LabeledContent("Signed In As", value: username) }
                }
            }
            .flowPageTitle("Edit Server")
            .inlineNavigationTitle()
            .sheetDismissButton("Cancel") { dismiss() }
            .sheetSaveButton(disabled: name.isEmpty) { save() }
        }
    }

    /// Changes only the name: the sign-in may have been renewed while this sheet was open.
    private func save() {
        if let index = model.settings.mediaServers.servers.firstIndex(where: { $0.id == config.id }) {
            model.settings.mediaServers.servers[index].name = name
        }
        dismiss()
    }
}

/// Jellyfin/Emby username+password sign-in, or Plex link-code sign-in with server discovery.
struct AddServerView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var kind: MediaServerKind = .jellyfin
    @State private var address = ""
    @State private var username = ""
    @State private var password = ""
    @State private var working = false
    @State private var error: String?
    @State private var plexCode: DeviceCode?
    @State private var plexServers: [PlexClient.DiscoveredServer] = []

    var body: some View {
        NavigationStack {
            FilmForm {
                FilmPicker("Server Type", selection: $kind) {
                    ForEach(MediaServerKind.allCases) { Text($0.displayName).tag($0) }
                }
                .pickerStyle(.segmented)

                if kind == .plex {
                    plexSection
                } else {
                    Section {
                        TextField("Server Address", text: $address, prompt: Text(verbatim: "https://jellyfin.example.com"))
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            .keyboardType(.URL)
                            #endif
                        TextField("Username", text: $username)
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            #endif
                        SecureField("Password", text: $password)
                    } footer: { FilmFooter {
                        Text(kind == .emby ? "Include /emby in the address if your server uses it." : "Use the address you open Jellyfin with in a browser.")
                    } }
                    Section {
                        Button {
                            Task { await signIn() }
                        } label: {
                            HStack { Text("Sign In"); if working { Spacer(); ProgressView() } }
                        }
                        .disabled(address.isEmpty || username.isEmpty || working)
                    }
                }
                if let error {
                    Section { Text(error).foregroundStyle(Theme.Palette.red) }
                }
            }
            .flowPageTitle("Add Server")
            .inlineNavigationTitle()
            .sheetDismissButton("Cancel") { dismiss() }
        }
    }

    @ViewBuilder
    private var plexSection: some View {
        if !plexServers.isEmpty {
            Section(film: "Choose Servers") {
                ForEach(plexServers) { server in
                    Button {
                        Task { await addPlex(server) }
                    } label: {
                        HStack {
                            Text(server.name)
                            Spacer()
                            if model.settings.mediaServers.servers.contains(where: { $0.machineID == server.machineID }) {
                                Image(systemName: "checkmark").foregroundStyle(Theme.Palette.blue)
                            }
                        }
                    }
                }
                Button("Done") { dismiss() }
            }
        } else if let plexCode {
            Section {
                VStack(spacing: 14) {
                    Text("Go to **plex.tv/link** and enter").foregroundStyle(Theme.Palette.muted)
                    Text(plexCode.userCode).font(.system(size: 44, weight: .bold, design: .monospaced)).kerning(4)
                    if let qr = QRCode.image(for: plexCode.verificationURL.absoluteString) {
                        qr.interpolation(.none).resizable().frame(width: 160, height: 160).padding(8).background(.white, in: Rectangle())
                    }
                    ProgressView("Waiting for Plex…")
                }
                .frame(maxWidth: .infinity)
            }
        } else {
            Section {
                Button {
                    Task { await linkPlex() }
                } label: {
                    HStack { Text("Link Plex Account"); if working { Spacer(); ProgressView() } }
                }
            } footer: { FilmFooter {
                Text("You'll get a 4-character code to enter at plex.tv/link. Marquee then finds the servers on your account.")
            } }
        }
    }

    private func signIn() async {
        guard let url = ServerAddress.normalize(address) else { error = "Enter a local server address or an HTTPS URL."; return }
        working = true
        defer { working = false }
        do {
            let config = try await JellyfinClient.signIn(kind: kind, baseURL: url, username: username, password: password,
                                                         deviceID: model.deviceID, deviceName: Platform.deviceName, http: model.http)
            model.settings.mediaServers.servers.append(config)
            if model.settings.sources.providerOrder[SourceCategory.mediaServers.rawValue] == nil {
                model.settings.sources.providerOrder[SourceCategory.mediaServers.rawValue] = []
            }
            model.settings.sources.providerOrder[SourceCategory.mediaServers.rawValue]?.append(config.id)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func linkPlex() async {
        working = true
        defer { working = false }
        do {
            let (pin, code) = try await PlexClient.createPin(clientIdentifier: model.deviceID, http: model.http)
            plexCode = code
            let token = try await PlexClient.pollPin(pin, clientIdentifier: model.deviceID, expiresIn: code.expiresIn, http: model.http)
            plexServers = try await PlexClient.discoverServers(userToken: token, clientIdentifier: model.deviceID, http: model.http)
            if plexServers.isEmpty { error = "No servers found on this Plex account." }
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func addPlex(_ server: PlexClient.DiscoveredServer) async {
        guard !model.settings.mediaServers.servers.contains(where: { $0.machineID == server.machineID }) else { return }
        do {
            let config = try await PlexClient.config(for: server, clientIdentifier: model.deviceID, http: model.http)
            model.settings.mediaServers.servers.append(config)
        } catch {
            self.error = error.localizedDescription
        }
    }
}
