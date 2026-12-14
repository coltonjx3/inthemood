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

    // MARK: Saved library

    private static func savedURL(for source: Source) -> URL {
        // A stable name per source (FNV-1a over its JSON).
        let bytes = (try? JSONEncoder().encode(source)) ?? Data()
        let name = String(bytes.reduce(UInt64(14695981039346656037)) { ($0 ^ UInt64($1)) &* 1099511628211 }, radix: 36)
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "library-\(name).json")
    }

    /// Shows the library saved by the last successful load, if any.
    func restoreSaved(for source: Source) -> Bool {
        guard let data = try? Data(contentsOf: Self.savedURL(for: source)),
              let saved = try? JSONDecoder().decode([LibraryTrack].self, from: data), !saved.isEmpty else { return false }
        tracks = saved
        return true
    }

    private func save(_ tracks: [LibraryTrack], for source: Source) {
        let url = Self.savedURL(for: source)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        Task.detached(priority: .utility) {
            if let data = try? JSONEncoder().encode(tracks) { try? data.write(to: url, options: .atomic) }
        }
    }

    /// Reloads in the background while the saved library stays in use.
    /// Returns true when the tracks changed.
    func refresh(for source: Source) async -> Bool {
        let before = tracks.map(\.id)
        do {
            try await loadTracks(for: source, quiet: true)
            return tracks.map(\.id) != before
        } catch {
            NSLog("%@", "LIBRARY refresh failed: \(error.localizedDescription)")
            loadStatus = "Couldn't refresh your library. Using the saved one."
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if loadStatus?.hasPrefix("Couldn't refresh") == true { loadStatus = nil }
            return false
        }
    }

    func loadTracks(for source: Source) async throws {
        try await loadTracks(for: source, quiet: false)
    }

    private func loadTracks(for source: Source, quiet: Bool) async throws {
        loadStatus = quiet ? nil : "Fetching tracks…"
        defer { if !quiet, loadStatus?.hasPrefix("Fetch") == true { loadStatus = nil } }
        wasTruncated = false
        var loaded: [LibraryTrack]

        switch source {
        case .likedSongs:
            loaded = try await likedSongs()
        case .playlist(let id, _):
            loaded = try await playlistTracks(id: id)
        case .everything:
            // Playlists are a bonus: if they can't be read, still load liked songs.
            if playlists.isEmpty { try? await loadPlaylists() }
            loaded = try await likedSongs()
            for playlist in playlists {
                guard loaded.count < AppConfig.maxTracks else { break }
                if !quiet { loadStatus = "Fetching “\(playlist.name)”… (\(loaded.count) tracks)" }
                // One unreadable playlist (e.g. Spotify restricting playlists
                // you don't own) shouldn't sink the whole library load.
                if let items = try? await playlistTracks(id: playlist.id) {
                    loaded += items
                }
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
        save(loaded, for: source)
        if !quiet { loadStatus = nil }
    }

    private func likedSongs() async throws -> [LibraryTrack] {
        let items: [SavedTrackItem] = try await api.allPages(
            from: SpotifyAPI.endpoint("me/tracks", query: ["limit": "50"]),
            maxItems: AppConfig.maxTracks
        )
        return items.compactMap { LibraryTrack($0.track) }
    }

    private func playlistTracks(id: String) async throws -> [LibraryTrack] {
        // Feb 2026: `/playlists/{id}/tracks` was replaced by `/items`. Try the
        // new route first, then fall back for older API behaviour.
        let items: [PlaylistTrackItem]
        do {
            items = try await api.allPages(
                from: SpotifyAPI.endpoint("playlists/\(id)/items", query: ["limit": "50"]),
                maxItems: AppConfig.maxTracks
            )
        } catch SpotifyAPI.APIError.http(let code, _) where code == 403 || code == 404 {
            items = try await api.allPages(
                from: SpotifyAPI.endpoint("playlists/\(id)/tracks", query: ["limit": "50"]),
                maxItems: AppConfig.maxTracks
            )
        }
        return items.compactMap { item in
            item.isLocal == true ? nil : LibraryTrack(item.track)
        }
    }
}
