import Foundation

struct ScoredTrack: Identifiable, Hashable {
    let track: LibraryTrack
    /// Intensity in 0...1 (0 = chillest) that the slider is matched against.
    let vibe: Double
    /// Raw BPM, when known.
    let tempo: Double?
    /// The track's audio features, when known.
    var features: AudioFeatures? = nil

    /// Warm/organic (1) vs electric/dark (0); nil when the traits are unknown.
    var character: Double? { features.flatMap(VibeEngine.character(for:)) }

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

    /// Intensity for the Adaptive look only (not for picking songs): energy
    /// weighs more than tempo, so a slow but hard song doesn't read as chill.
    static func mapIntensity(for f: AudioFeatures) -> Double {
        var parts: [(Double, Double)] = [(sliderValue(forBPM: f.tempo), 0.3), (clamp(f.energy), 0.5)]
        if let db = f.loudness { parts.append((clamp((db + 30) / 30), 0.1)) }
        if let d = f.danceability { parts.append((clamp(d), 0.1)) }
        let total = parts.reduce(0) { $0 + $1.1 }
        return parts.reduce(0) { $0 + $1.0 * $1.1 } / total
    }

    /// Character in 0...1: 1 = warm, organic, acoustic (Fireflies, Harp),
    /// 0 = electric, dark, driving (Dot Grid, Tunnel). Built from acousticness,
    /// valence and instrumentalness, tempered by energy. nil if those traits
    /// aren't known for the track.
    static func character(for f: AudioFeatures) -> Double? {
        let known = f.valence.flatMap { $0 >= 0 ? $0 : nil }   // -1 = looked up, none
        guard f.acousticness != nil || known != nil else { return nil }
        let acoustic = f.acousticness ?? 0.3
        let valence = known ?? 0.5
        let instrumental = f.instrumentalness ?? 0
        let calm = 1 - clamp(f.energy)
        return clamp(0.4 * acoustic + 0.25 * valence + 0.1 * instrumental + 0.35 * calm - 0.05)
    }

    /// Tracks without features are excluded — unless that leaves too small a
    /// pool, in which case they're included at a neutral 0.5.
    static func buildPool(tracks: [LibraryTrack], features: [String: AudioFeatures]) -> [ScoredTrack] {
        let analyzed = tracks.compactMap { track in
            features[track.featureKey].map {
                ScoredTrack(track: track, vibe: vibe(for: $0), tempo: $0.tempo, features: $0)
            }
        }
        if analyzed.count >= 10 || analyzed.count == tracks.count {
            return analyzed
        }
        return tracks.map { track in
            let f = features[track.featureKey]
            return ScoredTrack(track: track, vibe: f.map(vibe(for:)) ?? 0.5, tempo: f?.tempo, features: f)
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
