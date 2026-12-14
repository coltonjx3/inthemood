import Foundation

/// Resolves audio features for Apple Music tracks via ReccoBeats text search:
/// search "title artist" → match candidate by ISRC (fallback title+duration)
/// → batch-fetch features by ReccoBeats UUID.
enum AppleMusicFeatureFetcher {
    static let maxConcurrentSearches = 4
    static let durationToleranceMs = 2000

    private enum Resolution {
        case matched(featureKey: String, reccoID: String)
        case noMatch(featureKey: String)
        case failed
    }

    /// Returns entries keyed by featureKey. A `nil` value is a confirmed
    /// no-match (cache permanently). Tracks whose search failed outright are
    /// omitted so they retry on the next analysis.
    static func fetch(tracks: [LibraryTrack],
                      progress: @escaping @MainActor (Int, Int) -> Void) async throws -> [String: AudioFeatures?] {
        let total = tracks.count
        var resolutions: [Resolution] = []
        var done = 0

        // Sliding window of concurrent searches.
        try await withThrowingTaskGroup(of: Resolution.self) { group in
            var iterator = tracks.makeIterator()
            var inFlight = 0
            func addNext() {
                if let track = iterator.next() {
                    group.addTask { await resolve(track) }
                    inFlight += 1
                }
            }
            for _ in 0..<maxConcurrentSearches { addNext() }
            while inFlight > 0 {
                guard let resolution = try await group.next() else { break }
                inFlight -= 1
                resolutions.append(resolution)
                done += 1
                let completed = done
                await progress(completed, total)
                addNext()
            }
        }

        // Batch-fetch features for everything that matched.
        let matched = resolutions.compactMap { resolution -> (String, String)? in
            if case .matched(let key, let reccoID) = resolution { return (key, reccoID) }
            return nil
        }
        let features = try await ReccoBeatsAPI.featuresByReccoID(matched.map(\.1))

        var entries: [String: AudioFeatures?] = [:]
        for resolution in resolutions {
            switch resolution {
            case .matched(let key, let reccoID):
                entries[key] = features[reccoID]  // nil here = matched but no feature data
            case .noMatch(let key):
                entries[key] = AudioFeatures?.none
            case .failed:
                break
            }
        }
        return entries
    }

    private static func resolve(_ track: LibraryTrack) async -> Resolution {
        let candidates: [ReccoBeatsAPI.SearchCandidate]
        do {
            candidates = try await ReccoBeatsAPI.search("\(track.name) \(track.artist)")
        } catch {
            return .failed
        }

        if let isrc = track.isrc?.uppercased(),
           let match = candidates.first(where: { $0.isrc?.uppercased() == isrc }) {
            return .matched(featureKey: track.featureKey, reccoID: match.id)
        }
        if let durationMs = track.durationMs,
           let match = candidates.first(where: { candidate in
               candidate.trackTitle.caseInsensitiveCompare(track.name) == .orderedSame
                   && candidate.durationMs.map { abs($0 - durationMs) <= durationToleranceMs } == true
           }) {
            return .matched(featureKey: track.featureKey, reccoID: match.id)
        }
        return .noMatch(featureKey: track.featureKey)
    }
}
