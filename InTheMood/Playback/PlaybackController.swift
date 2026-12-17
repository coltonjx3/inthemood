import Foundation
import UIKit

@MainActor
@Observable
final class PlaybackController {
    enum PlaybackError: LocalizedError {
        case noDevice

        var errorDescription: String? {
            "Spotify isn't open on any device. Open Spotify, then come back."
        }
    }

    private let api: SpotifyAPI
    private let handoff = SpotifyHandoff()

    private(set) var nowPlaying: NowPlayingInfo?
    private(set) var isPlaying = false
    private(set) var deviceName: String?
    var statusMessage: String?

    // MARK: Starting

    /// Spotify Connect devices that can play right now (phone, Mac, speaker…).
    private(set) var devices: [Device] = []
    /// The device picked in "Play on…"; used whenever it's still around.
    private(set) var selectedDeviceID: String?
    /// A pick waiting for Spotify to open somewhere.
    private(set) var pendingTrack: LibraryTrack?
    /// True once the one-tap handoff didn't work: show "Open Spotify to start".
    private(set) var needsOpenSpotify = false
    /// Waiting for Spotify to come up after a handoff or "Open Spotify".
    private(set) var isStarting = false
    private var resumeTask: Task<Void, Never>?

    var isSpotifyInstalled: Bool { handoff.isSpotifyInstalled }

    /// Where a start would play: the picked device, else the active one, else any.
    var targetDevice: Device? {
        devices.first { $0.id == selectedDeviceID } ?? devices.first(where: \.isActive) ?? devices.first
    }

    /// Called when Spotify reaches the end of our one-track queue, so the
    /// session can pick the next vibe-matched track.
    var onTrackEnded: (() -> Void)?

    /// Where the song was at a moment in time, for beat-locked visuals.
    private var anchor: (seconds: Double, at: Date)?
    /// Beat start times (seconds) for the playing track, when Spotify provides them.
    private(set) var beatTimes: [Double]?
    private var beatTimesTrackID: String?
    /// nil = not tried yet; false once Spotify refuses audio-analysis for this app.
    private(set) var audioAnalysisAvailable: Bool? =
        UserDefaults.standard.bool(forKey: "audioAnalysisClosed") ? false : nil

    /// Seconds into the playing song at `date`, extrapolated from the last poll.
    func position(at date: Date) -> Double? {
        guard let anchor else { return nil }
        return anchor.seconds + (isPlaying ? date.timeIntervalSince(anchor.at) : 0)
    }

    private var pollTask: Task<Void, Never>?
    private var expectedTrackID: String?
    private var wasPlayingOurTrack = false

    init(api: SpotifyAPI) {
        self.api = api
    }

    // MARK: - Commands

