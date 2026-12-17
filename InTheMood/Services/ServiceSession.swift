import Foundation

/// Facade over the two music-service stacks. Exactly one service is active at
/// a time; views and MoodSession talk only to this class. State is delegated
/// (never cached) so @Observable tracking flows through to the inner objects.
@MainActor
@Observable
final class ServiceSession {
    private static let serviceDefaultsKey = "selectedService"

    // Stacks — always constructed; ConnectView reaches in for service-specific errors.
    let spotifyAuth: SpotifyAuth
    let spotifyLibrary: LibraryStore
    let spotifyPlayback: PlaybackController
    let amAuth: AppleMusicAuth
    let amLibrary: AppleMusicLibrary
    let amPlayback: AppleMusicPlayback
    /// Works out real beat grids from song previews (see Beats/).
    let beatSync = BeatSync()

    private(set) var service: MusicService? {
        didSet {
            UserDefaults.standard.set(service?.rawValue, forKey: Self.serviceDefaultsKey)
        }
    }

    /// Progress line for first-time Apple Music analysis ("Matching tracks… 12/500").
    private(set) var analysisStatus: String?
    /// The same progress as numbers (songs read, songs in all), for BackgroundSync.
    @ObservationIgnored private(set) var analysisProgress: (done: Int, total: Int)?
    /// Called when a tempo read starts (true, songs to read) and when it ends
    /// (false, songs still unread — 0 when it ran to the end).
    @ObservationIgnored var onAnalysisRunning: ((Bool, Int) -> Void)?

    var onTrackEnded: (() -> Void)? {
        didSet {
            spotifyPlayback.onTrackEnded = onTrackEnded
            amPlayback.onTrackEnded = onTrackEnded
        }
    }

    init() {
        let auth = SpotifyAuth()
        let api = SpotifyAPI(auth: auth)
        spotifyAuth = auth
        spotifyLibrary = LibraryStore(api: api)
        spotifyPlayback = PlaybackController(api: api)
        amAuth = AppleMusicAuth()
        let amLib = AppleMusicLibrary()
        amLibrary = amLib
        amPlayback = AppleMusicPlayback(songProvider: { amLib.song(for: $0) })

        if let raw = UserDefaults.standard.string(forKey: Self.serviceDefaultsKey) {
            service = MusicService(rawValue: raw)
        } else if auth.isAuthorized {
            // Pre-Apple-Music installs: Spotify tokens exist but no service was persisted.
            service = .spotify
        }

        // Libraries saved before tracks carried a length and ISRC: ask Spotify.
        beatSync.spotifyLookup = { id in
            guard let track: Track = try? await api.get(SpotifyAPI.endpoint("tracks/\(id)")) else { return nil }
            return (track.externalIDs?.isrc, track.durationMs)
        }
    }

    // MARK: - Connect / disconnect

    var isConnected: Bool {
        switch service {
        case .spotify: spotifyAuth.isAuthorized
        case .appleMusic: amAuth.isAuthorized
        case nil: false
        }
    }

    func chooseSpotify() async {
        await spotifyAuth.connect()
        if spotifyAuth.isAuthorized { service = .spotify }
    }

    func chooseAppleMusic() async {
        if await amAuth.requestAccess() { service = .appleMusic }
    }

    func disconnect() {
        stopMonitoring()
        switch service {
        case .spotify:
            spotifyLibrary.source = nil
            spotifyAuth.disconnect()
        case .appleMusic:
            amLibrary.source = nil
        case nil:
            break
        }
        service = nil
    }

    // MARK: - Library

    var source: LibrarySource? {
        get {
            switch service {
            case .spotify: spotifyLibrary.source
            case .appleMusic: amLibrary.source
            case nil: nil
            }
        }
        set {
            switch service {
            case .spotify: spotifyLibrary.source = newValue
            case .appleMusic: amLibrary.source = newValue
            case nil: break
            }
        }
    }

