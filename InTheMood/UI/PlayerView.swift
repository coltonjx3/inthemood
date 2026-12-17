import SwiftUI

/// Hosts whichever player style is picked in the ⋯ menu, plus the shared
/// loading, monitoring and source-picker plumbing.
struct PlayerView: View {
    @Environment(ServiceSession.self) private var services
    @Environment(MoodSession.self) private var mood
    @AppStorage(PlayerStyle.storageKey) private var styleRaw = PlayerStyle.current.rawValue

    @Environment(\.scenePhase) private var scenePhase
    @State private var showSourcePicker = false
    /// The start card's close button; it comes back next time the player opens.
    @State private var startHidden = false

    private var style: PlayerStyle { PlayerStyle.saved(styleRaw) }

    /// Nothing playing yet (or a pick waiting for Spotify): show the way in.
    private var showStart: Bool {
        #if DEBUG
        if mood.demoNowPlaying != nil { return false }
        #endif
        guard !startHidden, services.service != nil else { return false }
        let waiting = services.service == .spotify && services.spotifyPlayback.pendingTrack != nil
        return mood.nowPlaying == nil || waiting
    }

    var body: some View {
        Group {
            switch style {
            case .current:
                ClassicPlayerView(showSourcePicker: $showSourcePicker)
            default:
                DesignPlayerView(style: style, showSourcePicker: $showSourcePicker)
                    .id(style)
            }
        }
        .overlay(alignment: .bottom) {
            if showStart {
                StartCard {
                    services.spotifyPlayback.cancelPendingStart()
                    startHidden = true
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: showStart)
        .onChange(of: scenePhase) { _, phase in
            // Back from Spotify: start the pick that was waiting for it.
            if phase == .active { Task { await services.resumePendingStart() } }
        }
        .preferredColorScheme(style == .elastic ? .light : .dark)
        .sheet(isPresented: $showSourcePicker) {
            SourcePickerView()
                .preferredColorScheme(.dark)
        }
        #if DEBUG
        .onAppear {
            if ProcessInfo.processInfo.arguments.contains("-showSourcePicker") { showSourcePicker = true }
        }
        #endif
        .task {
            services.startMonitoring()
            if mood.pool.isEmpty, let source = services.source {
                if services.restoreSavedTracks(for: source) {
                    // Saved library first, so playback and visuals work at once;
                    // then refresh quietly and only re-prepare if it changed.
                    await mood.prepare(tracks: services.tracks)
                    if await services.refreshTracks(for: source) {
                        await mood.prepare(tracks: services.tracks)
                    }
                } else {
                    try? await services.loadTracks(for: source)
                    await mood.prepare(tracks: services.tracks)
                }
            }
        }
    }
}
