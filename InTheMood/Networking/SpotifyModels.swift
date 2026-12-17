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
    /// Spotify's Feb 2026 API renamed `tracks` → `items`; accept either.
    let tracks: TrackCount?

    struct TrackCount: Decodable, Hashable { let total: Int }

    enum CodingKeys: String, CodingKey { case id, name, images, tracks, items }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        images = try c.decodeIfPresent([SpotifyImage].self, forKey: .images)
        tracks = (try? c.decodeIfPresent(TrackCount.self, forKey: .items))
            ?? (try? c.decodeIfPresent(TrackCount.self, forKey: .tracks))
    }

    var artworkURL: URL? { images?.first.flatMap { URL(string: $0.url) } }
}

struct SavedTrackItem: Decodable {
    let track: Track?
}

struct PlaylistTrackItem: Decodable {
    let track: Track?
    let isLocal: Bool?

    /// `/playlists/{id}/items` (Feb 2026) returns `item`; the legacy
    /// `/tracks` route returned `track`. Accept either. Episodes and other
    /// non-track items fail to decode as Track and are dropped.
    enum CodingKeys: String, CodingKey {
        case track, item
        case isLocal = "is_local"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        track = (try? c.decodeIfPresent(Track.self, forKey: .item))
            ?? (try? c.decodeIfPresent(Track.self, forKey: .track))
        isLocal = try? c.decodeIfPresent(Bool.self, forKey: .isLocal)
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
    /// Length and ISRC identify the exact recording when looking for a preview.
    let durationMs: Int?
    let externalIDs: ExternalIDs?

    struct Artist: Decodable, Hashable { let name: String }
    struct Album: Decodable, Hashable { let images: [SpotifyImage]? }
    struct ExternalIDs: Decodable, Hashable { let isrc: String? }

    enum CodingKeys: String, CodingKey {
        case id, name, uri, artists, album
        case isLocal = "is_local"
        case durationMs = "duration_ms"
        case externalIDs = "external_ids"
    }

    var artistNames: String { artists?.map(\.name).joined(separator: ", ") ?? "" }
    var artworkURL: URL? { album?.images?.first.flatMap { URL(string: $0.url) } }
}

extension LibraryTrack {
    /// Maps a raw Spotify track, dropping local/unplayable entries.
    init?(_ track: Track?) {
        guard let track, track.isLocal != true,
              let id = track.id, let uri = track.uri else { return nil }
        self.init(service: .spotify, id: id, uri: uri, isrc: track.externalIDs?.isrc, durationMs: track.durationMs,
                  name: track.name, artist: track.artistNames, artworkURL: track.artworkURL)
    }
}

struct Device: Decodable, Hashable {
    let id: String?
    let name: String
    let isActive: Bool
    let isRestricted: Bool?
    /// "Smartphone", "Computer", "Speaker", "TV", …
    let type: String?

    enum CodingKeys: String, CodingKey {
        case id, name, type
        case isActive = "is_active"
        case isRestricted = "is_restricted"
    }
}

struct DevicesResponse: Decodable {
    let devices: [Device]
}

extension Device {
    /// SF Symbol for the device's kind, for the "Play on…" menu.
    var symbol: String {
        switch type?.lowercased() {
        case "smartphone": "iphone"
        case "computer": "laptopcomputer"
        case "tablet": "ipad"
        case "tv", "stb", "castvideo": "tv"
        case "automobile": "car"
        default: "hifispeaker"
        }
    }
}

/// `GET /audio-analysis/{id}` — only the beat grid is used. Spotify closed
/// this endpoint to apps created after Nov 2024, so it may answer 403.
struct AudioAnalysis: Decodable {
    struct Beat: Decodable { let start: Double }
    let beats: [Beat]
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