    var playlists: [PlaylistInfo] {
        switch service {
        case .spotify:
            spotifyLibrary.playlists.map {
                PlaylistInfo(id: $0.id, name: $0.name, artworkURL: $0.artworkURL,
                             trackCount: $0.tracks?.total)
            }
        case .appleMusic: amLibrary.playlists
        case nil: noServicePlaylists
        }
    }

    #if DEBUG
    /// Screenshots (`-showSourcePicker`): playlists to list with no service connected.
    var demoPlaylists: [PlaylistInfo] = []
    private var noServicePlaylists: [PlaylistInfo] { demoPlaylists }
    #else
    private var noServicePlaylists: [PlaylistInfo] { [] }
    #endif

    var tracks: [LibraryTrack] {
        switch service {
        case .spotify: spotifyLibrary.tracks
        case .appleMusic: amLibrary.tracks
        case nil: []
        }
    }

    var isLoadingPlaylists: Bool {
        switch service {
        case .spotify: spotifyLibrary.isLoadingPlaylists
        case .appleMusic: amLibrary.isLoadingPlaylists
        case nil: false
        }
    }

    var loadStatus: String? {
        switch service {
        case .spotify: spotifyLibrary.loadStatus
        case .appleMusic: amLibrary.loadStatus
        case nil: nil
        }
    }

    var likedSongsTitle: String {
        service == .appleMusic ? "Library Songs" : "Liked Songs"
    }

    var likedSongsSubtitle: String {
        service == .appleMusic ? "All songs in your library" : "Your saved tracks"
    }

    func loadPlaylists() async throws {
        switch service {
        case .spotify: try await spotifyLibrary.loadPlaylists()
        case .appleMusic: try await amLibrary.loadPlaylists()
        case nil: break
        }
    }

    /// Spotify: show the library saved last time, straight away.
    func restoreSavedTracks(for source: LibrarySource) -> Bool {
        service == .spotify && spotifyLibrary.restoreSaved(for: source)
    }

    /// Spotify: reload quietly; true when the tracks changed.
    func refreshTracks(for source: LibrarySource) async -> Bool {
        service == .spotify ? await spotifyLibrary.refresh(for: source) : false
    }

    func loadTracks(for source: LibrarySource) async throws {
        switch service {
        case .spotify: try await spotifyLibrary.loadTracks(for: source)
        case .appleMusic: try await amLibrary.loadTracks(for: source)
        case nil: break
        }
    }

    // MARK: - Playback

    var nowPlaying: NowPlayingInfo? {
        switch service {
        case .spotify: spotifyPlayback.nowPlaying
        case .appleMusic: amPlayback.nowPlaying
        case nil: nil
        }
    }

    var isPlaying: Bool {
        switch service {
        case .spotify: spotifyPlayback.isPlaying
        case .appleMusic: amPlayback.isPlaying
        case nil: false
        }
    }

    /// Seconds into the playing song, for beat-locked visuals.
    func playbackPosition(at date: Date) -> Double? {
        switch service {
        case .spotify: spotifyPlayback.position(at: date)
        case .appleMusic: amPlayback.position(at: date)
        case nil: nil
        }
    }

    /// Real beat times for the playing song, when the service provides them.
    var beatTimes: [Double]? {
        service == .spotify ? spotifyPlayback.beatTimes : nil
    }

    /// Cache key of the playing song ("sp:<id>" / "am:<id>").
    var nowPlayingKey: String? {
        guard let service, let id = nowPlaying?.id else { return nil }
        return "\(service.cachePrefix):\(id)"
    }

    /// Beat grid worked out from a preview of the playing song, once ready.
    var beatGrid: BeatGrid? {
        nowPlayingKey.flatMap { beatSync.grid(for: $0) }
    }

    var statusMessage: String? {
        switch service {
        case .spotify: spotifyPlayback.statusMessage
        case .appleMusic: amPlayback.statusMessage
        case nil: nil
        }
    }