    func play(track: LibraryTrack) async {
        guard track.uri != nil else { return }
        statusMessage = nil
        guard let device = try? await refreshDevices() else {
            await startWithoutDevice(track)
            return
        }
        do {
            try await play(track, on: device)
        } catch SpotifyAPI.APIError.http(404, _) {
            // The device went away since we listed it.
            devices.removeAll { $0.id == device.id }
            await startWithoutDevice(track)
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    private func play(_ track: LibraryTrack, on device: Device) async throws {
        guard let uri = track.uri, let deviceID = device.id else { return }
        // Optimistic UI; the poll corrects it if the command fails silently.
        let previous = nowPlaying
        nowPlaying = NowPlayingInfo(id: track.id, name: track.name, artist: track.artist, artworkURL: track.artworkURL)
        expectedTrackID = track.id
        do {
            try await api.send("PUT", SpotifyAPI.endpoint("me/player/play", query: ["device_id": deviceID]),
                               body: ["uris": [uri]])
        } catch {
            nowPlaying = previous
            throw error
        }
        deviceName = device.name
        pendingTrack = nil
        needsOpenSpotify = false
        anchor = (0, Date())
        isPlaying = true
        Task { await loadBeats(trackID: track.id) }
        wasPlayingOurTrack = true
    }

    /// No device anywhere: hand off to the Spotify app (it plays the track and
    /// comes back), or, if that can't happen, ask the user to open Spotify.
    private func startWithoutDevice(_ track: LibraryTrack) async {
        pendingTrack = track
        guard let uri = track.uri, !needsOpenSpotify, await handoff.play(uri: uri) else {
            needsOpenSpotify = true
            return
        }
        isStarting = true   // resumePendingStart() takes over when we're back
    }

    /// "Open Spotify" on the start card: open it (or the App Store); the
    /// pending pick starts when the app is active again.
    func openSpotify() {
        if handoff.isSpotifyInstalled {
            isStarting = true
            UIApplication.shared.open(SpotifyHandoff.openURL)
        } else {
            UIApplication.shared.open(SpotifyHandoff.appStoreURL)
        }
    }

    /// Back from Spotify (its callback URL, or the app became active): find
    /// the device and start the pending pick — or, after a handoff, take over
    /// the song Spotify is already playing.
    func resumePendingStart() async {
        guard pendingTrack != nil, resumeTask == nil else { return }
        let work = Task {
            defer { isStarting = false; resumeTask = nil }
            isStarting = true
            for attempt in 0..<8 {
                if attempt > 0 { try? await Task.sleep(nanoseconds: 1_000_000_000) }
                guard let track = pendingTrack else { return }
                if let state: PlaybackState = try? await api.getOptional(SpotifyAPI.endpoint("me/player")),
                   state.isPlaying, let item = state.item, item.uri == track.uri || item.id == track.id {
                    adopt(state, item: item)
                    return
                }
                if let device = try? await refreshDevices() {
                    do {
                        try await play(track, on: device)
                        return
                    } catch {
                        continue
                    }
                }
            }
            needsOpenSpotify = true
        }
        resumeTask = work
        await work.value
    }

    /// The handoff started our song in the Spotify app: drive it from here on.
    private func adopt(_ state: PlaybackState, item: Track) {
        pendingTrack = nil
        needsOpenSpotify = false
        nowPlaying = NowPlayingInfo(id: item.id, name: item.name, artist: item.artistNames, artworkURL: item.artworkURL)
        expectedTrackID = item.id
        deviceName = state.device?.name
        selectedDeviceID = state.device?.id ?? selectedDeviceID
        anchor = (Double(state.progressMs ?? 0) / 1000, Date())
        isPlaying = true
        wasPlayingOurTrack = true
        if let id = item.id { Task { await loadBeats(trackID: id) } }
    }

    /// Spotify came back to `in-the-mood://callback` after a handoff.
    func handleOpenURL(_ url: URL) {
        guard let error = handoff.reply(from: url), pendingTrack != nil else { return }
        if !error.isEmpty {
            #if DEBUG
            NSLog("HANDOFF Spotify replied with error: %@", error)
            #endif
        }
        Task { await resumePendingStart() }
    }

    /// Drop the waiting pick (the start card's close button).
    func cancelPendingStart() {
        resumeTask?.cancel()
        pendingTrack = nil
        needsOpenSpotify = false
        isStarting = false
    }

    /// "Play on…": move playback there, or start the waiting pick there.
    func select(device: Device) async {
        guard let id = device.id else { return }
        selectedDeviceID = id
        statusMessage = nil
        do {
            if let track = pendingTrack {
                try await play(track, on: device)
            } else if nowPlaying != nil {
                try await api.send("PUT", SpotifyAPI.endpoint("me/player"),
                                   body: ["device_ids": [id], "play": isPlaying])
                deviceName = device.name
            }
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    func togglePlayPause() async {
        do {
            let now = Date()
            if isPlaying {
                try await api.send("PUT", SpotifyAPI.endpoint("me/player/pause"))
                if let p = position(at: now) { anchor = (p, now) }
                isPlaying = false
            } else {
                try await api.send("PUT", SpotifyAPI.endpoint("me/player/play"))
                if let p = position(at: now) { anchor = (p, Date()) }
                isPlaying = true
            }
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    // MARK: - Beat grid

    private func loadBeats(trackID: String) async {
        guard audioAnalysisAvailable != false, beatTimesTrackID != trackID else { return }
        beatTimesTrackID = trackID
        beatTimes = nil
        do {
            let analysis: AudioAnalysis = try await api.get(SpotifyAPI.endpoint("audio-analysis/\(trackID)"))
            guard beatTimesTrackID == trackID else { return }
            beatTimes = analysis.beats.map(\.start)
            audioAnalysisAvailable = true
            #if DEBUG
            NSLog("BEATS audio-analysis OK: %d beats for %@", analysis.beats.count, trackID)
            #endif
        } catch SpotifyAPI.APIError.http(let code, let body) where code == 403 || code == 404 || code == 410 {
            // Closed for this app: use the tempo + playback position instead.
            if code != 404 {
                audioAnalysisAvailable = false
                UserDefaults.standard.set(true, forKey: "audioAnalysisClosed")   // don't ask again
            }
            #if DEBUG
            NSLog("BEATS audio-analysis unavailable: HTTP %d %@", code, String(body.prefix(160)))
            #endif
        } catch {
            #if DEBUG
            NSLog("BEATS audio-analysis failed: %@", error.localizedDescription)
            #endif
        }
    }

    // MARK: - Devices

    /// Lists the available devices; returns where a start would play, if anywhere.
    @discardableResult
    func refreshDevices() async throws -> Device? {
        let response: DevicesResponse = try await api.get(SpotifyAPI.endpoint("me/player/devices"))
        devices = response.devices.filter { $0.isRestricted != true && $0.id != nil }
        return targetDevice
    }

    // MARK: - State polling

    func startPolling() {
        guard pollTask == nil else { return }
        #if DEBUG
        // `-probeAnalysis`: check whether Spotify serves audio-analysis to this app.
        if ProcessInfo.processInfo.arguments.contains("-probeAnalysis") {
            Task { await loadBeats(trackID: "11dFghVXANMlKmJXsNCbNl") }
        }
        #endif
        pollTask = Task {
            var tick = 0
            while !Task.isCancelled {
                await refreshState()
                // Keep "Plays on …" and "Play on…" current: often while
                // nothing plays yet, now and then after.
                if nowPlaying == nil || tick % 5 == 0 { _ = try? await refreshDevices() }
                tick += 1
                try? await Task.sleep(nanoseconds: 4_000_000_000)
            }
        }
    }

    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    private func refreshState() async {
        let sent = Date()
        guard let state: PlaybackState = try? await api.getOptional(SpotifyAPI.endpoint("me/player")) else {
            // Nothing playing anywhere. If our track was just playing, it ended.
            if wasPlayingOurTrack {
                wasPlayingOurTrack = false
                isPlaying = false
                onTrackEnded?()
            }
            return
        }

        isPlaying = state.isPlaying
        deviceName = state.device?.name
        if let ms = state.progressMs {
            // Assume Spotify read the position halfway through the round trip.
            let mid = sent.addingTimeInterval(Date().timeIntervalSince(sent) / 2)
            anchor = (Double(ms) / 1000, mid)
        }
        if let id = state.item?.id, id != beatTimesTrackID {
            Task { await loadBeats(trackID: id) }
        }
        if let item = state.item {
            nowPlaying = NowPlayingInfo(id: item.id, name: item.name,
                                        artist: item.artistNames, artworkURL: item.artworkURL)
        }

        guard wasPlayingOurTrack, let expected = expectedTrackID else { return }

        let currentID = state.item?.id
        let stoppedAtStart = !state.isPlaying && (state.progressMs ?? 0) == 0
        if currentID == expected && stoppedAtStart {
            // Our single-track queue ran out: pick the next vibe match.
            wasPlayingOurTrack = false
            onTrackEnded?()
        } else if currentID != expected && currentID != nil {
            // Spotify moved on by itself (autoplay/user action in Spotify).
            wasPlayingOurTrack = false
            onTrackEnded?()
        }
    }
}
