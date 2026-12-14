import SwiftUI

/// Everything visual that reacts to the tempo slider, derived from one value
/// in 0...1 (0 = chill / slow, 1 = intense / fast).
struct VibeTheme {
    let value: Double

    init(_ value: Double) { self.value = min(max(value, 0), 1) }

    // MARK: Palette

    private struct RGB { var r, g, b: Double }

    /// Stops at chill (0), middle (0.5) and intense (1).
    private static let skyTop: [RGB]    = [.init(r: 0.03, g: 0.05, b: 0.16), .init(r: 0.12, g: 0.04, b: 0.24), .init(r: 0.30, g: 0.02, b: 0.10)]
    private static let skyBottom: [RGB] = [.init(r: 0.02, g: 0.12, b: 0.20), .init(r: 0.20, g: 0.05, b: 0.30), .init(r: 0.45, g: 0.06, b: 0.04)]
    private static let blobA: [RGB]     = [.init(r: 0.18, g: 0.22, b: 0.75), .init(r: 0.55, g: 0.22, b: 0.85), .init(r: 1.00, g: 0.10, b: 0.55)]
    private static let blobB: [RGB]     = [.init(r: 0.05, g: 0.55, b: 0.62), .init(r: 0.85, g: 0.30, b: 0.70), .init(r: 1.00, g: 0.45, b: 0.08)]
    private static let blobC: [RGB]     = [.init(r: 0.30, g: 0.20, b: 0.60), .init(r: 0.30, g: 0.40, b: 0.95), .init(r: 0.95, g: 0.12, b: 0.12)]
    private static let accentStops: [RGB] = [.init(r: 0.45, g: 0.80, b: 0.95), .init(r: 0.80, g: 0.55, b: 1.00), .init(r: 1.00, g: 0.55, b: 0.20)]

    private func mix(_ stops: [RGB]) -> Color {
        let t = value * 2
        let (a, b, f) = t < 1 ? (stops[0], stops[1], t) : (stops[1], stops[2], t - 1)
        return Color(red: a.r + (b.r - a.r) * f, green: a.g + (b.g - a.g) * f, blue: a.b + (b.b - a.b) * f)
    }

    var top: Color { mix(Self.skyTop) }
    var bottom: Color { mix(Self.skyBottom) }
    var blobs: [Color] { [mix(Self.blobA), mix(Self.blobB), mix(Self.blobC)] }
    var accent: Color { mix(Self.accentStops) }

    // MARK: Motion

    /// Animation speed multiplier: ~0.15× at chill, ~3.5× at intense.
    var speed: Double { 0.15 + pow(value, 1.6) * 3.35 }

    /// 0 below the middle, ramping to 1 at the top — streaks, particles, glow.
    var intensity: Double { max(0, (value - 0.45) / 0.55) }

    /// Only the very top shakes.
    var shake: Double { max(0, (value - 0.88) / 0.12) }

    // MARK: Type

    var fontDesign: Font.Design { value < 0.55 ? .rounded : .default }

    var titleWeight: Font.Weight {
        switch value {
        case ..<0.2: .medium
        case ..<0.45: .semibold
        case ..<0.7: .bold
        case ..<0.88: .heavy
        default: .black
        }
    }

    var descriptor: String {
        switch value {
        case ..<0.15: "Drifting"
        case ..<0.32: "Chilled"
        case ..<0.5: "Mellow"
        case ..<0.66: "Cruising"
        case ..<0.82: "Driving"
        case ..<0.94: "Intense"
        default: "Full send"
        }
    }
}
