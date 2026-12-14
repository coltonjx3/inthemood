import Foundation
import UIKit

@MainActor
@Observable
final class PlaybackController {
    enum PlaybackError: LocalizedError {
        case noDevice

        var errorDescription: String? {
            "No Spotify device found. Open Spotify on your phone or computer, press play once, then try again."
        }
    }

    private let api: SpotifyAPI

    private(set) var nowPlaying: NowPlayingInfo?
    private(set) var isPlaying = false
    private(set) var deviceName: String?
    var statusMessage: String?

    /// Called when Spotify reaches the end of our one-track queue, so the
    /// session can pick the next vibe-matched track.
    var onTrackEnded: (() -> Void)?

    private var pollTask: Task<Void, Never>?
    private var expectedTrackID: String?
    private var wasPlayingOurTrack = false

    init(api: SpotifyAPI) {
        self.api = api
    }

    // MARK: - Commands

    func play(track: LibraryTrack) async {
        guard let uri = track.uri else { return }
        statusMessage = nil
        // Optimistic UI; the poll corrects it if the command fails silently.
        nowPlaying = NowPlayingInfo(id: track.id, name: track.name, artist: track.artist, artworkURL: track.artworkURL)
        expectedTrackID = track.id
        do {
            let deviceID = try await ensureDevice()
            var query: [String: String] = [:]
            if let deviceID { query["device_id"] = deviceID }
            try await api.send("PUT", SpotifyAPI.endpoint("me/player/play", query: query),
                               body: ["uris": [uri]])
            isPlaying = true
            wasPlayingOurTrack = true
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    func togglePlayPause() async {
        do {
            if isPlaying {
                try await api.send("PUT", SpotifyAPI.endpoint("me/player/pause"))
                isPlaying = false
            } else {
                try await api.send("PUT", SpotifyAPI.endpoint("me/player/play"))
                isPlaying = true
            }
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    // MARK: - Devices

    /// Returns a usable device ID, waking the Spotify app if nothing is active.
    private func ensureDevice() async throws -> String? {
        if let device = try await bestDevice() {
            deviceName = device.name
            return device.id
        }

        statusMessage = "No active Spotify device — opening Spotify…"
        await UIApplication.shared.open(URL(string: "spotify:")!)

        for _ in 0..<15 {
            try await Task.sleep(nanoseconds: 1_000_000_000)
            if let device = try await bestDevice() {
                statusMessage = nil
                deviceName = device.name
                return device.id
            }
        }
        throw PlaybackError.noDevice
    }

    private func bestDevice() async throws -> Device? {
        let response: DevicesResponse = try await api.get(SpotifyAPI.endpoint("me/player/devices"))
        let usable = response.devices.filter { $0.isRestricted != true && $0.id != nil }
        return usable.first(where: \.isActive) ?? usable.first
    }

    // MARK: - State polling

    func startPolling() {
        guard pollTask == nil else { return }
        pollTask = Task {
            while !Task.isCancelled {
                await refreshState()
                try? await Task.sleep(nanoseconds: 4_000_000_000)
            }
        }
    }

    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    private func refreshState() async {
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
