import SwiftUI

@main
struct InTheMoodApp: App {
    @State private var services: ServiceSession
    @State private var mood: MoodSession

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
        #endif
        _services = State(initialValue: services)
        _mood = State(initialValue: mood)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(services)
                .environment(mood)
                .preferredColorScheme(.dark)
        }
    }
}
