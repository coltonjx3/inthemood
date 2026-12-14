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
        .task {
            services.startMonitoring()
            if mood.pool.isEmpty, let source = services.source {
                try? await services.loadTracks(for: source)
                await mood.prepare(tracks: services.tracks)
            }
        }
    }
}
