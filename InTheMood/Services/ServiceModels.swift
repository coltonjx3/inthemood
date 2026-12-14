import Foundation

enum MusicService: String, Codable {
    case spotify
    case appleMusic

    var displayName: String {
        switch self {
        case .spotify: "Spotify"
        case .appleMusic: "Apple Music"
        }
    }

    var cachePrefix: String {
        switch self {
        case .spotify: "sp"
        case .appleMusic: "am"
        }
    }
}

/// A source of tracks within the active service. Cases and associated values
/// match the old LibraryStore.Source exactly, so persisted JSON decodes unchanged.
enum LibrarySource: Codable, Equatable, Hashable {
    case likedSongs
    case everything
    case playlist(id: String, name: String)

    var title: String {
        switch self {
        case .likedSongs: "Liked Songs"
        case .everything: "Everything"
        case .playlist(_, let name): name
        }
    }
}

/// Service-agnostic playlist row.
struct PlaylistInfo: Identifiable, Hashable {
    let id: String
    let name: String
    let artworkURL: URL?
    let trackCount: Int?
}

/// Service-agnostic now-playing state.
struct NowPlayingInfo: Equatable {
    var id: String?
    var name: String
    var artist: String
    var artworkURL: URL?
}

/// App-level track model, playable by exactly one service.
struct LibraryTrack: Identifiable, Hashable, Codable {
    let service: MusicService
    let id: String        // Spotify track ID or MusicItemID.rawValue
    let uri: String?      // Spotify only
    let isrc: String?     // Apple Music only — used for feature matching
    let durationMs: Int?  // Apple Music only — fallback feature matching
    let name: String
    let artist: String
    let artworkURL: URL?

    /// Namespaced key for FeatureCache ("sp:<id>" / "am:<id>").
    var featureKey: String { "\(service.cachePrefix):\(id)" }
}
