import Foundation

/// Decodes settings JSON leniently: any key missing from the stored JSON takes its
/// default value, so adding a setting never invalidates saved data or old exports.
public enum SettingsCodec {
    public static func decode<T: Codable>(_ type: T.Type, from data: Data, defaults: T) throws -> T {
        let encoder = JSONEncoder.flow
        let defaultObject = try JSONSerialization.jsonObject(with: encoder.encode(defaults))
        let stored = try JSONSerialization.jsonObject(with: data)
        let merged = deepMerge(base: defaultObject, overlay: stored)
        let mergedData = try JSONSerialization.data(withJSONObject: merged)
        return try JSONDecoder.flow.decode(T.self, from: mergedData)
    }

    /// Decodes like `decode`, but a value this version can't read (an option added by a newer app, a damaged field) costs that
    /// value and not everything beside it: a field goes back to its default, an entry in a list is left out. `lost` names
    /// what went, and is empty when everything was read. Nil when the data isn't settings at all.
    public static func decodeReadable<T: Codable>(_ type: T.Type, from data: Data, defaults: T) -> (value: T, lost: [String])? {
        guard let encoded = try? JSONEncoder.flow.encode(defaults), let base = try? JSONSerialization.jsonObject(with: encoded),
              let stored = try? JSONSerialization.jsonObject(with: data), stored is [String: Any] else { return nil }
        var merged = deepMerge(base: base, overlay: stored)
        var lost: [String] = []
        // Each round takes out one thing, so this ends; the limit is only for a file that is damaged through and through.
        while lost.count < 1000 {
            do {
                let value = try JSONDecoder.flow.decode(T.self, from: JSONSerialization.data(withJSONObject: merged))
                return (value, lost)
            } catch let error as DecodingError {
                guard let path = drop(at: error.path, from: &merged, defaults: base) else { return nil }
                lost.append(path.joined(separator: "."))
            } catch {
                return nil
            }
        }
        return nil
    }

    /// Takes out what couldn't be read at `path`, or the nearest thing around it that can be. Returns where that was.
    private static func drop(at path: [String], from root: inout Any, defaults: Any) -> [String]? {
        var path = path
        while !path.isEmpty {
            if let changed = dropping(path[...], from: root, defaults: defaults) {
                root = changed
                return path
            }
            path.removeLast()
        }
        return nil
    }

    /// `value` without what is at `path`; nil when there is nothing there to take out, or it is already the default.
    private static func dropping(_ path: ArraySlice<String>, from value: Any, defaults: Any?) -> Any? {
        guard let step = path.first else { return nil }
        let rest = path.dropFirst()
        if var list = value as? [Any] {
            guard let index = Int(step), list.indices.contains(index) else { return nil }
            if rest.isEmpty {
                list.remove(at: index)
            } else {
                guard let changed = dropping(rest, from: list[index], defaults: nil) else { return nil }
                list[index] = changed
            }
            return list
        }
        guard var object = value as? [String: Any], let current = object[step] else { return nil }
        let normal = (defaults as? [String: Any])?[step]
        if !rest.isEmpty {
            guard let changed = dropping(rest, from: current, defaults: normal) else { return nil }
            object[step] = changed
        } else if let normal {
            if isSame(current, normal) { return nil }
            object[step] = normal
        } else {
            object[step] = nil
        }
        return object
    }

    /// By their JSON: what these come back as from JSONSerialization can't be compared directly on every platform.
    private static func isSame(_ a: Any, _ b: Any) -> Bool {
        func text(_ value: Any) -> Data? { try? JSONSerialization.data(withJSONObject: [value], options: .sortedKeys) }
        return text(a) == text(b)
    }

    public static func encode<T: Encodable>(_ value: T, pretty: Bool = false) throws -> Data {
        let encoder = JSONEncoder.flow
        if pretty { encoder.outputFormatting = [.sortedKeys, .prettyPrinted] }
        return try encoder.encode(value)
    }

