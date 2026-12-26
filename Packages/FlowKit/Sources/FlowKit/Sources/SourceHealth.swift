import Foundation

/// How each provider answered the last time it was asked, for Settings → Sources. A list that comes back short says which
/// provider was missing only while it is open; this is where to look for the one that is always slow, or needs signing in
/// again. Kept while the app is open and never stored: it says nothing about what was looked for. The website's health.ts
/// uses the same words.
public struct SourceHealth: Equatable, Sendable {
    public struct Answer: Equatable, Sendable {
        /// nil when nobody was waiting, so that how long it took says nothing about the provider.
        public var took: TimeInterval?
        public var failure: SourceResolutionFailure?

        /// "Answered in 0.8 s", or what went wrong.
        public var text: String {
            if let failure { return failure.localizedDescription }
            guard let took else { return "Answered" }
            return took < 10 ? String(format: "Answered in %.1f s", max(took, 0.1)) : "Answered in \(Int(took.rounded())) s"
        }
    }

    private var asked: [String: Date] = [:]
    private var last: [String: Answer] = [:]

    public init() {}

    /// nil until the provider has answered.
    public subscript(providerID: String) -> Answer? { last[providerID] }

    /// `timed` is false for a search made ahead of time, which waits its turn behind whatever the viewer asks for.
    public mutating func note(_ update: SourceUpdate, timed: Bool = true, now: Date = Date()) {
        switch update {
        case .loading(let id, _):
            asked[id] = timed ? now : nil
        case .loaded(let id, _):
            // An untimed answer doesn't take away a time that was measured.
            last[id] = Answer(took: asked.removeValue(forKey: id).map { now.timeIntervalSince($0) } ?? last[id]?.took, failure: nil)
        case .failed(let id, _, let error):
            asked[id] = nil
            switch error {
            // The provider is well: it has no such title, or nobody waited for it.
            case .cancelled: break
            case .noMatches, .unsupported: last[id] = Answer(took: last[id]?.took, failure: nil)
            default: last[id] = Answer(took: nil, failure: error)
            }
        case .finished: break
        }
    }
}
