import Foundation

/// Works out a real beat grid for the playing song, automatically:
/// fetch a 30-second preview, find its beats on the phone, ask Shazam where
/// the preview sits in the full song, and carry the grid across. Results are
/// cached, so each song is analysed once.
@MainActor
@Observable
final class BeatSync {
    enum State: Equatable {
        case working
        case locked(BeatGrid)
        case unavailable(String)
    }

    /// By `LibraryTrack.featureKey`, for this launch.
    private(set) var states: [String: State] = [:]

    /// Fine adjustment in milliseconds, added to the song position before the
    /// beat is worked out. Positive makes the visuals land earlier. Covers
    /// output delay (Bluetooth, speakers) and Spotify's position lag.
    var offsetMs: Double = UserDefaults.standard.double(forKey: "beatSyncOffsetMs") {
        didSet { UserDefaults.standard.set(offsetMs, forKey: "beatSyncOffsetMs") }
    }

    /// Fills in a Spotify track's ISRC and length when the library copy
    /// predates those fields. Set by ServiceSession.
    @ObservationIgnored var spotifyLookup: ((String) async -> (isrc: String?, durationMs: Int?)?)?

    func grid(for key: String) -> BeatGrid? {
        if case .locked(let grid) = states[key] { return grid }
        return nil
    }

    /// One line for the ⋯ menu.
    func statusLine(for key: String?) -> String {
        guard let key, let state = states[key] else { return "Beats: tempo only" }
        switch state {
        case .working:
            return "Beats: listening to a preview…"
        case .locked(let grid):
            let bpm = grid.bpm == grid.bpm.rounded() ? String(Int(grid.bpm)) : String(format: "%.1f", grid.bpm)
            return "Beats: locked at \(bpm) BPM"
        case .unavailable(let why):
            return "Beats: tempo only (\(why))"
        }
    }

    /// Starts the analysis for a track unless it is already known or running.
    func prepare(_ track: LibraryTrack, hintBPM: Double?) {
        let key = track.featureKey
        guard states[key] == nil else { return }
        states[key] = .working
        let lookup = spotifyLookup
        Task {
            let state = await Self.resolve(track, hintBPM: hintBPM, spotifyLookup: lookup)
            states[key] = state
            #if DEBUG
            switch state {
            case .locked(let grid):
                NSLog("%@", String(format: "BEATSYNC %@ locked: %.3f BPM%@, anchor %.3fs, downbeat %@",
                                   track.name, grid.bpm, grid.snapped ? " (snapped)" : "",
                                   grid.anchor, grid.hasDownbeat ? "yes" : "unknown"))
            case .unavailable(let why):
                NSLog("BEATSYNC %@ unavailable: %@", track.name, why)
            case .working:
                break
            }
            #endif
        }
    }

    /// Forget everything, on disk too (for testing).
    func clear() {
        states = [:]
        Task { await BeatGridStore.shared.clear() }
    }

    // MARK: - Pipeline

    private nonisolated static func resolve(
        _ track: LibraryTrack, hintBPM: Double?,
        spotifyLookup: ((String) async -> (isrc: String?, durationMs: Int?)?)?
    ) async -> State {
        let key = track.featureKey
        switch await BeatGridStore.shared.lookup(key) {
        case .hit(let grid): return .locked(grid)
        case .knownMiss: return .unavailable("no steady beat")
        case .unknown: break
        }

        var query = PreviewSource.Query(name: track.name, artist: track.artist,
                                        isrc: track.isrc, durationMs: track.durationMs)
        if track.service == .spotify, query.durationMs == nil, let extra = await spotifyLookup?(track.id) {
            query.isrc = query.isrc ?? extra.isrc
            query.durationMs = extra.durationMs
        }

        guard let clip = await PreviewSource.clip(for: query) else {
            return .unavailable("no preview found")
        }

        // Beat analysis and the Shazam lookups run side by side.
        async let located = PreviewLocator.locate(samples: clip.samples, sampleRate: clip.sampleRate)
        let samples = clip.samples
        let sampleRate = clip.sampleRate
        let fit = await Task.detached(priority: .userInitiated) {
            BeatTracker.analyse(samples: samples, sampleRate: sampleRate, hintBPM: hintBPM)
        }.value
        let location = await located

        #if DEBUG
        if let fit {
            NSLog("%@", String(format: "BEATSYNC %@ fit (%@): %.3f BPM, steadiness %.1f ms, contrast %.1f, downbeat conf %.2f",
                               track.name, clip.origin, fit.bpm, fit.steadiness * 1000, fit.contrast,
                               fit.downbeatConfidence))
        }
        if let location {
            NSLog("%@", String(format: "BEATSYNC %@ preview starts at %.3fs in the song (%d slices agree, Shazam ISRC %@, ours %@)",
                               track.name, location.clipStart, location.agreeing,
                               location.isrc ?? "?", query.isrc ?? "?"))
        }
        #endif

        guard let fit, fit.isTrustworthy else {
            await BeatGridStore.shared.store(nil, for: key)
            return .unavailable("no steady beat")
        }
        guard let location else {
            // Not cached: Shazam may simply be unreachable or not enabled yet.
            return .unavailable("couldn't place the preview")
        }

        let anchor = location.clipStart + fit.anchor
        var anchorBeat = Int((anchor / fit.period).rounded())
        let hasDownbeat = fit.downbeatConfidence >= 0.3
        if hasDownbeat {
            // Shift by at most two beats so multiples of 4 fall on the "1".
            let anchorIndex = Int(((fit.anchor - fit.first) / fit.period).rounded())
            let wanted = ((anchorIndex - fit.downbeat) % 4 + 4) % 4
            var delta = ((wanted - anchorBeat) % 4 + 4) % 4
            if delta > 2 { delta -= 4 }
            anchorBeat += delta
        }
        let grid = BeatGrid(period: fit.period, anchor: anchor, bpm: fit.bpm, snapped: fit.snapped,
                            anchorBeat: anchorBeat, hasDownbeat: hasDownbeat)
        await BeatGridStore.shared.store(grid, for: key)
        return .locked(grid)
    }
}
