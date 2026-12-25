import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Looks into an HLS stream that Apple's player plays as sound only. A radio station is meant to be that. A channel sending
/// HEVC in a transport stream, as many IPTV providers do, isn't: Apple's player leaves its picture out and reports nothing.
public enum HiddenPicture {
    /// Whether the stream carries a picture. nil when it can't be told: another kind of stream, an encrypted one, no answer.
    public static func exists(in playlist: URL, headers: [String: String] = [:], session: URLSession = .shared) async -> Bool? {
        // A sign-in in the address opens its pieces as well, and is told to nobody else.
        let signIn = AddressSignIn(playlist)
        let playlist = signIn?.address ?? playlist
        guard var (text, address) = await self.playlist(at: playlist, headers: headers, session: session, signIn: signIn) else { return nil }
        if let variant = firstVariant(in: text) {
            guard let url = URL(string: variant, relativeTo: address)?.absoluteURL, let next = await self.playlist(at: url, headers: headers, session: session, signIn: signIn) else { return nil }
            (text, address) = next
        }
        guard !text.contains("METHOD=AES-128"), let piece = pieceToRead(in: text), let url = URL(string: piece, relativeTo: address)?.absoluteURL,
              let (data, _) = await fetch(url, headers: headers, upTo: 512 * 1024, session: session, signIn: signIn) else { return nil }
        return hasPicture([UInt8](data))
    }

    /// The first rendition a master playlist lists.
    static func firstVariant(in playlist: String) -> String? {
        let lines = lines(of: playlist)
        guard let tag = lines.firstIndex(where: { $0.hasPrefix("#EXT-X-STREAM-INF") }) else { return nil }
        return lines[(tag + 1)...].first { !$0.hasPrefix("#") }
    }

    /// What describes the stream: the header its fragments share, or else its newest segment (a live playlist drops its oldest first).
    static func pieceToRead(in playlist: String) -> String? {
        let lines = lines(of: playlist)
        if let map = lines.last(where: { $0.hasPrefix("#EXT-X-MAP") }), let start = map.range(of: "URI=\""),
           let end = map[start.upperBound...].firstIndex(of: "\"") {
            return String(map[start.upperBound..<end])
        }
        return lines.last { !$0.hasPrefix("#") }
    }

