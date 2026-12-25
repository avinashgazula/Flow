import Foundation

/// FNV-1a — stable across launches, unlike `hashValue`.
enum StableHash {
    static func hex(_ string: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in string.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        return String(hash, radix: 16)
    }
}

/// What a saved guide is kept under. Two people with logins at the same address have the same addresses and may get other
/// guides, but a login has no place in a file's name, not even scrambled: a short password can be guessed from that. So the
/// name has a number in it instead, which goes up whenever a login changes.
public enum LiveGuideCache {
    public static func name(for providers: [IPTVProviderConfig], signIns: Int) -> String {
        let parts = providers.map { provider in
            [provider.id, bare(provider.url), provider.epgURL.map(bare) ?? ""].joined(separator: "|")
        }
        return "epg-" + StableHash.hex((parts + ["\(signIns)"]).joined(separator: "\n"))
    }

    /// Whether somebody else's login, or a new one, is in use at a provider that was there before.
    public static func signInChanged(from old: [IPTVProviderConfig], to new: [IPTVProviderConfig]) -> Bool {
        let before = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return new.contains { provider in
            guard let known = before[provider.id] else { return false }
            return login(known) != login(provider)
        }
    }

    private static func login(_ provider: IPTVProviderConfig) -> [String] {
        [provider.username ?? "", provider.password ?? "", secrets(provider.url), provider.epgURL.map(secrets) ?? ""]
    }

    /// The parts of an address that can hold a login. A panel's playlist address has it in the query.
    private static func secrets(_ url: URL) -> String { [url.user ?? "", url.password ?? "", url.query ?? ""].joined(separator: "|") }

    private static func bare(_ url: URL) -> String {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return "" }
        parts.user = nil
        parts.password = nil
        parts.query = nil
        return parts.string ?? ""
    }
}
