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
}
