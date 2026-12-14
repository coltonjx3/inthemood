import SwiftUI

struct RootView: View {
    @Environment(ServiceSession.self) private var services
    @Environment(MoodSession.self) private var mood

    var body: some View {
        screen.measuringScreenShape()
    }

    @ViewBuilder
    private var screen: some View {
        #if DEBUG
        if mood.demoNowPlaying != nil {
            PlayerView()
        } else {
            content
        }
        #else
        content
        #endif
    }

    @ViewBuilder
    private var content: some View {
        if services.service == nil || !services.isConnected {
            ConnectView()
        } else if services.source == nil {
            // No picker step: go straight to the whole library.
            LibraryLoadingView()
        } else {
            PlayerView()
        }
    }
}
