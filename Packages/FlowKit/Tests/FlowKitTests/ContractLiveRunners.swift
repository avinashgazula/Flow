import Foundation
@testable import FlowKit

extension Contracts {
    /// testdata/contracts/live-channel-ids.json, through the playlist parser so the ids are the ones channels really get.
    static func liveChannelIDs(_ c: ContractCase) throws -> JSONValue {
        let provider = c.input["provider"]?.string ?? ""
        let lines = (c.input["channels"]?.array ?? []).enumerated().map { index, channel in
            let guide = channel["tvgID"]?.string.map { " tvg-id=\"\($0)\"" } ?? ""
            return "#EXTINF:-1\(guide),\(channel["name"]?.string ?? "")\nhttps://example.com/\(index).ts"
        }
        let channels = M3UParser.parse("#EXTM3U\n" + lines.joined(separator: "\n"), providerID: provider).channels
        switch c.op {
        case "ids": return .array(channels.map { .string($0.id) })
        case "current":
            let saved = (c.input["saved"]?.array ?? []).compactMap(\.string)
            return .array(ChannelIDs.current(saved, in: channels).map { .string($0) })
        default: throw ContractUnavailable(reason: "unknown op \(c.op ?? "nil")")
        }
    }

    /// testdata/contracts/m3u.json
    static func m3u(_ c: ContractCase) throws -> JSONValue {
        guard c.op == "parse" else { throw ContractUnavailable(reason: "unknown op \(c.op ?? "nil")") }
        let playlist = M3UParser.parse(c.input["text"]?.string ?? "", providerID: "p", base: c.input["base"]?.string.flatMap(URL.init(string:)))
        var out: [String: JSONValue] = ["channels": .array(playlist.channels.map { channel in
            var row: [String: JSONValue] = ["name": .string(channel.name), "url": .string(channel.streamURL.absoluteString)]
            if let agent = channel.userAgent { row["userAgent"] = .string(agent) }
            return .object(row)
        })]
        if let guide = playlist.epgURL { out["epg"] = .string(guide.absoluteString) }
        return .object(out)
    }

    /// testdata/contracts/w3u.json
    static func w3u(_ c: ContractCase) throws -> JSONValue {
        switch c.op {
        case "link":
            guard let url = c.input["url"]?.string.flatMap(URL.init(string:)) else { return .null }
            return .string(ChannelLink.of(url, playsNatively: c.input["native"]?.bool == true).rawValue)
        case "parse":
            let data = try c.input["text"]?.string.map { Data($0.utf8) } ?? JSONEncoder().encode(c.input["list"] ?? .null)
            guard let list = try? W3UParser.parse(data, providerID: "p") else { return .string("refused") }
            return .array(list.channels.map { channel in
                var row: [String: JSONValue] = ["id": .string(channel.id), "name": .string(channel.name), "group": .string(channel.group),
                                                "link": .string(channel.link?.rawValue ?? "none"), "url": .string(channel.streamURL.absoluteString)]
                if let logo = channel.logoURL { row["logo"] = .string(logo.absoluteString) }
                return .object(row)
            })
        default: throw ContractUnavailable(reason: "unknown op \(c.op ?? "nil")")
        }
    }
}
