import SwiftUI

/// Integrates time at a variable rate so speed changes never make the
/// animation jump. A plain class: advancing it must not trigger view updates.
final class VibeClock {
    private(set) var phase: Double = 0
    private var last: Date?

    func advance(to date: Date, speed: Double) -> Double {
        if let last { phase += min(date.timeIntervalSince(last), 0.1) * speed }
        last = date
        return phase
    }
}

/// Full-screen animated background: soft drifting colour blobs that slow
/// down and breathe at the chill end, and race with streaks and particles at
/// the intense end. Pulses on the target BPM.
struct VibeBackground: View {
    let value: Double
    let bpm: Double

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var clock = VibeClock()

    var body: some View {
        let theme = VibeTheme(value)
        TimelineView(.animation(paused: reduceMotion)) { timeline in
            let phase = clock.advance(to: timeline.date, speed: reduceMotion ? 0 : theme.speed)
            let beat = reduceMotion ? 0 : Self.beatPulse(date: timeline.date, bpm: bpm)
            Canvas { context, size in
                draw(in: &context, size: size, theme: theme, phase: phase, beat: beat)
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    /// 0...1 spike on each beat, decaying quickly.
    static func beatPulse(date: Date, bpm: Double) -> Double {
        let beats = date.timeIntervalSinceReferenceDate * bpm / 60
        let frac = beats - beats.rounded(.down)
        return pow(1 - frac, 6)
    }

    private func draw(in context: inout GraphicsContext, size: CGSize,
                      theme: VibeTheme, phase: Double, beat: Double) {
        let rect = CGRect(origin: .zero, size: size)
        let w = size.width, h = size.height

        // Sky
        context.fill(Path(rect), with: .linearGradient(
            Gradient(colors: [theme.top, theme.bottom]),
            startPoint: .zero, endPoint: CGPoint(x: 0, y: h)))

        // Blobs: big radial gradients wandering on Lissajous paths.
        let breathe = 1 + 0.08 * sin(phase * 1.3)
        let beatBoost = 1 + 0.10 * beat * theme.intensity
        let specs: [(fx: Double, fy: Double, ox: Double, cx: Double, cy: Double, r: Double)] = [
            (0.31, 0.23, 0.0, 0.25, 0.25, 0.75),
            (0.19, 0.37, 1.7, 0.80, 0.55, 0.70),
            (0.27, 0.15, 3.1, 0.40, 0.85, 0.80),
            (0.43, 0.29, 4.6, 0.75, 0.15, 0.50),
        ]
        for (i, s) in specs.enumerated() {
            let color = theme.blobs[i % theme.blobs.count]
            let center = CGPoint(x: w * (s.cx + 0.22 * sin(phase * s.fx * 3 + s.ox)),
                                 y: h * (s.cy + 0.16 * cos(phase * s.fy * 3 + s.ox)))
            let radius = max(w, h) * s.r * 0.5 * breathe * beatBoost
            context.fill(
                Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius,
                                       width: radius * 2, height: radius * 2)),
                with: .radialGradient(
                    Gradient(colors: [color.opacity(0.75), color.opacity(0)]),
                    center: center, startRadius: 0, endRadius: radius))
        }

        let intensity = theme.intensity
        guard intensity > 0 else { return }

        // Streaks rushing upward.
        context.blendMode = .plusLighter
        let streakCount = Int(8 + 34 * intensity)
        for i in 0..<streakCount {
            let seed = Double(i) * 12.9898
            let x = w * fract(sin(seed) * 43758.5453)
            let rate = 0.6 + fract(sin(seed * 1.7) * 9631.1)
            let y = h * (1.2 - fract(phase * 0.35 * rate + fract(seed * 0.31)) * 1.4)
            let length = h * (0.04 + 0.22 * intensity) * rate
            var line = Path()
            line.move(to: CGPoint(x: x, y: y))
            line.addLine(to: CGPoint(x: x, y: y + length))
            context.stroke(line, with: .linearGradient(
                Gradient(colors: [theme.accent.opacity(0.55 * intensity), .clear]),
                startPoint: CGPoint(x: x, y: y), endPoint: CGPoint(x: x, y: y + length)),
                lineWidth: 1 + 2 * rate * intensity)
        }

        // Particles.
        let particles = Int(20 * intensity)
        for i in 0..<particles {
            let seed = Double(i) * 78.233 + 3
            let x = w * fract(sin(seed) * 24634.6345 + phase * 0.05)
            let y = h * (1 - fract(phase * 0.5 * (0.5 + fract(seed)) + fract(seed * 7)))
            let r = 1.5 + 2.5 * fract(seed * 3.3)
            context.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                         with: .color(.white.opacity(0.6 * intensity)))
        }

        // Beat flash + top glow.
        context.fill(Path(rect), with: .color(theme.accent.opacity(0.10 * beat * intensity)))
        context.fill(Path(rect), with: .linearGradient(
            Gradient(colors: [theme.accent.opacity(0.35 * theme.shake), .clear]),
            startPoint: .zero, endPoint: CGPoint(x: 0, y: h * 0.35)))
    }

    private func fract(_ x: Double) -> Double { x - x.rounded(.down) }
}
