import Foundation
#if canImport(Security)
import Security
#endif

/// Atomic JSON files in Application Support (or a caller-provided directory).
public struct JSONFileStore: Sendable {
    /// A second, compressed copy of a few files in the app's preferences, for a directory the system may empty. Apple TV
    /// allows an app about 500 KB there, so a file that packs to more than `limit` bytes has no copy at all, rather than an old one.
    public struct Backup: Sendable {
        public var suite: String?
        public var prefix: String
        public var names: Set<String>
        public var limit: Int

        public init(suite: String? = nil, prefix: String, names: Set<String>, limit: Int = 200_000) {
            self.suite = suite
            self.prefix = prefix
            self.names = names
            self.limit = limit
        }

        private var defaults: UserDefaults { suite.flatMap { UserDefaults(suiteName: $0) } ?? .standard }
        private func key(_ name: String) -> String { "flow.store.\(prefix).\(name)" }

        func save(_ data: Data, _ name: String) {
            guard names.contains(name) else { return }
            if let packed = Self.pack(data), packed.count <= limit {
                defaults.set(packed, forKey: key(name))
            } else {
                remove(name)
            }
        }

        func load(_ name: String) -> Data? {
            guard names.contains(name) else { return nil }
            return defaults.data(forKey: key(name)).flatMap(Self.unpack)
        }

        func contains(_ name: String) -> Bool {
            names.contains(name) && defaults.object(forKey: key(name)) != nil
        }

        func remove(_ name: String) { if names.contains(name) { defaults.removeObject(forKey: key(name)) } }

        #if canImport(Darwin)
        private static func pack(_ data: Data) -> Data? { try? (data as NSData).compressed(using: .zlib) as Data }
        private static func unpack(_ data: Data) -> Data? { try? (data as NSData).decompressed(using: .zlib) as Data }
        #else
        private static func pack(_ data: Data) -> Data? { data }
        private static func unpack(_ data: Data) -> Data? { data }
        #endif
    }

    public let directory: URL
    let backup: Backup?

    public init(directory: URL, backup: Backup? = nil) {
        self.directory = directory
        self.backup = backup
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// Where the app keeps what it must not lose. A real Apple TV refuses every write to Application Support (its simulator
    /// allows them), so there the files live in Caches, with settings and the library also kept in preferences in case
    /// the system empties Caches.
    public static func applicationSupport(_ folder: String = "Flow") -> JSONFileStore {
        #if os(tvOS)
        return JSONFileStore(directory: caches(folder).directory, backup: Backup(prefix: folder, names: ["settings", "library"]))
        #else
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return JSONFileStore(directory: base.appendingPathComponent(folder, isDirectory: true))
        #endif
    }

    public static func caches(_ folder: String = "Flow") -> JSONFileStore {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return JSONFileStore(directory: base.appendingPathComponent(folder, isDirectory: true))
    }

    func url(_ name: String) -> URL { directory.appendingPathComponent(name + ".json") }

    public func load<T: Decodable>(_ type: T.Type, _ name: String) -> T? {
        guard let data = loadData(name) else { return nil }
        return try? JSONDecoder.flow.decode(T.self, from: data)
    }

    public func loadData(_ name: String) -> Data? { (try? Data(contentsOf: url(name))) ?? backup?.load(name) }

    public func contains(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: url(name).path) || (backup?.contains(name) ?? false)
    }

    /// What was synced last time, but only beside the files it describes. Without one of them, the state would make what
    /// is missing look like something the person removed, and the removal would go to their other devices.
    public func loadSyncState<T: Decodable>(_ type: T.Type, _ name: String, describing files: [String]) -> T? {
        files.allSatisfy(contains) ? load(type, name) : nil
    }

    public func save<T: Encodable>(_ value: T, _ name: String) {
        guard let data = try? JSONEncoder.flow.encode(value) else { return }
        saveData(data, name)
    }

