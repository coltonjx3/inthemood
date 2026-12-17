import Foundation

/// A constant-tempo beat grid for one recording, in the full song's time.
struct BeatGrid: Codable, Equatable {
    /// Seconds per beat.
    var period: Double
    /// Song time (seconds) of one beat, taken near the analysed preview so
    /// any small tempo error grows from there rather than from 0:00.
    var anchor: Double
    var bpm: Double
    /// The tempo was locked to a whole or half BPM.
    var snapped: Bool
    /// Beat number given to the anchor beat. Chosen so beat numbers roughly
    /// match "seconds × tempo", and, when the downbeat was clear, so that
    /// numbers divisible by 4 fall on the bar's "1".
    var anchorBeat: Int
    /// Whether `anchorBeat` encodes a downbeat guess.
    var hasDownbeat: Bool

    /// Fractional beat number at a song time; whole numbers are on the beat.
    func beatPosition(at seconds: Double) -> Double {
        Double(anchorBeat) + (seconds - anchor) / period
    }
}

/// Disk cache of beat grids keyed by `LibraryTrack.featureKey`. A stored miss
/// is retried after a week, in case a preview appears or the analysis improves.
actor BeatGridStore {
    static let shared = BeatGridStore()

    /// Bump to throw away grids made by an older analysis.
    private static let version = 1
    private static let missRetry: TimeInterval = 7 * 24 * 3600

    private struct Entry: Codable {
        var grid: BeatGrid?
        var savedAt: Date
        var version: Int
    }

    enum Lookup {
        case hit(BeatGrid)
        case knownMiss
        case unknown
    }

    private var entries: [String: Entry] = [:]
    private var loaded = false

    private var fileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appending(path: "beatgrids.json")
    }

    func lookup(_ key: String) -> Lookup {
        loadIfNeeded()
        guard let entry = entries[key], entry.version == Self.version else { return .unknown }
        if let grid = entry.grid { return .hit(grid) }
        return Date().timeIntervalSince(entry.savedAt) < Self.missRetry ? .knownMiss : .unknown
    }

    func store(_ grid: BeatGrid?, for key: String) {
        loadIfNeeded()
        entries[key] = Entry(grid: grid, savedAt: Date(), version: Self.version)
        if let data = try? JSONEncoder().encode(entries) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    func clear() {
        entries = [:]
        loaded = true
        try? FileManager.default.removeItem(at: fileURL)
    }

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        guard let data = try? Data(contentsOf: fileURL),
              let stored = try? JSONDecoder().decode([String: Entry].self, from: data) else { return }
        entries = stored
    }
}
