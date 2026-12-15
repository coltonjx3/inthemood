import Foundation
import MusicKit

@MainActor
@Observable
final class AppleMusicLibrary {
    private static let sourceDefaultsKey = "selectedSource.appleMusic"

    private(set) var playlists: [PlaylistInfo] = []
    private(set) var tracks: [LibraryTrack] = []
    private(set) var isLoadingPlaylists = false
    private(set) var wasTruncated = false
    var loadStatus: String?

    /// Songs retained for playback — queueing needs the Song object, not just an ID.
    private var songsByID: [String: Song] = [:]

    var source: LibrarySource? {
        didSet {
            if let source, let data = try? JSONEncoder().encode(source) {
                UserDefaults.standard.set(data, forKey: Self.sourceDefaultsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: Self.sourceDefaultsKey)
            }
        }
    }

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.sourceDefaultsKey),
           let stored = try? JSONDecoder().decode(LibrarySource.self, from: data) {
            source = stored
        }
    }

    func song(for id: String) -> Song? {
        songsByID[id]
    }

    func loadPlaylists() async throws {
        isLoadingPlaylists = true
        defer { isLoadingPlaylists = false }
        var request = MusicLibraryRequest<Playlist>()
        request.limit = 100
        let response = try await request.response()
        playlists = response.items.map { playlist in
            PlaylistInfo(id: playlist.id.rawValue,
                         name: playlist.name,
                         artworkURL: playlist.artwork?.url(width: 120, height: 120),
                         trackCount: nil)
        }
    }

    func loadTracks(for source: LibrarySource) async throws {
        loadStatus = "Fetching songs…"
        defer { loadStatus = nil }
        wasTruncated = false
        var loadedSongs: [Song]

        switch source {
        case .likedSongs:
            loadedSongs = try await librarySongs()
        case .playlist(let id, _):
            loadedSongs = try await playlistSongs(id: id)
        case .everything:
            if playlists.isEmpty { try await loadPlaylists() }
            loadedSongs = try await librarySongs()
            if loadedSongs.count < AppConfig.maxTracks {
                loadedSongs += await allPlaylistSongs()
            }
        }

        var seen = Set<String>()
        loadedSongs = loadedSongs.filter { seen.insert($0.id.rawValue).inserted }
        if loadedSongs.count > AppConfig.maxTracks {
            loadedSongs = Array(loadedSongs.prefix(AppConfig.maxTracks))
            wasTruncated = true
        }

        songsByID = Dictionary(uniqueKeysWithValues: loadedSongs.map { ($0.id.rawValue, $0) })
        tracks = loadedSongs.map { song in
            LibraryTrack(service: .appleMusic,
                         id: song.id.rawValue,
                         uri: nil,
                         isrc: song.isrc,
                         durationMs: song.duration.map { Int($0 * 1000) },
                         name: song.title,
                         artist: song.artistName,
                         artworkURL: song.artwork?.url(width: 600, height: 600))
        }
    }

    private func librarySongs() async throws -> [Song] {
        var request = MusicLibraryRequest<Song>()
        request.limit = min(AppConfig.maxTracks, 1000)
        let response = try await request.response()
        var songs = Array(response.items)
        var batch = response.items
        while songs.count < AppConfig.maxTracks, batch.hasNextBatch,
              let next = try await batch.nextBatch() {
            songs.append(contentsOf: next)
            batch = next
            loadStatus = "Fetching songs… (\(songs.count))"
        }
        return songs
    }

    /// Every playlist's songs, a few playlists at a time, in playlist order.
    private func allPlaylistSongs() async -> [Song] {
        let ids = playlists.map(\.id)
        var results = [[Song]?](repeating: nil, count: ids.count)
        var finished = 0
        await withTaskGroup(of: (Int, [Song]?).self) { group in
            var next = 0
            func addNext() {
                guard next < ids.count else { return }
                let index = next, id = ids[index]
                group.addTask { (index, try? await self.playlistSongs(id: id)) }
                next += 1
            }
            for _ in 0..<4 { addNext() }
            while let (index, songs) = await group.next() {
                results[index] = songs
                finished += 1
                loadStatus = "Reading your playlists… \(finished) of \(ids.count)"
                addNext()
            }
        }
        return results.compactMap { $0 }.flatMap { $0 }
    }

    private func playlistSongs(id: String) async throws -> [Song] {
        var request = MusicLibraryRequest<Playlist>()
        request.filter(matching: \.id, equalTo: MusicItemID(id))
        guard let playlist = try await request.response().items.first else { return [] }
        let detailed = try await playlist.with([.tracks])
        return (detailed.tracks ?? []).compactMap { track in
            if case .song(let song) = track { return song }
            return nil
        }
    }
}
