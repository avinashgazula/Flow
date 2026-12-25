import Foundation

/// What this device remembers between syncs: for each section when it last changed (the time it carries in the
/// payload) and a hash of the data as this device had it then. A section whose data no longer matches its
/// hash has changed here since, and only then does its time move forward.
public struct FlowSyncState: Codable, Equatable, Sendable {
    public struct Stamp: Codable, Equatable, Sendable {
        public var updatedAt: Date
        public var dataHash: String
        public var device: String?
        /// A hash of each setting in a preference section, to tell which of them changed here. Nil before beta 54.
        public var fields: [String: String]?
        public init(updatedAt: Date, dataHash: String, device: String?, fields: [String: String]? = nil) {
            self.updatedAt = updatedAt
            self.dataHash = dataHash
            self.device = device
            self.fields = fields
        }
    }

    public var sections: [String: Stamp] = [:]
    /// The server's revision this device last saw, which the next write builds on.
    public var rev = 0
    /// Hash of the payload as last sent (or found already in place), so nothing goes up unless it differs.
    public var lastPushedHash: String?
    public var lastSyncedAt: Date?

    public init() {}
}

/// The merge of this device's sections with the server's. Pure, so every rule has a test.
public enum FlowSyncMerge {
    public struct Result: Sendable {
        public var payload: FlowSyncPayload
        /// Known sections the server's copy won, with that data, for the app to apply.
        public var apply: [String: JSONValue]
        public var stamps: [String: FlowSyncState.Stamp]
    }

    /// `local` is every known section's data on this device. A section is a change here when its data no
    /// longer matches the hash in `state`; a section never seen before counts as a change only if the server has nothing
    /// real for it, so a new device joining a sync never wipes it with its own empty settings.
    public static func merge(local: [String: JSONValue], state: FlowSyncState, remote: FlowSyncPayload?, device: String, now rawNow: Date) -> Result {
        // Times travel in whole seconds, so a change is stamped with the second it happened in.
        let now = Date(timeIntervalSince1970: rawNow.timeIntervalSince1970.rounded(.down))
        var merged = remote ?? FlowSyncPayload()
        var apply: [String: JSONValue] = [:]
        var stamps: [String: FlowSyncState.Stamp] = [:]

        for name in FlowSyncSectionName.all {
            guard let data = local[name] else { continue }
            let hash = FlowSyncJSON.hash(data)
            let remoteSection = remote?.sections[name]

            // This device's side: when it last changed, as far as the payload is concerned.
            let localTime: Date
            var localDevice = device
            if let stamp = state.sections[name] {
                if stamp.dataHash == hash {
                    localTime = stamp.updatedAt
                    localDevice = stamp.device ?? device
                } else {
                    // Times are to the second, so a change right after the last one would tie with it and lose.
                    localTime = max(now, stamp.updatedAt.addingTimeInterval(1))
                }
            } else if let remoteSection, !FlowSyncMapping.isBlank(remoteSection.data, section: name) {
                localTime = .distantPast
            } else if FlowSyncMapping.isBlank(data, section: name) && remoteSection == nil {
                // Nothing here and nothing there: no section yet.
                continue
            } else {
                localTime = now
            }

            guard let remoteSection else {
                merged.sections[name] = FlowSyncSection(updatedAt: localTime, device: localDevice, data: data)
                stamps[name] = .init(updatedAt: localTime, dataHash: hash, device: localDevice, fields: fieldHashes(data, section: name))
                continue
            }

            let normalized = FlowSyncMapping.normalized(remoteSection.data, section: name, over: data)
            let fields = state.sections[name]?.fields
            let carried = overlay(keepingUnread(data, of: remoteSection.data, read: normalized, section: name, since: fields), onto: droppingCleared(remoteSection.data, read: normalized, local: data, section: name))
            let remoteTime = remoteSection.updatedAt
            // Changed here and on another device since the last sync: each setting is taken from the one that changed it. By the
            // section, a switch turned on on the Apple TV was turned off again by any other change made on the iPhone.
            if let stamp = state.sections[name], stamp.dataHash != hash, remoteTime > stamp.updatedAt,
               let both = bothChanges(local: data, remote: normalized, since: stamp.fields) {
                let time = max(localTime, remoteTime.addingTimeInterval(1))
                var section = remoteSection
                section.fields["updatedAt"] = .string(FlowSyncTime.string(time))
                section.fields["device"] = .string(device)
                section.fields["data"] = overlay(keepingUnread(both, of: remoteSection.data, read: normalized, section: name, since: fields), onto: droppingCleared(remoteSection.data, read: normalized, local: both, section: name))
                merged.sections[name] = section
                if both != data { apply[name] = both }
                stamps[name] = .init(updatedAt: time, dataHash: FlowSyncJSON.hash(both), device: device, fields: fieldHashes(both, section: name))
                continue
            }
            let remoteWins: Bool
            if remoteTime > localTime {
                remoteWins = true
            } else if remoteTime < localTime {
                remoteWins = false
            } else if normalized == data || carried == remoteSection.data {
                remoteWins = true
            } else {
                // Same moment, different data: both devices pick the same one, so they settle.
                remoteWins = canonical(remoteSection.data) >= canonical(carried)
            }

            if remoteWins {
                if normalized != data { apply[name] = remoteSection.data }
                stamps[name] = .init(updatedAt: remoteTime, dataHash: FlowSyncJSON.hash(normalized), device: remoteSection.device, fields: fieldHashes(normalized, section: name))
            } else {
                var section = remoteSection
                section.fields["updatedAt"] = .string(FlowSyncTime.string(localTime))
                section.fields["device"] = .string(localDevice)
                section.fields["data"] = carried
                merged.sections[name] = section
                stamps[name] = .init(updatedAt: localTime, dataHash: hash, device: localDevice, fields: fieldHashes(data, section: name))
            }
        }
        return Result(payload: merged, apply: apply, stamps: stamps)
    }

