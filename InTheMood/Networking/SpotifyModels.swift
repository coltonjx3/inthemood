import Foundation

struct Paging<Item: Decodable>: Decodable {
    let items: [Item]
    let next: String?
    let total: Int?
}

struct SpotifyImage: Decodable, Hashable {
    let url: String
}

struct PlaylistSimple: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
    let images: [SpotifyImage]?
    let tracks: TrackCount?

    struct TrackCount: Decodable, Hashable { let total: Int }

    var artworkURL: URL? { images?.first.flatMap { URL(string: $0.url) } }
}

struct SavedTrackItem: Decodable {
    let track: Track?
}

struct PlaylistTrackItem: Decodable {
    let track: Track?
    let isLocal: Bool?

    enum CodingKeys: String, CodingKey {
        case track
        case isLocal = "is_local"
    }
}

/// Raw Spotify track object; only the fields we use.
struct Track: Decodable, Hashable {
    let id: String?
    let name: String
    let uri: String?
    let artists: [Artist]?
    let album: Album?
    let isLocal: Bool?

    struct Artist: Decodable, Hashable { let name: String }
    struct Album: Decodable, Hashable { let images: [SpotifyImage]? }

    enum CodingKeys: String, CodingKey {
        case id, name, uri, artists, album
        case isLocal = "is_local"
    }

    var artistNames: String { artists?.map(\.name).joined(separator: ", ") ?? "" }
    var artworkURL: URL? { album?.images?.first.flatMap { URL(string: $0.url) } }
}

extension LibraryTrack {
    /// Maps a raw Spotify track, dropping local/unplayable entries.
    init?(_ track: Track?) {
        guard let track, track.isLocal != true,
              let id = track.id, let uri = track.uri else { return nil }
        self.init(service: .spotify, id: id, uri: uri, isrc: nil, durationMs: nil,
                  name: track.name, artist: track.artistNames, artworkURL: track.artworkURL)
    }
}

struct Device: Decodable {
    let id: String?
    let name: String
    let isActive: Bool
    let isRestricted: Bool?

    enum CodingKeys: String, CodingKey {
        case id, name
        case isActive = "is_active"
        case isRestricted = "is_restricted"
    }
}

struct DevicesResponse: Decodable {
    let devices: [Device]
}

struct PlaybackState: Decodable {
    let isPlaying: Bool
    let progressMs: Int?
    let item: Track?
    let device: Device?

    enum CodingKeys: String, CodingKey {
        case item, device
        case isPlaying = "is_playing"
        case progressMs = "progress_ms"
    }
}