    public func saveData(_ data: Data, _ name: String) {
        // The system can take the folder itself along with what was in it.
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: url(name), options: .atomic)
        backup?.save(data, name)
    }

    public func remove(_ name: String) {
        try? FileManager.default.removeItem(at: url(name))
        backup?.remove(name)
    }

    public func modificationDate(_ name: String) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url(name).path))?[.modificationDate] as? Date
    }

    public func removeAll() {
        for file in (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [] {
            try? FileManager.default.removeItem(at: file)
        }
        for name in backup?.names ?? [] { backup?.remove(name) }
    }

    public var sizeInBytes: Int64 {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }
}

/// A small expiring cache on top of JSONFileStore for API responses.
public actor ResponseCache {
    struct Entry<T: Codable>: Codable { var storedAt: Date; var value: T }
    let store: JSONFileStore
    private var memory: [String: (Date, Any)] = [:]
    private var memoryOrder: [String] = []
    /// Requests already on their way, so shelves asking for the same thing at launch share one fetch.
    private var inflight: [String: Task<Any, Error>] = [:]
    /// Cold-disk reads deduplicated per key and run off the actor so launch reads decode in parallel.
    private var diskReads: [String: Task<(Date, Any)?, Never>] = [:]
    private var generation = 0
    /// Disk writes and wipes in the order they were asked for, so an older copy never lands after a newer
    /// one and `clear()` isn't undone by a write still waiting.
    private let diskQueue = DispatchQueue(label: "app.flow.response-cache", qos: .utility)

    public init(store: JSONFileStore) { self.store = store }

    private func rememberInMemory(_ entry: (Date, Any), for key: String) {
        if memory[key] == nil {
            memoryOrder.append(key)
            while memoryOrder.count > 512 {
                let oldest = memoryOrder.removeFirst()
                memory.removeValue(forKey: oldest)
            }
        }
        memory[key] = entry
    }

    public func value<T: Codable & Sendable>(_ key: String, maxAge: TimeInterval, as type: T.Type = T.self) async -> T? {
        guard let (date, value) = await entry(key, as: type), Date().timeIntervalSince(date) < maxAge else { return nil }
        return value
    }

    /// The stored value and when it was stored, however old.
    private func entry<T: Codable & Sendable>(_ key: String, as type: T.Type) async -> (Date, T)? {
        if let (date, value) = memory[key], let typed = value as? T { return (date, typed) }
        if let running = diskReads[key] {
            if let (date, value) = await running.value, let typed = value as? T { return (date, typed) }
            return nil
        }
        let gen = generation
        let store = self.store
        let name = Self.fileName(key)
        let task = Task.detached(priority: .userInitiated) { () -> (Date, Any)? in
            guard let loaded = store.load(Entry<T>.self, name) else { return nil }
            return (loaded.storedAt, loaded.value)
        }
        diskReads[key] = task
        let result = await task.value
        if diskReads[key] == task { diskReads[key] = nil }
        guard let (date, value) = result, let typed = value as? T else { return nil }
        if gen == generation && memory[key] == nil {
            rememberInMemory((date, value), for: key)
        }
        return (date, typed)
    }

    public func set<T: Codable & Sendable>(_ value: T, for key: String) {
        let now = Date()
        rememberInMemory((now, value), for: key)
        // Encoding and writing happen off the actor: they're the slow part, and nothing waits on them.
        let store = self.store, name = Self.fileName(key)
        diskQueue.async { store.save(Entry(storedAt: now, value: value), name) }
    }

    /// Suspends until every pending asynchronous disk write in `diskQueue` has finished.
    public func flush() async {
        await withCheckedContinuation { continuation in
            diskQueue.async {
                continuation.resume()
            }
        }
    }

    /// Returns a cached value or computes and stores a fresh one. Concurrent calls for the same key
    /// share one computation and its failure; when it fails, an expired copy is better than nothing
    /// (offline, a flaky network), so that's returned instead of the error. A rejected key or session
    /// is the exception: old data shown forever would hide that it needs fixing.
    public func cached<T: Codable & Sendable>(_ key: String, maxAge: TimeInterval, _ produce: @Sendable @escaping () async throws -> T) async throws -> T {
        let stale = await entry(key, as: T.self)
        if let (date, value) = stale {
            let age = Date().timeIntervalSince(date)
            if age < maxAge { return value }
            if let saved = Self.saved, age < saved.maxAge {
                saved.markUsed()
                return value
            }
        }
        if let running = inflight[key] {
            do {
                if let value = try await running.value as? T { return value }
            } catch {
                return try fallback(stale, for: error)
            }
            // The same key holding another type: fetch our own below.
        }
        let task = Task<Any, Error> { try await produce() }
        inflight[key] = task
        // Only remove our own entry: another caller may have replaced it while this one was suspended.
        defer { if inflight[key] == task { inflight[key] = nil } }
        do {
            guard let fresh = try await task.value as? T else { throw CancellationError() }
            set(fresh, for: key)
            return fresh
        } catch {
            return try fallback(stale, for: error)
        }
    }

    // MARK: What was saved last time

    /// How old a copy the work under way takes, and whether it has taken one that was past its age.
    private final class Saved: @unchecked Sendable {
        let maxAge: TimeInterval
        private let lock = NSLock()
        private var used = false
        init(maxAge: TimeInterval) { self.maxAge = maxAge }
        func markUsed() { lock.withLock { used = true } }
        var wasUsed: Bool { lock.withLock { used } }
    }
    @TaskLocal private static var saved: Saved?

    /// Runs `work` with the copies kept from last time, past their age too, for a page that would otherwise stand empty while it
    /// asks. What isn't kept is fetched as ever. `isOld` says that the answer holds something past its age, so the caller asks
    /// again, without this, for what is new.
    public static func savedFirst<T>(upTo maxAge: TimeInterval = 3 * 86400, isolation: isolated (any Actor)? = #isolation,
                                     _ work: () async throws -> T) async rethrows -> (value: T, isOld: Bool) {
        let saved = Saved(maxAge: maxAge)
        let value = try await $saved.withValue(saved, operation: work)
        return (value, saved.wasUsed)
    }

    private func fallback<T>(_ stale: (Date, T)?, for error: Error) throws -> T {
        if let (_, value) = stale, !Self.isRejectedCredential(error) { return value }
        throw error
    }

    static func isRejectedCredential(_ error: Error) -> Bool {
        switch error as? FlowError {
        case .unauthorized?, .missingCredential?: return true
        default: return false
        }
    }

    public func clear() {
        generation += 1
        memory = [:]
        memoryOrder = []
        inflight = [:]
        for task in diskReads.values { task.cancel() }
        diskReads = [:]
        let store = self.store
        // Waits for writes already queued, so none of them lands after the wipe.
        diskQueue.sync { store.removeAll() }
    }

    static func fileName(_ key: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in key.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        return "c_" + String(hash, radix: 16)
    }
}

