import Foundation

@MainActor
@Observable
final class LibraryStore {
    typealias Source = LibrarySource

    private static let sourceDefaultsKey = "selectedSource"

    private let api: SpotifyAPI

    private(set) var playlists: [PlaylistSimple] = []
    private(set) var tracks: [LibraryTrack] = []
    private(set) var isLoadingPlaylists = false
    private(set) var wasTruncated = false
    var loadStatus: String?

    var source: Source? {
        didSet {
            if let source, let data = try? JSONEncoder().encode(source) {
                UserDefaults.standard.set(data, forKey: Self.sourceDefaultsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: Self.sourceDefaultsKey)
            }
        }
    }

    init(api: SpotifyAPI) {
        self.api = api
        if let data = UserDefaults.standard.data(forKey: Self.sourceDefaultsKey),
           let stored = try? JSONDecoder().decode(Source.self, from: data) {
            source = stored
        }
    }

    func loadPlaylists() async throws {
        isLoadingPlaylists = true
        defer { isLoadingPlaylists = false }
        playlists = try await api.allPages(
            from: SpotifyAPI.endpoint("me/playlists", query: ["limit": "50"])
        )
    }

    func loadTracks(for source: Source) async throws {
        loadStatus = "Fetching tracks…"
        wasTruncated = false
        var loaded: [LibraryTrack]

        switch source {
        case .likedSongs:
            loaded = try await likedSongs()
        case .playlist(let id, _):
            loaded = try await playlistTracks(id: id)
        case .everything:
            if playlists.isEmpty { try await loadPlaylists() }
            loaded = try await likedSongs()
            for playlist in playlists {
                guard loaded.count < AppConfig.maxTracks else { break }
                loadStatus = "Fetching “\(playlist.name)”… (\(loaded.count) tracks)"
                loaded += try await playlistTracks(id: playlist.id)
            }
        }

        // Dedup by track id, preserving order.
        var seen = Set<String>()
        loaded = loaded.filter { seen.insert($0.id).inserted }

        if loaded.count > AppConfig.maxTracks {
            loaded = Array(loaded.prefix(AppConfig.maxTracks))
            wasTruncated = true
        }
        tracks = loaded
        loadStatus = nil
    }

    private func likedSongs() async throws -> [LibraryTrack] {
        let items: [SavedTrackItem] = try await api.allPages(
            from: SpotifyAPI.endpoint("me/tracks", query: ["limit": "50"]),
            maxItems: AppConfig.maxTracks
        )
        return items.compactMap { LibraryTrack($0.track) }
    }

    private func playlistTracks(id: String) async throws -> [LibraryTrack] {
        let items: [PlaylistTrackItem] = try await api.allPages(
            from: SpotifyAPI.endpoint("playlists/\(id)/tracks", query: ["limit": "50"]),
            maxItems: AppConfig.maxTracks
        )
        return items.compactMap { item in
            item.isLocal == true ? nil : LibraryTrack(item.track)
        }
    }
}
