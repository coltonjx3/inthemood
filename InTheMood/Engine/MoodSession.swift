import Foundation

/// Coordinates the tempo slider, the scored track pool, and playback:
/// slider release → pick best-matching track → play it immediately.
@MainActor
@Observable
final class MoodSession {
    var sliderValue: Double = 0.5

    private(set) var pool: [ScoredTrack] = [] {
        didSet {
            tempoByID = Dictionary(pool.compactMap { t in t.tempo.map { (t.id, $0) } },
                                   uniquingKeysWith: { a, _ in a })
            trackByID = Dictionary(pool.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            sortedVibes = pool.map(\.vibe).sorted()
            sortedCharacters = pool.compactMap(\.character).sorted()
            sortedMapIntensities = pool.compactMap { $0.features.map(VibeEngine.mapIntensity(for:)) }.sorted()
            if pool.count >= 5 { saveVibePoints() }
        }
    }
    @ObservationIgnored private var sortedMapIntensities: [Double] = []
    /// Every song's map point, saved so Adaptive is right straight after launch.
    @ObservationIgnored private lazy var savedPoints: [String: [Double]] = Self.loadVibePoints()
    @ObservationIgnored private var trackByID: [String: ScoredTrack] = [:]
    @ObservationIgnored private var sortedVibes: [Double] = []
    @ObservationIgnored private var sortedCharacters: [Double] = []
    @ObservationIgnored private var backfillTask: Task<Void, Never>?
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

    // MARK: - Vibe (for the Adaptive style)

    /// Where a slider value sits within your library, 0...1 (percentile of
    /// track intensities), so the scene map spreads over your own music.
    func intensityRank(_ v: Double) -> Double { Self.rank(v, in: sortedVibes) ?? v }

    /// The playing song's place on the vibe map: intensity rank and
    /// character rank (nil when its traits aren't known yet).
    func vibePoint(forTrackID id: String?) -> (intensity: Double, character: Double?)? {
        guard let id else { return nil }
        if let t = trackByID[id] { return point(for: t) }
        if let p = savedPoints[id] { return (p[0], p.count > 1 && p[1] >= 0 ? p[1] : nil) }
        if let p = adhocPoints[id] { return p }
        if !adhocPending.contains(id) {
            adhocPending.insert(id)
            Task { await placeOnDemand(id) }
        }
        return nil
    }

    /// Songs playing in Spotify that aren't in the loaded library (or the
    /// library couldn't load): fetch that one song's traits and rank it
    /// against every song whose traits are cached.
    @ObservationIgnored private var adhocPoints: [String: (intensity: Double, character: Double?)] = [:]
    @ObservationIgnored private var adhocPending: Set<String> = []
    @ObservationIgnored private var cachedIntensities: [Double] = []
    @ObservationIgnored private var cachedCharacters: [Double] = []

    private func placeOnDemand(_ id: String) async {
        if cachedIntensities.isEmpty {
            let all = await FeatureCache.shared.allFeatures()
            cachedIntensities = all.map(VibeEngine.mapIntensity(for:)).sorted()
            cachedCharacters = all.compactMap(VibeEngine.character(for:)).sorted()
        }
        let key = "sp:\(id)"
        var features = await FeatureCache.shared.lookup([key]).hits[key]
        if features == nil, let fetched = try? await ReccoBeatsAPI.featuresBySpotifyID([id]) {
            features = fetched[id]
            await FeatureCache.shared.store([key: features])
        }
        guard let f = features else {
            NSLog("%@", "VIBE on-demand: no traits for \(id)")
            return
        }
        let intensity = Self.rank(VibeEngine.mapIntensity(for: f), in: cachedIntensities) ?? VibeEngine.mapIntensity(for: f)
        let character = VibeEngine.character(for: f).flatMap { Self.rank($0, in: cachedCharacters) }
        adhocPoints[id] = (intensity, character)
        NSLog("%@", String(format: "VIBE on-demand %@ int %.2f char %.2f → %@", id, intensity, character ?? -1,
                           AdaptiveMap.nearestName((intensity, character ?? 0.5))))
    }

    private func point(for t: ScoredTrack) -> (intensity: Double, character: Double?) {
        let intensity = t.features.flatMap { Self.rank(VibeEngine.mapIntensity(for: $0), in: sortedMapIntensities) }
            ?? intensityRank(t.vibe)
        return (intensity, t.character.flatMap { Self.rank($0, in: sortedCharacters) })
    }

    private static var vibePointsURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "vibe-points.json")
    }

    private static func loadVibePoints() -> [String: [Double]] {
        guard let data = try? Data(contentsOf: vibePointsURL),
              let points = try? JSONDecoder().decode([String: [Double]].self, from: data) else { return [:] }
        return points
    }

    private func saveVibePoints() {
        var points: [String: [Double]] = [:]
        for t in pool where !t.id.hasPrefix("demo") {
            let p = point(for: t)
            points[t.id] = [p.intensity, p.character ?? -1]
        }
        guard !points.isEmpty else { return }
        savedPoints = points
        let url = Self.vibePointsURL
        Task.detached(priority: .utility) {
            if let data = try? JSONEncoder().encode(points) { try? data.write(to: url, options: .atomic) }
        }
    }

    private static func rank(_ x: Double, in sorted: [Double]) -> Double? {
        guard sorted.count >= 5 else { return nil }
        var lo = 0, hi = sorted.count
        while lo < hi { let m = (lo + hi) / 2; if sorted[m] < x { lo = m + 1 } else { hi = m } }
        return Double(lo) / Double(sorted.count)
    }

    /// Fetch the character traits (acousticness, valence, instrumentalness)
    /// for tracks cached before they were kept — the playing one first.
    func backfillCharacter() {
        guard backfillTask == nil else { return }
        backfillTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                let playing = self.nowPlaying?.id
                let need = self.pool.filter { $0.track.service == .spotify && ($0.features?.lacksCharacter ?? false) }
                guard !need.isEmpty else { break }
                let batch = (need.filter { $0.id == playing } + need.filter { $0.id != playing }).prefix(ReccoBeatsAPI.batchSize)
                guard let fetched = try? await ReccoBeatsAPI.featuresBySpotifyID(batch.map(\.id)) else { break }
                var entries: [String: AudioFeatures?] = [:]
                var updated = self.pool
                let index = Dictionary(updated.indices.map { (updated[$0].id, $0) }, uniquingKeysWith: { a, _ in a })
                for t in batch {
                    // Keep what we had if the service has nothing new; mark it so we stop asking.
                    var f = fetched[t.id] ?? t.features!
                    if f.lacksCharacter { f.valence = -1 }
                    entries[t.track.featureKey] = f
                    if let i = index[t.id] {
                        updated[i] = ScoredTrack(track: t.track, vibe: VibeEngine.vibe(for: f), tempo: f.tempo, features: f)
                    }
                }
                await FeatureCache.shared.store(entries)
                self.pool = updated
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            self?.backfillTask = nil
            #if DEBUG
            self?.logVibeReport()
            #endif
        }
    }

    #if DEBUG
    /// `-vibeReport`: log where a spread of library songs land on the Adaptive map.
    private func logVibeReport() {
        guard ProcessInfo.processInfo.arguments.contains("-vibeReport") else { return }
        let known = pool.filter { $0.character != nil }.sorted { $0.vibe < $1.vibe }
        guard !known.isEmpty else { NSLog("VIBE no character data"); return }
        var picks = stride(from: 0, to: known.count, by: max(1, known.count / 14)).map { known[$0] }
        picks += pool.filter { $0.track.name.localizedCaseInsensitiveContains("good days") }
        for t in picks {
            guard let p = vibePoint(forTrackID: t.id) else { continue }
            let scene = AdaptiveMap.nearestName((p.intensity, p.character ?? 0.5))
            let f = t.features
            NSLog("%@", String(format: "VIBE %@ — %@ | int %.2f char %.2f | energy %.2f valence %.2f acoustic %.2f tempo %.0f → %@",
                               t.track.name, t.track.artist, p.intensity, p.character ?? -1,
                               f?.energy ?? -1, f?.valence ?? -1, f?.acousticness ?? -1, f?.tempo ?? 0,
                               scene))
        }
        NSLog("VIBE %d of %d tracks have character data", known.count, pool.count)
    }
    #endif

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
            backfillTask?.cancel(); backfillTask = nil
            backfillCharacter()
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
        // Made-up character (acousticness, valence, energy) so Adaptive shows variety.
        let traits: [(Double, Double, Double)] = [(0.8, 0.5, 0.2), (0.9, 0.6, 0.3), (0.2, 0.3, 0.35),
                                                  (0.6, 0.8, 0.5), (0.1, 0.4, 0.6), (0.2, 0.7, 0.65),
                                                  (0.05, 0.3, 0.8), (0.3, 0.8, 0.85), (0.02, 0.2, 0.95)]
        pool = names.enumerated().map { i, n in
            let track = LibraryTrack(service: .spotify, id: "demo\(i)", uri: nil, isrc: nil,
                                     durationMs: nil, name: n.0, artist: n.1, artworkURL: nil)
            let t = traits[i]
            let f = AudioFeatures(tempo: n.2, energy: t.2, acousticness: t.0, valence: t.1)
            return ScoredTrack(track: track, vibe: VibeEngine.sliderValue(forBPM: n.2), tempo: n.2, features: f)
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
