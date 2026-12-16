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

    /// Batches in flight at once. ReccoBeats throttles per address, so the
    /// gate below paces them; this only overlaps the round trips.
    static let maxConcurrentBatches = 3

    private static func features(for ids: [String],
                                 key: @escaping @Sendable (FeaturesResponse.Item) -> String?) async throws -> [String: AudioFeatures] {
        var result: [String: AudioFeatures] = [:]
        try await forEachBatch(ids) { _, found in result.merge(found) { a, _ in a } } fetch: { chunk in
            try await batch(chunk, key: key)
        }
        return result
    }

    /// Fetches features in batches of `batchSize`, a few at a time, handing
    /// each batch (the IDs asked for, and what was found) to `each` as soon
    /// as it lands.
    static func forEachBatch(_ ids: [String],
                             _ each: ([String], [String: AudioFeatures]) async throws -> Void,
                             fetch: @escaping @Sendable ([String]) async throws -> [String: AudioFeatures]) async throws {
        try await withThrowingTaskGroup(of: ([String], [String: AudioFeatures]).self) { group in
            var chunks = ids.chunked(into: batchSize).makeIterator()
            var inFlight = 0
            func addNext() {
                guard let chunk = chunks.next() else { return }
                group.addTask { (chunk, try await fetch(chunk)) }
                inFlight += 1
            }
            for _ in 0..<maxConcurrentBatches { addNext() }
            while inFlight > 0, let (chunk, found) = try await group.next() {
                inFlight -= 1
                try await each(chunk, found)
                addNext()
            }
        }
    }

    /// One batch of Spotify IDs, keyed by Spotify ID.
    static func batchBySpotifyID(_ ids: [String]) async throws -> [String: AudioFeatures] {
        try await batch(ids) { $0.spotifyID }
    }

    private static func batch(_ chunk: [String],
                              key: (FeaturesResponse.Item) -> String?) async throws -> [String: AudioFeatures] {
        var components = URLComponents(
            url: AppConfig.reccoBeatsBaseURL.appending(path: "audio-features"),
            resolvingAgainstBaseURL: false
        )!
        components.queryItems = [URLQueryItem(name: "ids", value: chunk.joined(separator: ","))]
        let data = try await fetch(components.url!)
        let decoded = try JSONDecoder().decode(FeaturesResponse.self, from: data)
        var result: [String: AudioFeatures] = [:]
        for item in decoded.content {
            if let id = key(item), let features = item.features {
                result[id] = features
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

    /// Every ReccoBeats call goes through the shared gate, so when the
    /// service says "slow down" all callers wait together instead of each
    /// burning its retries (which used to drop songs from analysis).
    private static func fetch(_ url: URL) async throws -> Data {
        var attempt = 0
        while true {
            try Task.checkCancellation()
            try await ReccoBeatsGate.shared.waitTurn()
            let (data, response) = try await URLSession.shared.data(from: url)
            let http = response as? HTTPURLResponse
            switch http?.statusCode ?? 0 {
            case 200...299:
                await ReccoBeatsGate.shared.succeeded()
                return data
            case 429 where attempt < 8, 500...599 where attempt < 3:
                attempt += 1
                let retryAfter = http?.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) ?? 2
                await ReccoBeatsGate.shared.throttled(for: retryAfter)
            default:
                throw URLError(.badServerResponse)
            }
        }
    }
}

/// Paces ReccoBeats requests. ReccoBeats allows a short burst per address and
/// then answers 429 with a Retry-After of a few seconds. On a 429 everyone
/// pauses until that time, and requests are spaced a little further apart;
/// the spacing shrinks again while things go well.
actor ReccoBeatsGate {
    static let shared = ReccoBeatsGate()

    private var pausedUntil = Date.distantPast
    private var nextSlot = Date.distantPast
    private var spacing: TimeInterval = 0.05
    private static let spacingRange: ClosedRange<TimeInterval> = 0.05...1.0

    func waitTurn() async throws {
        let now = Date()
        let slot = max(now, pausedUntil, nextSlot)
        nextSlot = slot.addingTimeInterval(spacing)
        let wait = slot.timeIntervalSince(now)
        if wait > 0 { try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
    }

    func throttled(for seconds: Double) {
        let now = Date()
        // Requests already in flight bounce too; slow down once per pause.
        if pausedUntil <= now {
            spacing = min(Self.spacingRange.upperBound, spacing * 1.6 + 0.05)
        }
        let until = now.addingTimeInterval(max(1, seconds) + 0.25)
        if until > pausedUntil { pausedUntil = until }
        nextSlot = max(nextSlot, pausedUntil)
    }

    func succeeded() {
        spacing = max(Self.spacingRange.lowerBound, spacing * 0.97)
    }
}

extension Array {
    func chunked(into size: Int) -> [[Element]] {
        stride(from: 0, to: count, by: size).map {
            Array(self[$0..<Swift.min($0 + size, count)])
        }
    }
}
