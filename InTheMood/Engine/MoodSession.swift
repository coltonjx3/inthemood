import Foundation

/// Coordinates the vibe slider, the scored track pool, and playback:
/// slider release → pick best-matching track → play it immediately.
@MainActor
@Observable
final class MoodSession {
    var sliderValue: Double = 0.5

    private(set) var pool: [ScoredTrack] = []
    private(set) var analyzedCount = 0
    private(set) var totalCount = 0
    private(set) var isPreparing = false
    var prepareError: String?

    private var recentlyPlayed: [String] = []
    private let services: ServiceSession

    init(services: ServiceSession) {
        self.services = services
        services.onTrackEnded = { [weak self] in
            Task { await self?.playNext() }
        }
    }

    /// Fetches/caches audio features for the tracks and builds the scored pool.
    func prepare(tracks: [LibraryTrack]) async {
        isPreparing = true
        prepareError = nil
        defer { isPreparing = false }

        totalCount = tracks.count
        do {
            let features = try await services.features(for: tracks)
            analyzedCount = features.count
            pool = VibeEngine.buildPool(tracks: tracks, features: features)
            recentlyPlayed = []
        } catch {
            prepareError = "Couldn't analyze tracks: \(error.localizedDescription)"
            pool = tracks.map { ScoredTrack(track: $0, vibe: 0.5) }
        }
    }

    /// Picks and immediately plays the next track for the current slider value.
    func playNext() async {
        guard let pick = VibeEngine.pickNext(target: sliderValue, pool: pool,
                                             recentlyPlayed: recentlyPlayed) else { return }
        recentlyPlayed.append(pick.track.id)
        let limit = VibeEngine.recencyLimit(poolSize: pool.count)
        if recentlyPlayed.count > limit {
            recentlyPlayed.removeFirst(recentlyPlayed.count - limit)
        }
        await services.play(track: pick.track)
    }

    func reset() {
        pool = []
        recentlyPlayed = []
        analyzedCount = 0
        totalCount = 0
    }
}
