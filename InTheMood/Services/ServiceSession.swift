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

    private(set) var service: MusicService? {
        didSet {
            UserDefaults.standard.set(service?.rawValue, forKey: Self.serviceDefaultsKey)
        }
    }

    /// Progress line for first-time Apple Music analysis ("Matching tracks… 12/500").
    private(set) var analysisStatus: String?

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
    /// service-appropriate pipeline.
    func features(for tracks: [LibraryTrack]) async throws -> [String: AudioFeatures] {
        let keys = tracks.map(\.featureKey)
        var (hits, unknown) = await FeatureCache.shared.lookup(keys)
        guard !unknown.isEmpty else { return hits }

        let unknownKeys = Set(unknown)
        let missTracks = tracks.filter { unknownKeys.contains($0.featureKey) }

        let entries: [String: AudioFeatures?]
        switch service {
        case .spotify:
            let fetched = try await ReccoBeatsAPI.featuresBySpotifyID(missTracks.map(\.id))
            entries = Dictionary(uniqueKeysWithValues: missTracks.map { ($0.featureKey, fetched[$0.id]) })
        case .appleMusic:
            analysisStatus = "Matching tracks… 0/\(missTracks.count)"
            defer { analysisStatus = nil }
            entries = try await AppleMusicFeatureFetcher.fetch(tracks: missTracks) { done, total in
                self.analysisStatus = "Matching tracks… \(done)/\(total)"
            }
        case nil:
            return hits
        }

        await FeatureCache.shared.store(entries)
        hits.merge(entries.compactMapValues { $0 }) { existing, _ in existing }
        return hits
    }
}
