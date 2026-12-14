import Foundation

/// Central configuration. The only file you need to edit to get running:
/// paste your Spotify Client ID below (see README.md for dashboard setup).
enum AppConfig {
    static let clientID = "1d3d5ea00a28449698a2ab0ea00f962d"

    /// Must match the Redirect URI configured in the Spotify Developer Dashboard exactly.
    static let redirectURI = "in-the-mood://callback"
    static let callbackScheme = "in-the-mood"

    static let scopes = [
        "playlist-read-private",
        "playlist-read-collaborative",
        "user-library-read",
        "user-read-playback-state",
        "user-modify-playback-state",
        "user-read-currently-playing",
    ]

    static let accountsBaseURL = URL(string: "https://accounts.spotify.com")!
    static let apiBaseURL = URL(string: "https://api.spotify.com/v1")!
    static let reccoBeatsBaseURL = URL(string: "https://api.reccobeats.com/v1")!

    /// Tempo slider: bottom of the slider = lower bound, top = upper bound.
    /// Tracks are matched on tempo alone (energy is still fetched and cached).
    static let tempoRange: ClosedRange<Double> = 60...180

    /// Max tracks loaded per source, to keep memory and fetch time sane.
    /// Features are cached on disk, so only the first load pays the cost.
    static let maxTracks = 4000

    static var isClientIDConfigured: Bool { !clientID.hasPrefix("PASTE_") }
}
