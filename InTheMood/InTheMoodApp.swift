import SwiftUI

@main
struct InTheMoodApp: App {
    @State private var services: ServiceSession
    @State private var mood: MoodSession

    init() {
        let services = ServiceSession()
        _services = State(initialValue: services)
        _mood = State(initialValue: MoodSession(services: services))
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
