import SwiftUI

struct VibeSliderView: View {
    @Binding var value: Double
    let onCommit: () -> Void

    private var descriptor: String {
        switch value {
        case ..<0.2: "Chilling"
        case ..<0.4: "Mellow"
        case ..<0.6: "Cruising"
        case ..<0.8: "Energized"
        default: "Hyped"
        }
    }

    var body: some View {
        VStack(spacing: 8) {
            Text(descriptor)
                .font(.headline)
                .contentTransition(.interpolate)
                .animation(.snappy, value: descriptor)

            Slider(value: $value, in: 0...1) { editing in
                if !editing { onCommit() }
            }
            .tint(.clear)
            .background(alignment: .center) {
                Capsule()
                    .fill(LinearGradient(colors: [.blue, .teal, .orange, .red],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(height: 6)
                    .padding(.horizontal, 12)
            }

            HStack {
                Label("Chill", systemImage: "moon.stars.fill")
                Spacer()
                Label("Hype", systemImage: "flame.fill")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }
}
