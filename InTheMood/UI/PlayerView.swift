import SwiftUI

/// Hosts whichever player style is picked in the ⋯ menu, plus the shared
/// loading, monitoring and source-picker plumbing.
struct PlayerView: View {
    @Environment(ServiceSession.self) private var services
    @Environment(MoodSession.self) private var mood
    @AppStorage(PlayerStyle.storageKey) private var styleRaw = PlayerStyle.current.rawValue

    @State private var showSourcePicker = false

    private var style: PlayerStyle { PlayerStyle(rawValue: styleRaw) ?? .current }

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
