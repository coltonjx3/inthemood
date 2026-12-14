import Foundation

struct ScoredTrack: Identifiable, Hashable {
    let track: LibraryTrack
    let vibe: Double

    var id: String { track.id }
}

enum VibeEngine {
    /// Scalar "vibe" in 0...1: 0 = chill, 1 = hype. Blend of normalized tempo and energy.
    static func vibe(for features: AudioFeatures) -> Double {
        let range = AppConfig.tempoRange
        let normTempo = min(max((features.tempo - range.lowerBound) / (range.upperBound - range.lowerBound), 0), 1)
        return AppConfig.tempoWeight * normTempo + (1 - AppConfig.tempoWeight) * features.energy
    }

    /// Tracks without features are excluded — unless that leaves too small a
    /// pool, in which case they're included at a neutral 0.5.
    static func buildPool(tracks: [LibraryTrack], features: [String: AudioFeatures]) -> [ScoredTrack] {
        let analyzed = tracks.compactMap { track in
            features[track.featureKey].map { ScoredTrack(track: track, vibe: vibe(for: $0)) }
        }
        if analyzed.count >= 10 || analyzed.count == tracks.count {
            return analyzed
        }
        return tracks.map { track in
            ScoredTrack(track: track, vibe: features[track.featureKey].map(vibe(for:)) ?? 0.5)
        }
    }

    /// Picks the next track for the target vibe: nearest matches win, with a
    /// little randomness among the top 5 so repeats of the same slider value
    /// don't loop one song.
    static func pickNext(target: Double, pool: [ScoredTrack], recentlyPlayed: [String]) -> ScoredTrack? {
        guard !pool.isEmpty else { return nil }

        var candidates = pool.filter { !recentlyPlayed.contains($0.track.id) }
        if candidates.isEmpty { candidates = pool }

        let top = candidates
            .sorted { abs($0.vibe - target) < abs($1.vibe - target) }
            .prefix(5)
        let weights = top.map { 1.0 / (abs($0.vibe - target) + 0.05) }

        var roll = Double.random(in: 0..<weights.reduce(0, +))
        for (candidate, weight) in zip(top, weights) {
            roll -= weight
            if roll <= 0 { return candidate }
        }
        return top.last
    }

    /// How many recently-played IDs to keep, scaled to pool size.
    static func recencyLimit(poolSize: Int) -> Int {
        min(15, max(1, poolSize / 3))
    }
}
