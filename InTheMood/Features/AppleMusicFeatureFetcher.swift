import Foundation

/// Resolves audio features for Apple Music tracks via ReccoBeats text search:
/// search "title artist" → match candidate by ISRC (fallback title+duration)
/// → batch-fetch features by ReccoBeats UUID.
///
/// Works through the library in rounds so each round's results can be saved
/// and used straight away: the player can start long before the last song is
/// read, and a library half read when the app closes isn't read again.
enum AppleMusicFeatureFetcher {
    /// Searches in flight at once. ReccoBeatsGate paces the actual requests;
    /// this overlaps their round trips (each search takes about a second).
    static let maxConcurrentSearches = 6
    /// Songs per round. Small first rounds get the player going sooner.
    static let firstRoundSize = 60
    static let roundSize = 200
    static let durationToleranceMs = 2000

    private enum Resolution {
        case matched(reccoID: String)
        case noMatch
        case failed
    }

    /// Hands each round's entries, keyed by featureKey, to `onRound`. A `nil`
    /// value is a confirmed no-match (cache permanently). Tracks whose search
    /// failed outright are left out so they retry on the next analysis.
    static func fetch(tracks: [LibraryTrack],
                      progress: @escaping @MainActor (Int, Int) -> Void,
                      onRound: ([String: AudioFeatures?]) async -> Void) async throws {
        // The same song often sits in a library more than once (album copy,
        // playlist copy): search each title + artist once.
        var groups: [String: [LibraryTrack]] = [:]
        var order: [String] = []
        for track in tracks {
            let text = searchText(for: track)
            if groups[text] == nil { order.append(text) }
            groups[text, default: []].append(track)
        }

        let total = tracks.count
        var done = 0
        var start = 0
        while start < order.count {
            try Task.checkCancellation()
            let size = start == 0 ? firstRoundSize : roundSize
            let round = Array(order[start..<min(start + size, order.count)])
            start += round.count

            let resolutions = try await search(round, groups: groups) { finished in
                done += finished
                let completed = done
                await progress(completed, total)
            }

            let matchedIDs = resolutions.values.compactMap { r -> String? in
                if case .matched(let id) = r { return id }
                return nil
            }
            let features = try await ReccoBeatsAPI.featuresByReccoID(matchedIDs)

            var entries: [String: AudioFeatures?] = [:]
            for (text, resolution) in resolutions {
                for track in groups[text] ?? [] {
                    switch resolution {
                    case .matched(let reccoID):
                        entries[track.featureKey] = .some(features[reccoID])  // nil = matched but no data
                    case .noMatch:
                        entries[track.featureKey] = AudioFeatures?.none
                    case .failed:
                        break
                    }
                }
            }
            await onRound(entries)
        }
    }

    /// Sliding window of concurrent searches for one round.
    private static func search(_ texts: [String], groups: [String: [LibraryTrack]],
                               finished: (Int) async -> Void) async throws -> [String: Resolution] {
        var results: [String: Resolution] = [:]
        try await withThrowingTaskGroup(of: (String, Resolution).self) { group in
            var iterator = texts.makeIterator()
            var inFlight = 0
            func addNext() {
                guard let text = iterator.next(), let tracks = groups[text] else { return }
                group.addTask { (text, await resolve(text, tracks: tracks)) }
                inFlight += 1
            }
            for _ in 0..<maxConcurrentSearches { addNext() }
            while inFlight > 0, let (text, resolution) = try await group.next() {
                inFlight -= 1
                results[text] = resolution
                await finished(groups[text]?.count ?? 1)
                addNext()
            }
        }
        return results
    }

    private static func searchText(for track: LibraryTrack) -> String {
        "\(track.name) \(track.artist)"
    }

    private static func resolve(_ text: String, tracks: [LibraryTrack]) async -> Resolution {
        let candidates: [ReccoBeatsAPI.SearchCandidate]
        do {
            candidates = try await ReccoBeatsAPI.search(text)
        } catch {
            return .failed
        }

        for track in tracks {
            if let isrc = track.isrc?.uppercased(),
               let match = candidates.first(where: { $0.isrc?.uppercased() == isrc }) {
                return .matched(reccoID: match.id)
            }
        }
        for track in tracks {
            if let durationMs = track.durationMs,
               let match = candidates.first(where: { candidate in
                   candidate.trackTitle.caseInsensitiveCompare(track.name) == .orderedSame
                       && candidate.durationMs.map { abs($0 - durationMs) <= durationToleranceMs } == true
               }) {
                return .matched(reccoID: match.id)
            }
        }
        return .noMatch
    }
}
