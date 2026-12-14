import Foundation

/// Coordinates the tempo slider, the scored track pool, and playback:
/// slider release → pick best-matching track → play it immediately.
@MainActor
@Observable
final class MoodSession {
    var sliderValue: Double = 0.5

    private(set) var pool: [ScoredTrack] = [] {
        didSet { tempoByID = Dictionary(pool.compactMap { t in t.tempo.map { (t.id, $0) } },
                                        uniquingKeysWith: { a, _ in a }) }
    }
    private(set) var analyzedCount = 0
    private(set) var totalCount = 0
    private(set) var isPreparing = false
    var prepareError: String?

    /// Bumped each time a new track is started — drives the "drop" animation.
    private(set) var dropCount = 0

    private var tempoByID: [String: Double] = [:]
    private var recentlyPlayed: [String] = []
    private let services: ServiceSession

    #if DEBUG
    /// Fake now-playing for the `-demoPlayer` launch argument (screenshots only).
    var demoNowPlaying: NowPlayingInfo?
    #endif

    init(services: ServiceSession) {
        self.services = services
        services.onTrackEnded = { [weak self] in
            Task { await self?.playNext() }
        }
    }

    var targetBPM: Int { Int(VibeEngine.bpm(forSlider: sliderValue).rounded()) }

    func tempo(forTrackID id: String?) -> Int? {
        id.flatMap { tempoByID[$0] }.map { Int($0.rounded()) }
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
            pool = tracks.map { ScoredTrack(track: $0, vibe: 0.5, tempo: nil) }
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
        #if DEBUG
        if demoNowPlaying != nil {
            demoNowPlaying = NowPlayingInfo(id: pick.track.id, name: pick.track.name,
                                            artist: pick.track.artist, artworkURL: nil)
            dropCount += 1
            return
        }
        #endif
        await services.play(track: pick.track)
        dropCount += 1
    }

    func reset() {
        pool = []
        recentlyPlayed = []
        analyzedCount = 0
        totalCount = 0
    }

    #if DEBUG
    /// Fills the pool with fake tracks so the player can be shown without signing in.
    func loadDemo(sliderValue value: Double) {
        let names = [("Low Tide", "Mara Vey", 68.0), ("Slow Orbit", "Kite Club", 84.0),
                     ("Velvet Hours", "Juno Park", 98.0), ("City Lights", "The Overpass", 118.0),
                     ("Neon Rush", "VOLT", 138.0), ("Red Line", "Hyperdrive", 158.0),
                     ("Overclock", "BPMX", 176.0)]
        pool = names.enumerated().map { i, n in
            let track = LibraryTrack(service: .spotify, id: "demo\(i)", uri: nil, isrc: nil,
                                     durationMs: nil, name: n.0, artist: n.1, artworkURL: nil)
            return ScoredTrack(track: track, vibe: VibeEngine.sliderValue(forBPM: n.2), tempo: n.2)
        }
        totalCount = pool.count
        analyzedCount = pool.count
        sliderValue = value
        let pick = pool.min { abs($0.vibe - value) < abs($1.vibe - value) }!
        demoNowPlaying = NowPlayingInfo(id: pick.id, name: pick.track.name,
                                        artist: pick.track.artist, artworkURL: nil)
    }
    #endif
}