    /// Objects merge key by key; anything else (arrays, scalars) is replaced by the overlay.
    /// Enum-with-payload values encode as single-key objects; when the overlay picks a
    /// different case the base's keys must not leak in, so overlay objects whose keys are
    /// disjoint from the base replace it wholesale.
    static func deepMerge(base: Any, overlay: Any) -> Any {
        guard let b = base as? [String: Any], let o = overlay as? [String: Any] else { return overlay }
        if !b.isEmpty, !o.isEmpty, Set(b.keys).isDisjoint(with: o.keys) { return o }
        var result = b
        for (key, value) in o {
            if value is NSNull { continue }
            result[key] = result[key].map { deepMerge(base: $0, overlay: value) } ?? value
        }
        return result
    }
}

private extension DecodingError {
    /// Where the value that couldn't be read is, as keys and list positions.
    var path: [String] {
        let context: Context
        var missing: String?
        switch self {
        case .typeMismatch(_, let c), .valueNotFound(_, let c), .dataCorrupted(let c): context = c
        case .keyNotFound(let key, let c): context = c; missing = key.stringValue
        @unknown default: return []
        }
        // A list's position prints as "Index 3"; its number is what finds it.
        let path = context.codingPath.map { key in key.stringValue.hasPrefix("Index ") ? key.intValue.map(String.init) ?? key.stringValue : key.stringValue }
        return path + (missing.map { [$0] } ?? [])
    }
}

/// The app's settings as they are found at launch.
public enum SavedSettings {
    /// The settings in `store`, or the defaults when there are none. When any of it couldn't be read, the file is kept
    /// beside the store's others to recover from, and what was synced last time is forgotten: with it, the defaults standing in
    /// for what was lost would look like changes made here, and would replace the good copy on every other device. Without
    /// it, the next sync reads the server's copy and that one wins.
    public static func load(from store: JSONFileStore, now: Date = Date()) -> AppSettings {
        guard let data = store.loadData("settings") else { return AppSettings() }
        let read = SettingsCodec.decodeReadable(AppSettings.self, from: data, defaults: AppSettings())
        if let read, read.lost.isEmpty { return read.value.migrated() }
        try? data.write(to: store.directory.appendingPathComponent("settings-unreadable-\(Int(now.timeIntervalSince1970)).json"), options: .atomic)
        for state in ["sync-state", "account-state"] { store.remove(state) }
        return read?.value.migrated() ?? AppSettings()
    }
}

// MARK: - Share / Import Setup

/// What "Share Setup" exports: every setting, optionally with secrets.
public struct SetupBundle: Codable, Sendable {
    public var format = "flow-setup"
    public var version = 1
    public var exportedAt = Date()
    public var settings: AppSettings
    public var credentials: Credentials?

    public init(settings: AppSettings, credentials: Credentials?) {
        self.settings = settings
        self.credentials = credentials
    }
}

public enum SetupShare {
    public static let urlScheme = "flow"

    /// Strips device-specific and secret fields when the user exports without secrets.
    public static func sanitized(_ settings: AppSettings, includeSecrets: Bool) -> AppSettings {
        var s = settings
        s.sync.lastCloudSync = nil
        s.sync.lastTrackerSync = nil
        // What was watched from where is this viewer's history, not part of a setup someone else may get.
        s.sources.lastSources = [:]
        guard !includeSecrets else { return s }
        s.mediaServers.servers = s.mediaServers.servers.map { var c = $0; c.accessToken = nil; c.userID = nil; return c }
        s.mediaServers.seerr?.apiKey = ""
        s.webDAV = s.webDAV.map { var c = $0; c.password = nil; return c }
        s.liveTV.providers = s.liveTV.providers.map { var c = $0; c.password = nil; return c }
        return s
    }

    public static func export(settings: AppSettings, credentials: Credentials, includeSecrets: Bool) throws -> Data {
        var creds = credentials
        creds.traktToken = nil
        creds.simklToken = nil
        let bundle = SetupBundle(settings: sanitized(settings, includeSecrets: includeSecrets), credentials: includeSecrets ? creds : nil)
        return try SettingsCodec.encode(bundle, pretty: true)
    }

    /// Compact text form for pasting or QR codes: flow://setup?d=<base64url>
    public static func exportLink(settings: AppSettings, credentials: Credentials, includeSecrets: Bool) throws -> String {
        let data = try SettingsCodec.encode(SetupBundle(settings: sanitized(settings, includeSecrets: includeSecrets), credentials: includeSecrets ? credentials : nil))
        return "\(urlScheme)://setup?d=" + base64URL(data)
    }

