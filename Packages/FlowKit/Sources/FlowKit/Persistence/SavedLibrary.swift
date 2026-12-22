import Foundation

/// The viewer's library as it is found at launch: history, watchlist, favourites, ratings and places.
public enum SavedLibrary {
    static let file = "library", previous = "library-previous"

    /// The library in `store`, or an empty one when there is none. A file that can't be read whole used to open as an empty
    /// library, which the next change then saved over it. Now every entry that can be read is kept, a copy from an earlier
    /// day fills in the rest, and the damaged file stays beside the others to recover from. What was synced last time is
    /// forgotten, as `SavedSettings` does: with it, what is missing here would look removed, and go from every other device.
    public static func load(from store: JSONFileStore, now: Date = Date()) -> LocalLibrary {
        guard let data = store.loadData(file) else { return LocalLibrary() }
        if let library = try? JSONDecoder.flow.decode(LocalLibrary.self, from: data) {
            // Once a day, the file that has just been read well is set aside.
            if store.modificationDate(previous).map({ now.timeIntervalSince($0) > 86_400 }) ?? true { store.saveData(data, previous) }
            return library
        }
        try? data.write(to: store.directory.appendingPathComponent("library-unreadable-\(Int(now.timeIntervalSince1970)).json"), options: .atomic)
        for state in ["sync-state", "account-state"] { store.remove(state) }
        let earlier = store.load(LocalLibrary.self, previous) ?? LocalLibrary()
        guard let readable = readable(in: data) else { return earlier }
        return readable.merged(with: earlier)
    }

    /// The entries that can be read, one by one; nil when the file isn't JSON at all.
    static func readable(in data: Data) -> LocalLibrary? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        func one<T: Decodable>(_ value: Any) -> T? {
            guard let bytes = try? JSONSerialization.data(withJSONObject: value, options: .fragmentsAllowed) else { return nil }
            return try? JSONDecoder.flow.decode(T.self, from: bytes)
        }
        func list<T: Decodable>(_ key: String) -> [T] { (root[key] as? [Any] ?? []).compactMap(one) }
        func table<T: Decodable>(_ key: String) -> [String: T] { (root[key] as? [String: Any] ?? [:]).compactMapValues(one) }
        var library = LocalLibrary()
        library.progress = list("progress")
        library.history = list("history")
        library.watchlist = list("watchlist")
        library.favourites = list("favourites")
        library.rewatches = list("rewatches")
        library.shuffle = list("shuffle")
        library.items = table("items")
        library.removed = table("removed")
        library.ratings = table("ratings")
        return library
    }
}
