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

    /// Now playing, including the Debug demo song.
    var nowPlaying: NowPlayingInfo? {
        #if DEBUG
        if let demo = demoNowPlaying { return demo }
        #endif
        return services.nowPlaying
    }

    var isPlaying: Bool {
        #if DEBUG
        if demoNowPlaying != nil { return demoIsPlaying }
        #endif
        return services.isPlaying
    }

    func togglePlayPause() async {
        #if DEBUG
        if demoNowPlaying != nil {
            let now = Date()
            demoAnchor = (demoAnchor.seconds + (demoIsPlaying ? now.timeIntervalSince(demoAnchor.at) : 0), now)
            demoIsPlaying.toggle()
            return
        }
        #endif
        await services.togglePlayPause()
    }

    /// How far into the playing song we are, in beats (fractional). Uses the
    /// song's real beat grid when the service has one, else its tempo and
    /// playback position — in that case the first beat is assumed at 0:00.
    /// nil when no song with a known tempo is playing.
    func beatPosition(at date: Date) -> Double? {
        #if DEBUG
        if demoNowPlaying != nil {
            guard let bpm = tempo(forTrackID: demoNowPlaying?.id) else { return nil }
            let seconds = demoAnchor.seconds + (demoIsPlaying ? date.timeIntervalSince(demoAnchor.at) : 0)
            return seconds * Double(bpm) / 60
        }
        #endif
        guard let seconds = services.playbackPosition(at: date) else { return nil }
        if let beats = services.beatTimes, beats.count > 1 {
            return Self.beatIndex(seconds, in: beats)
        }
        guard let id = nowPlaying?.id, let bpm = tempoByID[id] else { return nil }
        return seconds * bpm / 60
    }

    /// Fractional beat number for a time, from a sorted list of beat starts.
    static func beatIndex(_ t: Double, in beats: [Double]) -> Double {
        if t <= beats[0] {
            let len = beats[1] - beats[0]
            return (t - beats[0]) / max(len, 0.2)
        }
        var lo = 0, hi = beats.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if beats[mid] <= t { lo = mid } else { hi = mid - 1 }
        }
        let len = lo + 1 < beats.count ? beats[lo + 1] - beats[lo] : beats[lo] - beats[lo - 1]
        return Double(lo) + (t - beats[lo]) / max(len, 0.2)
    }

    /// BPM to animate to: the playing song's real tempo when known.
    func beatBPM(isDragging: Bool) -> Double {
        if !isDragging, let bpm = tempo(forTrackID: nowPlaying?.id) { return Double(bpm) }
        return Double(targetBPM)
    }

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
            demoAnchor = (0, Date())
            demoIsPlaying = true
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
        let names = [("Low Tide", "Mara Vey", 68.0), ("Paper Lanterns", "Hollow Pine", 82.0),
                     ("Slow Orbit", "Juno Vale", 96.0), ("Sidewalk Gold", "Kiko Ray", 108.0),
                     ("City Lights", "The Overpass", 118.0), ("Neon Errand", "Kiko Ray", 132.0),
                     ("Second Wind", "Static Bloom", 146.0), ("Redline", "Volt Arcade", 160.0),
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
        demoIsPlaying = true
        demoAnchor = (0, Date())
    }

    /// Demo songs "start" when picked, so the pulse runs at their stated BPM.
    private var demoAnchor: (seconds: Double, at: Date) = (0, Date())

    /// Whether the demo "song" is playing (play/pause toggles it).
    var demoIsPlaying = true

    func endDemo() {
        demoNowPlaying = nil
        reset()
    }
    #endif
}
