import SwiftUI

/// The obvious way in: shown over the player while nothing is playing yet.
/// One button picks a song for the current mood and plays it — on a Spotify
/// device if one is open, else by handing off to the Spotify app for a moment
/// (SpotifyHandoff), else it asks you to open Spotify and starts by itself
/// when you come back.
struct StartCard: View {
    @Environment(ServiceSession.self) private var services
    @Environment(MoodSession.self) private var mood
    var onClose: () -> Void

    private var spotify: PlaybackController? {
        services.service == .spotify ? services.spotifyPlayback : nil
    }

    var body: some View {
        let theme = VibeTheme(mood.sliderValue)
        VStack(spacing: 14) {
            if let spotify, spotify.needsOpenSpotify {
                openSpotify(spotify, theme: theme)
            } else {
                start(theme: theme)
            }
        }
        .padding(20)
        .frame(maxWidth: 420)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .background(.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(alignment: .topTrailing) {
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white.opacity(0.6))
                    .frame(width: 32, height: 32)
            }
            .padding(6)
            .accessibilityLabel("Hide")
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .task { if let spotify { _ = try? await spotify.refreshDevices() } }
    }

    // MARK: - Start

    private var isBusy: Bool { spotify?.isStarting == true || spotify?.pendingTrack != nil }
    private var canStart: Bool { !mood.pool.isEmpty && !isBusy }

    @ViewBuilder
    private func start(theme: VibeTheme) -> some View {
        Text(theme.descriptor.uppercased())
            .font(.caption.weight(.bold))
            .tracking(2)
            .foregroundStyle(theme.accent)

        Button {
            Haptics.grab()
            Task { await mood.playNext() }
        } label: {
            HStack(spacing: 10) {
                if isBusy || (mood.pool.isEmpty && mood.isPreparing) {
                    ProgressView().tint(.black)
                } else {
                    Image(systemName: "play.fill")
                }
                Text(buttonTitle)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .font(.title3.weight(.bold))
            .foregroundStyle(.black)
            .frame(maxWidth: .infinity, minHeight: 60)
            .background(theme.accent.opacity(canStart ? 1 : 0.5), in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!canStart)

        whereLine
            .font(.footnote)
            .foregroundStyle(.white.opacity(0.75))
            .multilineTextAlignment(.center)
    }

    private var buttonTitle: String {
        if spotify?.isStarting == true { return "Starting in Spotify…" }
        if mood.pool.isEmpty {
            return mood.isPreparing ? "Reading your library…" : "No songs to play yet"
        }
        return "Start listening"
    }

    @ViewBuilder
    private var whereLine: some View {
        if mood.pool.isEmpty, let status = services.analysisStatus {
            Text(status)
        } else if let spotify {
            if let device = spotify.targetDevice {
                HStack(spacing: 4) {
                    Image(systemName: device.symbol)
                    Text("Plays on \(device.name)")
                    if spotify.devices.count > 1 {
                        Text("·")
                        SpotifyDeviceMenu(compact: true)
                    }
                }
            } else if spotify.isSpotifyInstalled {
                Text("Spotify isn't open on any device. It'll open for a moment to start, then bring you back.")
            } else {
                Text("Spotify isn't open on any device.")
            }
        } else if services.service == .appleMusic {
            Text("Plays here with Apple Music")
        }
    }

    // MARK: - Open Spotify

    @ViewBuilder
    private func openSpotify(_ spotify: PlaybackController, theme: VibeTheme) -> some View {
        let installed = spotify.isSpotifyInstalled
        Image(systemName: "headphones")
            .font(.title2.weight(.semibold))
            .foregroundStyle(theme.accent)
        Text("Open Spotify to start")
            .font(.title3.weight(.bold))
        Text(installed
             ? "In the Mood plays through Spotify, so Spotify needs to be open on this phone or another device. Open it, then come back. Your song starts by itself."
             : "In the Mood plays through Spotify. Get the Spotify app and sign in, then come back.")
            .font(.footnote)
            .foregroundStyle(.white.opacity(0.75))
            .multilineTextAlignment(.center)

        Button {
            spotify.openSpotify()
        } label: {
            Label(installed ? "Open Spotify" : "Get Spotify", systemImage: installed ? "arrow.up.forward.app" : "arrow.down.app")
                .font(.headline)
                .foregroundStyle(.black)
                .frame(maxWidth: .infinity, minHeight: 54)
                .background(theme.accent, in: Capsule())
        }
        .buttonStyle(.plain)

        Button {
            Task { await spotify.resumePendingStart() }
        } label: {
            HStack(spacing: 6) {
                if spotify.isStarting { ProgressView().tint(.white) }
                Text(spotify.isStarting ? "Looking for Spotify…" : "Try again")
            }
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: 40)
        }
        .buttonStyle(.plain)
        .disabled(spotify.isStarting)
    }
}

/// "Play on…": the Spotify Connect devices that are open right now. Picking
/// one moves playback there (or starts the waiting pick there).
struct SpotifyDeviceMenu: View {
    @Environment(ServiceSession.self) private var services
    var compact = false

    var body: some View {
        let playback = services.spotifyPlayback
        Menu {
            if playback.devices.isEmpty {
                Text("Spotify isn't open on any device")
                Button("Open Spotify", systemImage: "arrow.up.forward.app") { playback.openSpotify() }
            }
            ForEach(playback.devices, id: \.self) { device in
                Button {
                    Task { await playback.select(device: device) }
                } label: {
                    Label(device.name, systemImage: device.id == playback.targetDevice?.id ? "checkmark" : device.symbol)
                }
            }
            Button("Refresh", systemImage: "arrow.clockwise") {
                Task { _ = try? await playback.refreshDevices() }
            }
            .menuActionDismissBehavior(.disabled)
        } label: {
            if compact {
                Text("Change").underline()
            } else {
                Label(playback.deviceName.map { "Playing on \($0)" } ?? "Play on…", systemImage: "hifispeaker")
            }
        }
    }
}
