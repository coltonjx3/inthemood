import SwiftUI

/// The "Adaptive" style: the existing visualizer scenes placed on a vibe map
/// (intensity × character), cross-dissolving into one another as the music
/// or your finger moves across it.
enum AdaptiveMap {
    struct Scene {
        let style: PlayerStyle
        /// Intensity rank in your library (0 chill … 1 intense).
        let intensity: Double
        /// Character (0 electric/dark … 1 warm/organic).
        let character: Double
        let name: String
    }

    static let scenes: [Scene] = [
        Scene(style: .water, intensity: 0.18, character: 0.35, name: "Water"),
        Scene(style: .fireflies, intensity: 0.28, character: 0.75, name: "Fireflies"),
        Scene(style: .harp, intensity: 0.42, character: 0.97, name: "Harp"),
        Scene(style: .dotGrid, intensity: 0.52, character: 0.15, name: "Dot Grid"),
        Scene(style: .elastic, intensity: 0.6, character: 0.7, name: "Elastic"),
        Scene(style: .visualizer, intensity: 0.72, character: 0.45, name: "Orb"),
        Scene(style: .neonTrail, intensity: 0.88, character: 0.75, name: "Neon Trail"),
        Scene(style: .tunnel, intensity: 0.92, character: 0.15, name: "Tunnel"),
    ]

    /// One palette for whatever is on screen: cool → hot with intensity,
    /// nudged warm or cool by character. Background stays dark throughout.
    static func palette(_ p: (Double, Double)) -> (bg: RGB, ac: RGB) {
        let i = min(max(p.0, 0), 1), c = min(max(p.1, 0), 1)
        func mix(_ a: RGB, _ b: RGB, _ t: Double) -> RGB {
            (a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t, a.2 + (b.2 - a.2) * t)
        }
        // Corners: (chill, cool) (chill, warm) (intense, cool) (intense, warm)
        let bg = mix(mix((5, 24, 44), (26, 20, 10), c), mix((26, 6, 40), (44, 10, 6), c), i)
        let ac = mix(mix((110, 214, 236), (240, 220, 140), c), mix((190, 100, 255), (255, 100, 60), c), i)
        return (bg, ac)
    }

    static func name(_ style: PlayerStyle) -> String {
        scenes.first { $0.style == style }?.name ?? style.title
    }

    /// The nearest scene (sticky: the current one keeps its place unless
    /// another is clearly closer), the runner-up, and how much of the
    /// runner-up should show — nothing until the point nears the boundary.
    static func nearest(_ p: (Double, Double), current: PlayerStyle, _ other: PlayerStyle)
        -> (PlayerStyle, PlayerStyle, Double) {
        func dist(_ s: Scene) -> Double {
            let di = p.0 - s.intensity, dc = (p.1 - s.character) * 0.8
            return (di * di + dc * dc).squareRoot()
        }
        let ranked = scenes.map { ($0.style, dist($0)) }.sorted { $0.1 < $1.1 }
        var first = ranked[0], second = ranked[1]
        // Hysteresis: stay with what's on screen near a boundary.
        for keep in [current, other] {
            if let held = ranked.first(where: { $0.0 == keep }), held.0 != first.0, held.1 - first.1 < 0.035 {
                second = first; first = held
                break
            }
        }
        if second.0 == first.0 { second = ranked[1] }
        let r = first.1 / max(first.1 + second.1, 0.0001)   // 0…0.5+
        let t = min(max((r - 0.3) / 0.2, 0), 1)
        return (first.0, second.0, 0.5 * t * t * (3 - 2 * t))
    }
}

extension DesignStyles {
    static func adaptive(_ g: inout GraphicsContext, _ f: DesignFrame) {
        let s = f.s
        var scene = f
        scene.chrome = false
        scene.palette = AdaptiveMap.palette(s.mapPoint)
        draw(s.sceneA, in: &g, scene)
        if s.sceneMix > 0.01 {
            g.drawLayer { l in
                l.opacity = s.sceneMix
                draw(s.sceneB, in: &l, scene)
            }
        }

        // One set of labels over whatever is showing.
        var c = g
        c.addFilter(.shadow(color: .black.opacity(0.45), radius: 6))
        let mood = VibeTheme(f.v).descriptor
        var labels = f
        labels.chrome = true
        sourceLabel(c, labels)
        number(c, labels, font: .system(size: 96, weight: .bold, design: .rounded), size: 96, color: .white,
               centered: true, y: 372, mood: mood, scale: 1 + 0.05 * f.pulse * (0.4 + 0.6 * f.inten), tracking: -0.02)
        let names = s.sceneMix > 0.12 && s.sceneMix < 0.88
            ? "\(AdaptiveMap.name(s.sceneA)) → \(AdaptiveMap.name(s.sceneB))"
            : AdaptiveMap.name(s.sceneMix >= 0.88 ? s.sceneB : s.sceneA)
        c.text(Text(names.uppercased()).font(.system(size: 11, weight: .semibold)).tracking(2.2)
                .foregroundStyle(.white.opacity(0.7)), 201, 372 + 96 * 0.95 + 30, anchor: .top)
        hint(c, labels)
        track(c, labels, shadow: true)
        fingerRing(c, labels)
    }
}
