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
    /// Distance along one axis (ranks 0...1). Near the ends the target
    /// becomes a band: "maxed out" means anywhere in your top 9%.
    static func axisDistance(_ r: Double, target: Double) -> Double {
        if target >= 0.92 { return max(0, 0.91 - r) }
        if target <= 0.08 { return max(0, r - 0.09) }
        return abs(r - target)
    }

    /// The shared shuffle: from songs not played recently, take a band of
    /// close matches (the nearest 30, or everything within 0.05, whichever is
    /// more) and pick at random, leaning mildly toward closer ones. Avoids
    /// the same artist back to back when there's a choice.
    static func shufflePick(_ pool: [ScoredTrack], distance: (ScoredTrack) -> Double?,
                            played: [String], avoidArtist: String?) -> ScoredTrack? {
        let recent = Set(played)
        var candidates = pool.filter { !recent.contains($0.track.id) }
        if candidates.count < 10 {
            // Nearly everything has played: forget the oldest half and go again.
            let keep = Set(played.suffix(played.count / 2))
            candidates = pool.filter { !keep.contains($0.track.id) }
        }
        if candidates.isEmpty { candidates = pool }
        var scored = candidates.compactMap { t in distance(t).map { (t, $0) } }.sorted { $0.1 < $1.1 }
        guard !scored.isEmpty else { return nil }
        if let avoidArtist, scored.prefix(30).contains(where: { $0.0.track.artist != avoidArtist }) {
            scored.removeAll { $0.0.track.artist == avoidArtist }
        }
        let n = max(30, scored.prefix { $0.1 <= 0.05 }.count)
        let band = scored.prefix(n)
        let weights = band.map { 1.0 / ($0.1 + 0.04) }
        var roll = Double.random(in: 0..<weights.reduce(0, +))
        for (candidate, weight) in zip(band, weights) {
            roll -= weight
            if roll <= 0 { return candidate.0 }
        }
        return band.last?.0
    }

    /// Dark (0) ↔ bright (1), for the Dot Grid's sideways axis: mostly how
    /// positive the song sounds, a little how danceable. Nil without valence.
    static func brightness(for f: AudioFeatures) -> Double? {
        guard let valence = f.valence, valence >= 0 else { return nil }
        return 0.75 * clamp(valence) + 0.25 * clamp(f.danceability ?? valence)
    }

    /// How many recently-played IDs to keep, scaled to pool size.
    /// How many played songs to keep out of the shuffle: most of the pool.
    static func recencyLimit(poolSize: Int) -> Int {
        max(1, min(300, poolSize * 2 / 3))
    }
}