    /// Spotify only — which Connect device is playing.
    var deviceName: String? {
        service == .spotify ? spotifyPlayback.deviceName : nil
    }

    func play(track: LibraryTrack) async {
        switch track.service {
        case .spotify: await spotifyPlayback.play(track: track)
        case .appleMusic: await amPlayback.play(track: track)
        }
    }

    /// Back from Spotify (or the app became active): start the pick that was
    /// waiting for a Spotify device. Apple Music never waits.
    func resumePendingStart() async {
        if service == .spotify { await spotifyPlayback.resumePendingStart() }
    }

    /// `in-the-mood://callback` from the Spotify app after a one-tap start.
    func handleOpenURL(_ url: URL) {
        if service == .spotify { spotifyPlayback.handleOpenURL(url) }
    }

    func togglePlayPause() async {
        switch service {
        case .spotify: await spotifyPlayback.togglePlayPause()
        case .appleMusic: await amPlayback.togglePlayPause()
        case nil: break
        }
    }

    func startMonitoring() {
        switch service {
        case .spotify: spotifyPlayback.startPolling()
        case .appleMusic: amPlayback.startMonitoring()
        case nil: break
        }
    }

    func stopMonitoring() {
        spotifyPlayback.stopPolling()
        amPlayback.stopMonitoring()
    }

    // MARK: - Audio features

    /// Features keyed by featureKey, fetching and caching misses via the
    /// service-appropriate pipeline. Misses are fetched in rounds; each round
    /// is saved as it lands and `partial` gets everything known so far, so a
    /// player can start before the whole library is read.
    func features(for tracks: [LibraryTrack],
                  partial: (([String: AudioFeatures]) -> Void)? = nil) async throws -> [String: AudioFeatures] {
        let keys = tracks.map(\.featureKey)
        var (hits, unknown) = await FeatureCache.shared.lookup(keys)
        guard !unknown.isEmpty else { return hits }

        let unknownKeys = Set(unknown)
        let missTracks = tracks.filter { unknownKeys.contains($0.featureKey) }
        let cached = hits.count
        let total = tracks.count
        partial?(hits)

        func landed(_ entries: [String: AudioFeatures?]) async {
            await FeatureCache.shared.store(entries)
            hits.merge(entries.compactMapValues { $0 }) { existing, _ in existing }
            partial?(hits)
        }

        var finished = false
        defer {
            analysisStatus = nil
            analysisProgress = nil
            if service != nil { analysisRunning(false, finished ? 0 : missTracks.count) }
        }
        switch service {
        case .spotify:
            var done = 0
            reading(cached, total)
            analysisRunning(true, missTracks.count)
            let ids = missTracks.map(\.id)
            let keyByID = Dictionary(missTracks.map { ($0.id, $0.featureKey) }, uniquingKeysWith: { a, _ in a })
            try await ReccoBeatsAPI.forEachBatch(ids) { chunk, found in
                // IDs asked for but absent have no data: cache them as misses.
                done += chunk.count
                var entries: [String: AudioFeatures?] = [:]
                for id in chunk { if let key = keyByID[id] { entries[key] = .some(found[id]) } }
                await landed(entries)
                reading(cached + done, total)
            } fetch: { chunk in
                try await ReccoBeatsAPI.batchBySpotifyID(chunk)
            }
        case .appleMusic:
            reading(cached, total)
            analysisRunning(true, missTracks.count)
            try await AppleMusicFeatureFetcher.fetch(tracks: missTracks) { done, _ in
                self.reading(cached + done, total)
            } onRound: { entries in
                await landed(entries)
            }
        case nil:
            break
        }
        finished = true
        return hits
    }

    private func reading(_ done: Int, _ total: Int) {
        analysisProgress = (done, total)
        analysisStatus = "Reading tempos… \(done.formatted()) of \(total.formatted()) songs"
    }

    private func analysisRunning(_ running: Bool, _ songsLeft: Int) {
        onAnalysisRunning?(running, songsLeft)
    }
}