    /// Preference sections alone are merged setting by setting; a server or an add-on list is one thing.
    static func fieldHashes(_ data: JSONValue, section: String) -> [String: String]? {
        guard FlowSyncSectionName.preferences.contains(section), case .object(let object) = data else { return nil }
        return object.mapValues(FlowSyncJSON.hash)
    }

    /// The server's settings with those changed on this device since `fields` laid over them, or nil when that can't be told.
    static func bothChanges(local: JSONValue, remote: JSONValue, since fields: [String: String]?) -> JSONValue? {
        guard let fields, case .object(let here) = local, case .object(var out) = remote else { return nil }
        for (key, value) in here where fields[key] != FlowSyncJSON.hash(value) || out[key] == nil { out[key] = value }
        return .object(out)
    }

    /// `local` as it may go up: a setting this version can't read, such as a theme a newer one added, is a stand-in here, so the
    /// server's own value goes back in its place unless the setting was changed on this device. Without this, an older app that
    /// showed the default for want of the theme made it the default everywhere with the next change of anything else.
    static func keepingUnread(_ local: JSONValue, of remote: JSONValue, read: JSONValue, section: String, since fields: [String: String]?) -> JSONValue {
        guard FlowSyncSectionName.preferences.contains(section),
              case .object(var out) = local, case .object(let theirs) = remote, case .object(let here) = read else { return local }
        for (key, value) in out where here[key] == value {
            if let fields, fields[key] != FlowSyncJSON.hash(value) { continue }
            if let raw = theirs[key] { out[key] = raw }
        }
        return .object(out)
    }

    /// The server's copy of a preference section without what was cleared on this device inside it: a share's password, a
    /// playlist's guide address. JSON leaves an empty one out, which the overlay below would take for a field it doesn't know
    /// and keep. What this version reads in the server's copy (`read`) and no longer has itself was cleared; a field only a newer
    /// app knows is never in `read`, so it stays. In the payload, a field that isn't there is one that isn't set.
    static func droppingCleared(_ remote: JSONValue, read: JSONValue, local: JSONValue, section: String) -> JSONValue {
        guard FlowSyncSectionName.preferences.contains(section) else { return remote }
        return droppingCleared(remote, read: read, local: local)
    }

    private static func droppingCleared(_ remote: JSONValue, read: JSONValue, local: JSONValue) -> JSONValue {
        switch (remote, read, local) {
        case (.object(var out), .object(let read), .object(let local)):
            for (key, value) in out {
                guard let known = read[key] else { continue }
                out[key] = local[key].map { droppingCleared(value, read: known, local: $0) }
            }
            return .object(out)
        case (.array(let items), .array(let read), .array(let local)):
            return .array(items.map { item in
                guard let id = identity(item), let known = read.first(where: { identity($0) == id }),
                      let mine = local.first(where: { identity($0) == id }) else { return item }
                return droppingCleared(item, read: known, local: mine)
            })
        default:
            return remote
        }
    }

    /// `local` laid over `remote`: everything local says wins, and whatever only the server's copy has
    /// (fields a newer app added) stays. List items are matched by `id`, or by `url` where there is none.
    static func overlay(_ local: JSONValue, onto remote: JSONValue) -> JSONValue {
        switch (local, remote) {
        case (.object(let l), .object(let r)):
            var out = r
            for (key, value) in l { out[key] = r[key].map { overlay(value, onto: $0) } ?? value }
            return .object(out)
        case (.array(let l), .array(let r)):
            return .array(l.map { item in
                guard let identity = identity(item), let match = r.first(where: { self.identity($0) == identity }) else { return item }
                return overlay(item, onto: match)
            })
        default:
            return local
        }
    }

    private static func identity(_ value: JSONValue) -> String? {
        guard case .object(let object) = value else { return nil }
        if let id = object["id"]?.string { return "id:" + id }
        if let url = object["url"]?.string { return "url:" + url }
        return nil
    }

    private static func canonical(_ value: JSONValue) -> String {
        (try? FlowSyncJSON.canonical(value)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }
}