/// Secrets storage. Keychain on Apple platforms; a file fallback elsewhere (tests, Linux).
public protocol SecretStore: Sendable {
    func load() -> Credentials
    func save(_ credentials: Credentials)
}

public struct FileSecretStore: SecretStore {
    let store: JSONFileStore
    public init(store: JSONFileStore) { self.store = store }
    public func load() -> Credentials { store.load(Credentials.self, "credentials") ?? Credentials() }
    public func save(_ credentials: Credentials) { store.save(credentials, "credentials") }
}

#if canImport(Security)
public struct KeychainSecretStore: SecretStore {
    let service: String
    let account = "credentials"
    /// When true the item syncs through iCloud Keychain to the user's other devices.
    let synchronizable: Bool

    public init(service: String = "app.flow.credentials", synchronizable: Bool = true) {
        self.service = service
        self.synchronizable = synchronizable
    }

    private var baseQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account,
         kSecAttrSynchronizable as String: synchronizable ? kCFBooleanTrue as Any : kCFBooleanFalse as Any]
    }

    public func load() -> Credentials {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data,
              let creds = try? JSONDecoder.flow.decode(Credentials.self, from: data) else { return Credentials() }
        return creds
    }

    public func save(_ credentials: Credentials) {
        guard let data = try? JSONEncoder.flow.encode(credentials) else { return }
        let attributes: [String: Any] = [kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock]
        let status = SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var add = baseQuery
            add.merge(attributes) { _, b in b }
            SecItemAdd(add as CFDictionary, nil)
        }
    }
}
#endif
