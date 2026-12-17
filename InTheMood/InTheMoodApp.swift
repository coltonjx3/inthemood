import SwiftUI

@main
struct InTheMoodApp: App {
    @State private var services: ServiceSession
    @State private var mood: MoodSession
    /// Keeps the library read going when the app isn't on screen.
    private let backgroundSync: BackgroundSync

    init() {
        // One-time: earlier versions defaulted to a single source; the tempo
        // slider defaults to the whole library, so forget the old choice once.
        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: "defaultedToEverything") {
            defaults.removeObject(forKey: "selectedSource")
            defaults.removeObject(forKey: "selectedSource.appleMusic")
            defaults.set(true, forKey: "defaultedToEverything")
        }

        let services = ServiceSession()
        let mood = MoodSession(services: services)
        #if DEBUG
        // `-demoPlayer <0...1>` shows the player with fake tracks (screenshots).
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-demoPlayer") {
            let value = args.indices.contains(i + 1) ? Double(args[i + 1]) ?? 0.5 : 0.5
            mood.loadDemo(sliderValue: value)
        }
        // `-showSourcePicker` opens "Pick your music" over the demo player,
        // with made-up playlists (screenshots).
        if args.contains("-showSourcePicker") {
            services.demoPlaylists = ["Late Night Drive", "Sunday Morning", "Gym Rotation", "Focus",
                                      "Dinner Party", "Road Trip 2026", "Rainy Day", "Throwbacks"]
                .enumerated().map { PlaylistInfo(id: "demo-pl-\($0.offset)", name: $0.element,
                                                 artworkURL: nil, trackCount: 20 + $0.offset * 17) }
        }
        // `-startStyle <name>` saves a style to start in. (Passing `-playerStyle`
        // itself would pin the setting for that launch, so the ⋯ → Style
        // picker couldn't change it.)
        if let i = args.firstIndex(of: "-startStyle"), args.indices.contains(i + 1) {
            defaults.set(args[i + 1], forKey: PlayerStyle.storageKey)
        }
        #endif
        backgroundSync = BackgroundSync(services: services, mood: mood)
        _services = State(initialValue: services)
        _mood = State(initialValue: mood)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                // Spotify comes back here after a one-tap start (SpotifyHandoff).
                // Spotify sign-in uses the same scheme, but ASWebAuthenticationSession
                // catches that callback itself, so it never arrives here.
                .onOpenURL { services.handleOpenURL($0) }
                .environment(services)
                .environment(mood)
                .preferredColorScheme(.dark)
        }
    }
}
