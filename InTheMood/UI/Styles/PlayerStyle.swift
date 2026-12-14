import SwiftUI

/// The player looks you can switch between from the ⋯ menu. Numbers match
/// the boards in the "In the Mood slider directions" prototype.
enum PlayerStyle: String, CaseIterable, Identifiable {
    case current
    case bigType
    case levelMeter
    case visualizer
    case water
    case neonTrail
    case plasma
    case harp
    case dotGrid
    case elastic
    case tunnel
    case fireflies
    case kaleidoscope

    static let storageKey = "playerStyle"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .current: "Current"
        case .bigType: "06 Big Type"
        case .levelMeter: "07 Level Meter"
        case .visualizer: "21 Visualizer"
        case .water: "22 Water"
        case .neonTrail: "23 Neon Trail"
        case .plasma: "24 Plasma"
        case .harp: "25 Harp"
        case .dotGrid: "26 Dot Grid"
        case .elastic: "27 Elastic"
        case .tunnel: "28 Tunnel"
        case .fireflies: "29 Fireflies"
        case .kaleidoscope: "30 Kaleidoscope"
        }
    }

    var isBeatVisualizer: Bool {
        switch self {
        case .current, .bigType, .levelMeter: false
        default: true
        }
    }
}

/// The ⋯ menu shared by every style.
struct PlayerMenu: View {
    @Environment(ServiceSession.self) private var services
    @Environment(MoodSession.self) private var mood
    @AppStorage(PlayerStyle.storageKey) private var styleRaw = PlayerStyle.current.rawValue
    @Binding var showSourcePicker: Bool
    var ink: Color = .white
    var background: Color = .white.opacity(0.12)

    var body: some View {
        Menu {
            Picker(selection: $styleRaw) {
                ForEach(PlayerStyle.allCases) { style in
                    Text(style.title).tag(style.rawValue)
                }
            } label: {
                Label("Style", systemImage: "paintpalette")
            }
            .pickerStyle(.menu)

            Button("Choose music…", systemImage: "music.note.list") {
                showSourcePicker = true
            }
            Section {
                if let device = services.deviceName {
                    Label("Playing on \(device)", systemImage: "hifispeaker")
                } else if services.service == .appleMusic {
                    Label("Playing in-app via Apple Music", systemImage: "iphone")
                } else if services.service == .spotify {
                    Label("Open Spotify once so a device is available", systemImage: "info.circle")
                }
                Label("\(mood.analyzedCount) of \(mood.totalCount) tracks have a tempo",
                      systemImage: "waveform")
            }
            #if DEBUG
            if mood.demoNowPlaying != nil {
                Button("Leave demo", systemImage: "xmark.circle", role: .destructive) {
                    mood.endDemo()
                }
            }
            #endif
            if services.service != nil {
                Button("Disconnect \(services.service?.displayName ?? "")", role: .destructive) {
                    mood.reset()
                    services.disconnect()
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.body.weight(.bold))
                .foregroundStyle(ink)
                .frame(width: 40, height: 40)
                .background(background, in: Circle())
        }
        .accessibilityLabel("More")
    }
}
