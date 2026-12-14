import Foundation

/// Disk-backed cache of audio features, keyed by LibraryTrack.featureKey
/// ("sp:<id>" / "am:<id>"). A stored `nil` means "no data exists for this
/// track" so we never re-query known misses.
actor FeatureCache {
    static let shared = FeatureCache()

    private var cache: [String: AudioFeatures?] = [:]
    private var loaded = false

    private var fileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appending(path: "features.json")
    }

    /// Splits keys into cached hits and keys never seen before. Keys stored as
    /// known-misses appear in neither.
    func lookup(_ keys: [String]) -> (hits: [String: AudioFeatures], unknown: [String]) {
        loadIfNeeded()
        var hits: [String: AudioFeatures] = [:]
        var unknown: [String] = []
        for key in keys {
            switch cache[key] {
            case .some(.some(let features)): hits[key] = features
            case .some(.none): break
            case .none: unknown.append(key)
            }
        }
        return (hits, unknown)
    }

    /// Stores fetched results; a `nil` value marks a permanent known-miss.
    func store(_ entries: [String: AudioFeatures?]) {
        loadIfNeeded()
        for (key, value) in entries {
            cache[key] = .some(value)
        }
        save()
    }

    /// Every known feature set (for ranking a song when the library isn't loaded).
    func allFeatures() -> [AudioFeatures] {
        loadIfNeeded()
        return cache.values.compactMap { $0 }
    }

    func clear() {
        cache = [:]
        try? FileManager.default.removeItem(at: fileURL)
    }

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        guard let data = try? Data(contentsOf: fileURL),
              let stored = try? JSONDecoder().decode([String: AudioFeatures?].self, from: data) else { return }
        // Migrate legacy un-prefixed keys (all Spotify IDs by construction).
        let hadLegacyKeys = stored.keys.contains { !$0.contains(":") }
        cache = Dictionary(uniqueKeysWithValues: stored.map { key, value in
            (key.contains(":") ? key : "sp:\(key)", value)
        })
        if hadLegacyKeys { save() }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(cache) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
