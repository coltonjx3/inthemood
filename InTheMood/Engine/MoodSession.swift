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
            sortedBrightness = pool.compactMap { $0.features.flatMap(VibeEngine.brightness(for:)) }.sorted()
            gridDensity = nil
            sortedMapIntensities = pool.compactMap { $0.features.map(VibeEngine.mapIntensity(for:)) }.sorted()
            if pool.count >= 5 { saveVibePoints() }
        }
    }
    @ObservationIgnored private var sortedMapIntensities: [Double] = []
    @ObservationIgnored private var sortedBrightness: [Double] = []
    @ObservationIgnored private var gridDensity: (cols: Int, rows: Int, cells: [Double])?

    // MARK: - Dot Grid pad (intensity × dark/bright)

    /// The pad's sideways target, 0 dark … 1 bright (rank in your library).
    @ObservationIgnored var brightnessTarget = 0.5
    /// The pad's intensity (0 = bottom row, 1 = top row), set directly by the
    /// finger so the whole height is reachable even when many songs tie.
    @ObservationIgnored var padIntensity: Double?
    var padIntensityTarget: Double { padIntensity ?? padDrop?.0 ?? intensityRank(sliderValue) }

    /// A song's spot on the pad: (intensity rank, brightness rank).
    func padPoint(for t: ScoredTrack) -> (Double, Double)? {
        guard let b = t.features.flatMap(VibeEngine.brightness(for:)),
              let rb = Self.rank(b, in: sortedBrightness) else { return nil }
        return (intensityRank(t.vibe), rb)
    }

    func padPoint(forTrackID id: String?) -> (Double, Double)? {
        guard let id, let t = trackByID[id] else { return nil }
        return padPoint(for: t)
    }

    /// How much of your library sits under each dot (0...1), for a grid of
    /// cols × rows with row 0 at the top (most intense).
    func padDensity(cols: Int, rows: Int) -> [Double] {
        if let d = gridDensity, d.cols == cols, d.rows == rows { return d.cells }
        var cells = [Double](repeating: 0, count: cols * rows)
        for t in pool {
            guard let p = padPoint(for: t) else { continue }
            let c = min(cols - 1, Int(p.1 * Double(cols))), r = min(rows - 1, Int((1 - p.0) * Double(rows)))
            cells[r * cols + c] += 1
        }
        let top = max(cells.max() ?? 1, 1)
        cells = cells.map { min(1, sqrt($0 / top)) }
        gridDensity = (cols, rows, cells)
        return cells
    }

    /// Where you let go on the Dot Grid; it stays put (and later songs come
    /// from there) until you steer again, pick another way, or play
    /// something else in Spotify.
    @ObservationIgnored private(set) var padDrop: (Double, Double)? = {
        guard let a = UserDefaults.standard.array(forKey: "padDrop") as? [Double], a.count == 2 else { return nil }
        return (a[0], a[1])
    }() {
        didSet {
            if let d = padDrop { UserDefaults.standard.set([d.0, d.1], forKey: "padDrop") }
            else { UserDefaults.standard.removeObject(forKey: "padDrop") }
        }
    }
    /// The song this app last started.
    @ObservationIgnored private(set) var lastPickedID: String? = UserDefaults.standard.string(forKey: "lastPickedID") {
        didSet { UserDefaults.standard.set(lastPickedID, forKey: "lastPickedID") }
    }

    func forgetPadDrop() { padDrop = nil; padIntensity = nil }

    /// Release on the Dot Grid: play the song nearest the pad target.
    func playNextOnPad() async {
        padDrop = (padIntensityTarget, brightnessTarget)
        let ti = padIntensityTarget, tb = brightnessTarget
        guard let pick = VibeEngine.shufflePick(pool, distance: { t in
            self.padPoint(for: t).map { hypot(VibeEngine.axisDistance($0.0, target: ti),
                                              VibeEngine.axisDistance($0.1, target: tb)) }
        }, played: playedHistory, avoidArtist: nowPlaying?.artist) else {
            await playNext(); return
        }
        #if DEBUG
        if let p = padPoint(for: pick) {
            NSLog("%@", String(format: "PAD target int %.2f bright %.2f → %@ — %@ (int %.2f bright %.2f, valence %.2f dance %.2f)",
                               ti, brightnessTarget, pick.track.name, pick.track.artist, p.0, p.1,
                               pick.features?.valence ?? -1, pick.features?.danceability ?? -1))
        }
        #endif
        await play(pick)
    }
    /// Every song's map point, saved so Adaptive is right straight after launch.
    @ObservationIgnored private lazy var savedPoints: [String: [Double]] = Self.loadVibePoints()
    @ObservationIgnored private var trackByID: [String: ScoredTrack] = [:]
    @ObservationIgnored private var sortedVibes: [Double] = []
    @ObservationIgnored private var sortedCharacters: [Double] = []
    @ObservationIgnored private var backfillTask: Task<Void, Never>?
    private(set) var analyzedCount = 0
    private(set) var totalCount = 0
    private(set) var isPreparing = false
    @ObservationIgnored private var prepareGeneration = 0
    @ObservationIgnored private var prepareTask: Task<Void, Never>?
    @ObservationIgnored private var preparingTracks: [LibraryTrack] = []
    var prepareError: String?

    /// Bumped each time a new track is started — drives the "drop" animation.
    private(set) var dropCount = 0

    private var tempoByID: [String: Double] = [:]
    private var recentlyPlayed: [String] = UserDefaults.standard.stringArray(forKey: "playedHistory") ?? [] {
        didSet { UserDefaults.standard.set(recentlyPlayed, forKey: "playedHistory") }
    }
    private let services: ServiceSession

    #if DEBUG
    /// Fake now-playing for the `-demoPlayer` launch argument (screenshots only).
    var demoNowPlaying: NowPlayingInfo?
    #endif

    init(services: ServiceSession) {
        self.services = services
        services.onTrackEnded = { [weak self] in
            // Keep going from the same spot: the pad's, if that's where it came from.
            Task { if self?.padDrop != nil { await self?.playNextOnPad() } else { await self?.playNext() } }
        }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-pickTest") { Task { await offlinePickTest() } }
        #endif
    }

    #if DEBUG
    /// `-pickTest` without signing in: read the saved library and cached
    /// traits straight from disk, then run the pick test.
    private func offlinePickTest() async {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        var tracks: [LibraryTrack] = []
        for f in files where f.lastPathComponent.hasPrefix("library-") {
            if let data = try? Data(contentsOf: f), let t = try? JSONDecoder().decode([LibraryTrack].self, from: data) {
                tracks += t
            }
        }
        let hits = await FeatureCache.shared.lookup(tracks.map(\.featureKey)).hits
        pool = VibeEngine.buildPool(tracks: tracks, features: hits)
        NSLog("%@", "PICKTEST offline pool \(pool.count) of \(tracks.count) saved tracks")
        logPickTest()
    }
    #endif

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

    /// The slider value at a given intensity rank (the inverse of `intensityRank`).
    func sliderValue(atRank r: Double) -> Double {
        guard sortedVibes.count >= 5 else { return r }
        return sortedVibes[min(sortedVibes.count - 1, max(0, Int(r * Double(sortedVibes.count))))]
    }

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
        // 0 for the lowest, 1 for the highest; ties share the middle of their run.
        func bound(_ upper: Bool) -> Int {
            var lo = 0, hi = sorted.count
            while lo < hi { let m = (lo + hi) / 2; if upper ? sorted[m] <= x : sorted[m] < x { lo = m + 1 } else { hi = m } }
            return lo
        }
        let a = bound(false), b = max(a, bound(true) - 1)
        return min(1, max(0, Double(a + b) / 2 / Double(sorted.count - 1)))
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
            self?.logPickTest()
            #endif
        }
    }

    #if DEBUG
    /// `-pickTest`: simulate picks against the real library without playing
    /// anything — 15 one-axis picks at min, middle and max, and four pad picks
    /// for each of eight directions.
    private func logPickTest() {
        guard ProcessInfo.processInfo.arguments.contains("-pickTest") else { return }
        func run(_ label: String, _ n: Int, _ pick: ([String], String?) -> ScoredTrack?, _ show: (ScoredTrack) -> String) {
            var played: [String] = [], lastArtist: String?, names: [String] = [], repeats = 0
            for _ in 0..<n {
                guard let t = pick(played, lastArtist) else { break }
                if played.last == t.id { repeats += 1 }
                played.append(t.id); lastArtist = t.track.artist
                names.append(show(t))
            }
            NSLog("%@", "PICKTEST \(label): \(Set(names).count) distinct of \(names.count), back-to-back repeats \(repeats)")
            for n in names { NSLog("%@", "PICKTEST   \(n)") }
        }
        for target in [1.0, 0.0, 0.5] {
            run(String(format: "slider rank %.1f", target), 15, { played, artist in
                VibeEngine.shufflePick(pool, distance: { VibeEngine.axisDistance(self.intensityRank($0.vibe), target: target) },
                                       played: played, avoidArtist: artist)
            }, { String(format: "%@ — %@ (int %.2f)", $0.track.name, $0.track.artist, self.intensityRank($0.vibe)) })
        }
        let dirs: [(String, Double, Double)] = [("up", 1, 0.5), ("down", 0, 0.5), ("left", 0.5, 0), ("right", 0.5, 1),
                                                 ("up-left", 1, 0), ("up-right", 1, 1), ("down-left", 0, 0), ("down-right", 0, 1)]
        for (name, ti, tb) in dirs {
            run("pad \(name) (\(padWord(ti, tb)))", 4, { played, artist in
                VibeEngine.shufflePick(pool, distance: { t in
                    self.padPoint(for: t).map { hypot(VibeEngine.axisDistance($0.0, target: ti),
                                                      VibeEngine.axisDistance($0.1, target: tb)) }
                }, played: played, avoidArtist: artist)
            }, { t in
                let p = self.padPoint(for: t) ?? (-1, -1)
                return String(format: "%@ — %@ (int %.2f bright %.2f, valence %.2f)", t.track.name, t.track.artist,
                              p.0, p.1, t.features?.valence ?? -1)
            })
        }
    }

    private func padWord(_ i: Double, _ b: Double) -> String { DesignStyles.padWord((i, b)) }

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
    /// song's real beat grid when there is one (from the service, or worked
    /// out from a preview by BeatSync), else its tempo and playback position —
    /// in that case the first beat is assumed at 0:00.
    /// nil when no song with a known tempo is playing.
    func beatPosition(at date: Date) -> Double? {
        #if DEBUG
        if demoNowPlaying != nil {
            guard let bpm = tempo(forTrackID: demoNowPlaying?.id) else { return nil }
            let seconds = demoAnchor.seconds + (demoIsPlaying ? date.timeIntervalSince(demoAnchor.at) : 0)
            return seconds * Double(bpm) / 60
        }
        #endif
        guard let position = services.playbackPosition(at: date) else { return nil }
        let seconds = position + services.beatSync.offsetMs / 1000
        if let beats = services.beatTimes, beats.count > 1 {
            return Self.beatIndex(seconds, in: beats)
        }
        if let grid = services.beatGrid {
            return grid.beatPosition(at: seconds)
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
    /// The pool fills in as features arrive, so songs can play before the
    /// whole library is read.
    /// Runs on its own task so `stopPreparing()` can cancel it from anywhere.
    func prepare(tracks: [LibraryTrack]) async {
        prepareGeneration += 1
        let generation = prepareGeneration
        prepareTask?.cancel()
        preparingTracks = tracks
        isPreparing = true
        let work = Task { await runPrepare(tracks: tracks, generation: generation) }
        prepareTask = work
        await work.value
    }

    /// Stops reading the library. Songs already read stay playable (and
    /// saved, so the next read carries on from here).
    func stopPreparing() {
        guard isPreparing else { return }
        prepareGeneration += 1
        prepareTask?.cancel(); prepareTask = nil
        isPreparing = false
        let tracks = preparingTracks
        guard pool.isEmpty, !tracks.isEmpty else { return }
        // Not enough for a pool yet: use whatever got read.
        let generation = prepareGeneration
        Task {
            let hits = await FeatureCache.shared.lookup(tracks.map(\.featureKey)).hits
            guard generation == prepareGeneration, pool.isEmpty, !hits.isEmpty else { return }
            analyzedCount = hits.count
            pool = VibeEngine.buildPool(tracks: tracks, features: hits)
        }
    }

    private func runPrepare(tracks: [LibraryTrack], generation: Int) async {
        prepareError = nil
        defer { if generation == prepareGeneration { isPreparing = false } }

        totalCount = tracks.count
        var lastBuild = Date.distantPast
        do {
            let features = try await services.features(for: tracks) { [weak self] soFar in
                // Rebuild the pool now and then while the rest is still loading.
                guard let self, generation == self.prepareGeneration,
                      soFar.count >= Self.playableCount,
                      Date().timeIntervalSince(lastBuild) > 3 || self.pool.isEmpty else { return }
                lastBuild = Date()
                self.analyzedCount = soFar.count
                self.pool = VibeEngine.buildPool(tracks: tracks, features: soFar)
            }
            guard generation == prepareGeneration else { return }
            analyzedCount = features.count
            pool = VibeEngine.buildPool(tracks: tracks, features: features)
            backfillTask?.cancel(); backfillTask = nil
            backfillCharacter()
        } catch {
            guard generation == prepareGeneration else { return }
            prepareError = "Couldn't analyze tracks: \(error.localizedDescription)"
            if pool.isEmpty {
                pool = tracks.map { ScoredTrack(track: $0, vibe: 0.5, tempo: nil) }
            }
        }
    }

    /// Songs with a known tempo needed before the player opens mid-analysis.
    static let playableCount = 40

    /// Starts `prepare` on its own (it keeps going after the caller's view
    /// goes away) and returns once there's enough to play, or it's done.
    func prepareUntilPlayable(tracks: [LibraryTrack]) async {
        pool = []
        isPreparing = true  // before the task runs, so the wait below sees it
        Task { await prepare(tracks: tracks) }
        while !Task.isCancelled, isPreparing, pool.isEmpty {
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
    }

    /// Picks and immediately plays the next track for the current slider value.
    func playNext() async {
        padDrop = nil; padIntensity = nil
        let target = intensityRank(sliderValue)
        guard let pick = VibeEngine.shufflePick(pool, distance: { t in
            VibeEngine.axisDistance(self.intensityRank(t.vibe), target: target)
        }, played: playedHistory, avoidArtist: nowPlaying?.artist) else { return }
        #if DEBUG
        NSLog("%@", String(format: "PICK target %.2f → %@ — %@ (%.2f)", target, pick.track.name, pick.track.artist,
                           intensityRank(pick.vibe)))
        #endif
        await play(pick)
    }

    /// Songs played (and the one playing), oldest first; kept across launches.
    private var playedHistory: [String] {
        var h = recentlyPlayed
        if let id = nowPlaying?.id, h.last != id { h.append(id) }
        return h
    }

    private func play(_ pick: ScoredTrack) async {
        lastPickedID = pick.track.id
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
        // Start finding this song's real beats while it starts playing.
        services.beatSync.prepare(pick.track, hintBPM: pick.tempo)
        await services.play(track: pick.track)
        dropCount += 1
    }

    func reset() {
        stopPreparing()
        prepareGeneration += 1  // and don't fill the pool back in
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