    /// Accepts the JSON file, the flow:// link, or bare base64.
    public static func importBundle(_ input: Data) throws -> SetupBundle {
        var data = input
        if let text = String(data: input, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.hasPrefix("{") {
            var payload = text
            if let components = URLComponents(string: text), let d = components.queryItems?.first(where: { $0.name == "d" })?.value { payload = d }
            guard let decoded = decodeBase64URL(payload) else { throw FlowError.decoding("Not a Marquee setup") }
            data = decoded
        }
        let defaults = SetupBundle(settings: AppSettings(), credentials: nil)
        let bundle = try SettingsCodec.decode(SetupBundle.self, from: data, defaults: defaults)
        guard bundle.format == "flow-setup" else { throw FlowError.decoding("Not a Marquee setup") }
        var migrated = bundle
        migrated.settings = bundle.settings.migrated()
        return migrated
    }

    /// Applies an import on top of the current setup, keeping secrets the import doesn't carry.
    public static func apply(_ bundle: SetupBundle, to settings: AppSettings, credentials: Credentials) -> (AppSettings, Credentials) {
        var s = bundle.settings
        let existingServers = Dictionary(settings.mediaServers.servers.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        s.mediaServers.servers = s.mediaServers.servers.map { server in
            var c = server
            if c.accessToken == nil, let old = existingServers[c.id] { c.accessToken = old.accessToken; c.userID = old.userID }
            return c
        }
        if s.mediaServers.seerr?.apiKey.isEmpty == true, let old = settings.mediaServers.seerr, old.baseURL == s.mediaServers.seerr?.baseURL {
            s.mediaServers.seerr?.apiKey = old.apiKey
        }
        // Passwords stripped from the export come back from the same share or provider (same address) already on this device.
        s.webDAV = s.webDAV.map { share in
            var c = share
            if c.password == nil, let old = settings.webDAV.first(where: { $0.id == c.id && $0.baseURL == c.baseURL }) { c.password = old.password }
            return c
        }
        s.liveTV.providers = s.liveTV.providers.map { provider in
            var c = provider
            if c.password == nil, let old = settings.liveTV.providers.first(where: { $0.id == c.id && $0.url == c.url }) { c.password = old.password }
            return c
        }
        s.sync = settings.sync
        s.sources.lastSources = settings.sources.lastSources
        s.mediaServers.migrateHomeRows()
        var creds = credentials
        if let incoming = bundle.credentials {
            // Only overwrite a secret when the import actually carries one.
            func pick(_ new: String?, _ old: String?) -> String? { (new?.isEmpty == false) ? new : old }
            creds.tmdbAPIKey = pick(incoming.tmdbAPIKey, creds.tmdbAPIKey)
            creds.tvdbAPIKey = pick(incoming.tvdbAPIKey, creds.tvdbAPIKey)
            creds.mdblistAPIKey = pick(incoming.mdblistAPIKey, creds.mdblistAPIKey)
            creds.publicMetaDBAPIKey = pick(incoming.publicMetaDBAPIKey, creds.publicMetaDBAPIKey)
            creds.introDBAPIKey = pick(incoming.introDBAPIKey, creds.introDBAPIKey)
            creds.openSubtitlesAPIKey = pick(incoming.openSubtitlesAPIKey, creds.openSubtitlesAPIKey)
            creds.openSubtitlesUsername = pick(incoming.openSubtitlesUsername, creds.openSubtitlesUsername)
            creds.openSubtitlesPassword = pick(incoming.openSubtitlesPassword, creds.openSubtitlesPassword)
            creds.subdlAPIKey = pick(incoming.subdlAPIKey, creds.subdlAPIKey)
            creds.subSourceAPIKey = pick(incoming.subSourceAPIKey, creds.subSourceAPIKey)
            creds.wyzieAPIKey = pick(incoming.wyzieAPIKey, creds.wyzieAPIKey)
            creds.traktClientID = pick(incoming.traktClientID, creds.traktClientID)
            creds.traktClientSecret = pick(incoming.traktClientSecret, creds.traktClientSecret)
            creds.simklClientID = pick(incoming.simklClientID, creds.simklClientID)
        }
        return (s, creds)
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    static func decodeBase64URL(_ string: String) -> Data? {
        var s = string.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while s.count % 4 != 0 { s += "=" }
        return Data(base64Encoded: s)
    }
}
