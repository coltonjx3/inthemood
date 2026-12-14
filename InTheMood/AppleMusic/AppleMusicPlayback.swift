import Foundation
import MusicKit

/// In-app playback via ApplicationMusicPlayer with a one-track queue, so the
/// vibe slider stays authoritative over what plays next.
@MainActor
@Observable
final class AppleMusicPlayback {
    private let player = ApplicationMusicPlayer.shared
    private let songProvider: (String) -> Song?

    private(set) var nowPlaying: NowPlayingInfo?
    private(set) var isPlaying = false
    var statusMessage: String?
    var onTrackEnded: (() -> Void)?

    private var pollTask: Task<Void, Never>?
    private var wasPlayingOurTrack = false
    private var expectedDuration: TimeInterval?

    init(songProvider: @escaping (String) -> Song?) {
        self.songProvider = songProvider
    }

    func play(track: LibraryTrack) async {
        guard let song = songProvider(track.id) else {
            statusMessage = "Track unavailable."
            return
        }
        statusMessage = nil
        nowPlaying = NowPlayingInfo(id: track.id, name: track.name,
                                    artist: track.artist, artworkURL: track.artworkURL)
        player.queue = ApplicationMusicPlayer.Queue(for: [song])
        do {
            try await player.play()
            isPlaying = true
            wasPlayingOurTrack = true
            expectedDuration = song.duration
        } catch {
            // Surfaces MusicKit-not-enabled / simulator / subscription errors.
            statusMessage = error.localizedDescription
            isPlaying = false
        }
    }

    func togglePlayPause() async {
        do {
            if player.state.playbackStatus == .playing {
                player.pause()
                isPlaying = false
            } else {
                try await player.play()
                isPlaying = true
            }
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    /// Seconds into the playing song (MusicKit tracks this itself).
    func position(at date: Date) -> Double? {
        nowPlaying == nil ? nil : player.playbackTime
    }

    func startMonitoring() {
        guard pollTask == nil else { return }
        pollTask = Task {
            while !Task.isCancelled {
                checkState()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    func stopMonitoring() {
        pollTask?.cancel()
        pollTask = nil
    }

    private func checkState() {
        let status = player.state.playbackStatus
        isPlaying = status == .playing

        guard wasPlayingOurTrack else { return }

        // End-of-queue shows up differently across iOS versions: empty queue,
        // stopped, or parked paused at 0 / near the end.
        let time = player.playbackTime
        let nearEnd = expectedDuration.map { $0 - time < 1.5 } ?? false
        let ended = player.queue.currentEntry == nil
            || status == .stopped
            || (status == .paused && (time == 0 || nearEnd))

        if ended {
            wasPlayingOurTrack = false
            onTrackEnded?()
        }
    }
}
