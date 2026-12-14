import Foundation

/// Free replacement for Spotify's deprecated /v1/audio-features endpoint.
/// The audio-features endpoint accepts both Spotify track IDs and ReccoBeats
/// UUIDs; results map back via `href` (Spotify) or `id` (ReccoBeats).
enum ReccoBeatsAPI {
    static let batchSize = 40

    private struct FeaturesResponse: Decodable {
        let content: [Item]

        struct Item: Decodable {
            let id: String?
            let href: String?
            let tempo: Double?
            let energy: Double?
            let danceability: Double?
            let loudness: Double?
            let acousticness: Double?
            let valence: Double?
            let instrumentalness: Double?

            var spotifyID: String? {
                href.flatMap(URL.init(string:))?.lastPathComponent
            }
            var features: AudioFeatures? {
                guard let tempo, let energy else { return nil }
                return AudioFeatures(tempo: tempo, energy: energy,
                                     danceability: danceability, loudness: loudness,
                                     acousticness: acousticness, valence: valence,
                                     instrumentalness: instrumentalness)
            }
        }
    }

    /// Features keyed by Spotify track ID. Absent IDs have no coverage.
    static func featuresBySpotifyID(_ ids: [String]) async throws -> [String: AudioFeatures] {
        try await features(for: ids) { $0.spotifyID }
    }

    /// Features keyed by ReccoBeats UUID. Absent IDs have no coverage.
    static func featuresByReccoID(_ ids: [String]) async throws -> [String: AudioFeatures] {
        try await features(for: ids) { $0.id }
    }

    private static func features(for ids: [String],
                                 key: (FeaturesResponse.Item) -> String?) async throws -> [String: AudioFeatures] {
        var result: [String: AudioFeatures] = [:]
        for chunk in ids.chunked(into: batchSize) {
            var components = URLComponents(
                url: AppConfig.reccoBeatsBaseURL.appending(path: "audio-features"),
                resolvingAgainstBaseURL: false
            )!
            components.queryItems = [URLQueryItem(name: "ids", value: chunk.joined(separator: ","))]
            let data = try await fetch(components.url!)
            let decoded = try JSONDecoder().decode(FeaturesResponse.self, from: data)
            for item in decoded.content {
                if let id = key(item), let features = item.features {
                    result[id] = features
                }
            }
        }
        return result
    }

    // MARK: - Track search (Apple Music feature matching)

    struct SearchCandidate: Decodable {
        let id: String
        let trackTitle: String
        let isrc: String?
        let durationMs: Int?
    }

    private struct SearchResponse: Decodable {
        let content: [SearchCandidate]
    }

    /// Text search of the ReccoBeats catalog; candidates carry ISRC + duration
    /// for exact matching against Apple Music songs.
    static func search(_ text: String) async throws -> [SearchCandidate] {
        var components = URLComponents(
            url: AppConfig.reccoBeatsBaseURL.appending(path: "track/search"),
            resolvingAgainstBaseURL: false
        )!
        components.queryItems = [URLQueryItem(name: "searchText", value: text)]
        let data = try await fetch(components.url!)
        return try JSONDecoder().decode(SearchResponse.self, from: data).content
    }

    private static func fetch(_ url: URL, attempt: Int = 0) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(from: url)
        let http = response as? HTTPURLResponse
        switch http?.statusCode ?? 0 {
        case 200...299:
            return data
        case 429 where attempt < 2:
            let retryAfter = http?.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) ?? 2
            try await Task.sleep(nanoseconds: UInt64((retryAfter + 0.5) * 1_000_000_000))
            return try await fetch(url, attempt: attempt + 1)
        default:
            throw URLError(.badServerResponse)
        }
    }
}

extension Array {
    func chunked(into size: Int) -> [[Element]] {
        stride(from: 0, to: count, by: size).map {
            Array(self[$0..<Swift.min($0 + size, count)])
        }
    }
}