    private static func lines(of playlist: String) -> [String] {
        playlist.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// From a segment's first bytes: a transport stream lists its tracks in its programme map, a fragment's header names their kinds.
    static func hasPicture(_ bytes: [UInt8]) -> Bool? {
        if let start = packetStart(bytes) { return mapsPicture(bytes, from: start) }
        guard bytes.count > 8, ["ftyp", "moov", "styp"].contains(String(decoding: bytes[4..<8], as: UTF8.self)) else { return nil }
        let data = Data(bytes)
        guard data.range(of: Data("hdlr".utf8)) != nil else { return nil }
        return data.range(of: Data("vide".utf8)) != nil
    }

    private static func packetStart(_ bytes: [UInt8]) -> Int? {
        (0..<188).first { start in
            stride(from: start, through: start + 376, by: 188).allSatisfy { bytes.indices.contains($0) && bytes[$0] == 0x47 }
        }
    }

    private static func mapsPicture(_ bytes: [UInt8], from start: Int) -> Bool? {
        guard let programmes = section(of: 0, in: bytes, from: start) else { return nil }
        // Table header 8 bytes, checksum 4; each programme 4 bytes: its number, then where its map is.
        var maps: [Int] = []
        for entry in stride(from: 8, to: programmes.count - 7, by: 4) where programmes[entry] != 0 || programmes[entry + 1] != 0 {
            maps.append(Int(programmes[entry + 2] & 0x1F) << 8 | Int(programmes[entry + 3]))
        }
        var read = false
        for map in maps {
            guard let table = section(of: map, in: bytes, from: start), table.count > 16 else { continue }
            read = true
            var entry = 12 + (Int(table[10] & 0x0F) << 8 | Int(table[11]))
            while entry + 5 <= table.count - 4 {
                let length = Int(table[entry + 3] & 0x0F) << 8 | Int(table[entry + 4])
                let described = table[(entry + 5)..<min(entry + 5 + length, table.count)]
                if isPicture(type: table[entry], description: Array(described)) { return true }
                entry += 5 + length
            }
        }
        return read ? false : nil
    }

    /// MPEG-1 and 2, MPEG-4, H.264, HEVC, VVC, AVS and VC-1 have numbers of their own. Private data (6) says what it is in its description.
    private static func isPicture(type: UInt8, description: [UInt8]) -> Bool {
        if [0x01, 0x02, 0x10, 0x1B, 0x20, 0x24, 0x33, 0x42, 0xD1, 0xD2, 0xEA].contains(type) { return true }
        guard type == 0x06 else { return false }
        let text = Data(description)
        return ["HEVC", "AV01", "VVC "].contains { text.range(of: Data($0.utf8)) != nil }
    }

    /// The first whole table sent under `id`, from its first byte to its checksum.
    private static func section(of id: Int, in bytes: [UInt8], from start: Int) -> [UInt8]? {
        var table: [UInt8] = []
        var packet = start
        while packet + 188 <= bytes.count, bytes[packet] == 0x47 {
            defer { packet += 188 }
            guard Int(bytes[packet + 1] & 0x1F) << 8 | Int(bytes[packet + 2]) == id else { continue }
            let control = bytes[packet + 3] >> 4 & 0x3
            guard control == 1 || control == 3 else { continue }
            var payload = packet + 4
            if control == 3 { payload += 1 + Int(bytes[packet + 4]) }
            guard payload < packet + 188 else { continue }
            if bytes[packet + 1] & 0x40 != 0 {
                payload += 1 + Int(bytes[payload])
                guard payload < packet + 188 else { continue }
                table = []
            } else if table.isEmpty { continue }
            table += bytes[payload..<(packet + 188)]
            guard table.count >= 3 else { continue }
            let length = 3 + (Int(table[1] & 0x0F) << 8 | Int(table[2]))
            if table.count >= length { return length >= 12 ? Array(table.prefix(length)) : nil }
        }
        return nil
    }

    // MARK: Fetching

    private static func playlist(at url: URL, headers: [String: String], session: URLSession, signIn: AddressSignIn?) async -> (String, URL)? {
        guard let (data, final) = await fetch(url, headers: headers, upTo: 2 * 1024 * 1024, session: session, signIn: signIn), data.starts(with: Data("#EXTM3U".utf8)) else { return nil }
        return (String(decoding: data, as: UTF8.self), final)
    }

    private static func fetch(_ url: URL, headers: [String: String], upTo limit: Int, session: URLSession, signIn: AddressSignIn?) async -> (Data, URL)? {
        var request = URLRequest(url: url, timeoutInterval: 8)
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        #if canImport(FoundationNetworking)
        if let signIn, let host = url.host, signIn.belongs(toHost: host, port: url.port ?? (url.scheme == "https" ? 443 : 80)) {
            request.setValue(signIn.basicHeader, forHTTPHeaderField: "Authorization")
        }
        guard let (data, response) = try? await session.data(for: request) else { return nil }
        #else
        // Read only as far as needed: some panels answer a request for a part with the whole segment.
        guard let (stream, response) = try? await session.bytes(for: request, delegate: signIn) else { return nil }
        var data = Data(), bytes = stream.makeAsyncIterator()
        // One that breaks off is judged by what came before that.
        while data.count < limit, let byte = try? await bytes.next() { data.append(byte) }
        #endif
        guard let answer = response as? HTTPURLResponse, (200..<300).contains(answer.statusCode), let final = answer.url else { return nil }
        return (data.prefix(limit), final)
    }
}
