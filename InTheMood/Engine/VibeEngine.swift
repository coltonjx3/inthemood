import Foundation

struct ScoredTrack: Identifiable, Hashable {
    let track: LibraryTrack
    /// Intensity in 0...1 (0 = chillest) that the slider is matched against.
    let vibe: Double
    /// Raw BPM, when known.
    let tempo: Double?

    var id: String { track.id }
}

enum VibeEngine {
    // MARK: - Slider ↔ BPM

    static func bpm(forSlider value: Double) -> Double {
        let r = AppConfig.tempoRange
        return r.lowerBound + min(max(value, 0), 1) * (r.upperBound - r.lowerBound)
    }

    static func sliderValue(forBPM bpm: Double) -> Double {
        let r = AppConfig.tempoRange
        return min(max((bpm - r.lowerBound) / (r.upperBound - r.lowerBound), 0), 1)
    }

    /// Blend weights for `.intensityBlend`. Missing traits are left out and
    /// the rest re-weighted, so older cached tracks use tempo + energy.
    static let blendWeights = (tempo: 0.45, energy: 0.35, loudness: 0.10, danceability: 0.10)

    /// Score in 0...1 for a track, per `AppConfig.matchMode`.
    static func vibe(for features: AudioFeatures) -> Double {
        let tempo = sliderValue(forBPM: features.tempo)
        guard AppConfig.matchMode == .intensityBlend else { return tempo }
        let w = blendWeights
        var parts: [(Double, Double)] = [(tempo, w.tempo), (clamp(features.energy), w.energy)]
        if let db = features.loudness { parts.append((clamp((db + 30) / 30), w.loudness)) }
        if let d = features.danceability { parts.append((clamp(d), w.danceability)) }
        let total = parts.reduce(0) { $0 + $1.1 }
        return parts.reduce(0) { $0 + $1.0 * $1.1 } / total
    }

    private static func clamp(_ x: Double) -> Double { min(max(x, 0), 1) }

    /// Tracks without features are excluded — unless that leaves too small a
    /// pool, in which case they're included at a neutral 0.5.
    static func buildPool(tracks: [LibraryTrack], features: [String: AudioFeatures]) -> [ScoredTrack] {
        let analyzed = tracks.compactMap { track in
            features[track.featureKey].map {
                ScoredTrack(track: track, vibe: vibe(for: $0), tempo: $0.tempo)
            }
        }
        if analyzed.count >= 10 || analyzed.count == tracks.count {
            return analyzed
        }
        return tracks.map { track in
            let f = features[track.featureKey]
            return ScoredTrack(track: track, vibe: f.map(vibe(for:)) ?? 0.5, tempo: f?.tempo)
        }
    }

    /// Picks the next track for the target tempo: nearest matches win, with a
    /// little randomness among the top 5 so repeats of the same slider value
    /// don't loop one song.
    static func pickNext(target: Double, pool: [ScoredTrack], recentlyPlayed: [String]) -> ScoredTrack? {
        guard !pool.isEmpty else { return nil }

        let recent = Set(recentlyPlayed)
        var candidates = pool.filter { !recent.contains($0.track.id) }
        if candidates.isEmpty { candidates = pool }

        let top = candidates
            .sorted { abs($0.vibe - target) < abs($1.vibe - target) }
            .prefix(5)
        let weights = top.map { 1.0 / (abs($0.vibe - target) + 0.02) }

        var roll = Double.random(in: 0..<weights.reduce(0, +))
        for (candidate, weight) in zip(top, weights) {
            roll -= weight
            if roll <= 0 { return candidate }
        }
        return top.last
    }

    /// How many recently-played IDs to keep, scaled to pool size.
    static func recencyLimit(poolSize: Int) -> Int {
        min(25, max(1, poolSize / 3))
    }
}
