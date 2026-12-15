import SwiftUI
import UIKit

/// The equalizer on the Connect screen (launch design 05, "Neon horizon"):
/// neon bars bouncing on a glowing horizon line. Touch it to play with it:
/// the bars under your finger stretch to reach it (so you sculpt the wave by
/// moving up, down and across), every touch and quick swipe sends ripples
/// running out along the line, and when you let go the bars spring back with
/// a wobble.
struct NeonHorizon: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var sim: NeonHorizonSim = {
        let sim = NeonHorizonSim()
        #if DEBUG
        // -demoTouch <seconds>: play a scripted finger (bump, swipe, low hold,
        // release) and freeze the picture at that moment, for screenshots.
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-demoTouch"), i + 1 < args.count, let t = Double(args[i + 1]) {
            sim.scriptStop = t
        }
        #endif
        return sim
    }()
    @State private var touching = false

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            TimelineView(.animation(minimumInterval: 1.0 / 120, paused: reduceMotion && !touching && sim.scriptStop == nil)) { timeline in
                let frame = sim.step(date: timeline.date, size: size, still: reduceMotion)
                Canvas { context, canvasSize in
                    NeonHorizonSim.draw(frame, in: &context, size: canvasSize)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if !touching {
                            touching = true
                            Self.soft.impactOccurred(intensity: 0.6)
                        }
                        if sim.touch(value.location, size: size) {
                            Self.tick.selectionChanged()
                        }
                    }
                    .onEnded { _ in
                        touching = false
                        sim.release(snap: reduceMotion)
                    }
            )
        }
        .accessibilityHidden(true)
    }

    private static let soft = UIImpactFeedbackGenerator(style: .soft)
    private static let tick = UISelectionFeedbackGenerator()
}

// MARK: - Simulation

/// Per-frame state. A plain class: changing it never triggers a SwiftUI update.
final class NeonHorizonSim {
    struct Bar {
        var x: Double
        var height: Double
        var color: Color
        var glow: Double
    }

    struct Frame {
        var bars: [Bar] = []
        var centerY = 0.0
        var finger: CGPoint?
        var fingerGlow = 0.0
        var lineGlow = 0.0
    }

    struct Ripple {
        var x: Double
        var born: Double
        var amplitude: Double
    }

    // The design's 46 bars: resting height (points, at full swing), bounce
    // period and phase, as drawn in the mock-up.
    static let heights: [Double] = [
        52.6, 56.5, 35.6, 91.5, 30.4, 27, 90.2, 26.4, 46.7, 79.6,
        89.1, 109.7, 155.8, 123.1, 70.6, 88.3, 170.6, 65.5, 183.9, 134.4,
        51.5, 162.7, 56.5, 69.3, 69.8, 140.3, 69.7, 157.2, 65.6, 125.4,
        62.3, 76, 42.5, 105.7, 146, 130.1, 130.3, 46.7, 45.6, 85.1,
        26.7, 87.5, 74, 81, 64.1, 39.4,
    ]
    static let periods: [Double] = [
        0.9, 0.9, 0.9, 0.5, 1.1, 1.2, 0.9, 0.9, 0.6, 0.8,
        1, 0.8, 1.2, 0.7, 0.5, 1.1, 1.1, 1.2, 0.8, 1.1,
        0.7, 0.5, 0.5, 0.9, 1, 0.5, 0.7, 0.7, 0.8, 0.5,
        0.7, 0.7, 0.9, 0.7, 0.8, 0.6, 1.1, 1, 1.2, 0.8,
        1.2, 0.7, 0.7, 0.5, 1.1, 1.2,
    ]
    static let delays: [Double] = [
        1.8, 1.2, 1.3, 0.6, 1.4, 1.9, 0.3, 0.1, 0.1, 1.7,
        1, 0.6, 1.7, 0.5, 1.5, 0.8, 0, 0.9, 0.1, 0.5,
        1.9, 0.5, 1.6, 0.9, 0.3, 0.8, 1.9, 1.8, 1.7, 2,
        1.5, 0.1, 0.5, 0.9, 1.1, 0.3, 0.5, 1.9, 1.8, 0.2,
        0.5, 1.6, 0.4, 0.5, 1.2, 0.4,
    ]

    /// Cyan → violet → pink → orange, left to right.
    static let palette: [(Double, (Double, Double, Double))] = [
        (0, (0x4F, 0xE3, 0xF5)),
        (15.0 / 45, (0x96, 0x78, 0xFF)),
        (30.0 / 45, (0xFF, 0x5F, 0xB0)),
        (1, (0xFF, 0x8A, 0x4C)),
    ]

    static let pitch = 8.0, barWidth = 4.0

    private var size = CGSize.zero
    private var count = 0
    private var xs: [Double] = []
    private var colors: [(Double, Double, Double)] = []
    private var dataIndex: [Int] = []
    /// Spring state per bar: shown height and its speed.
    private var shown: [Double] = []
    private var speed: [Double] = []
    /// How strongly each bar follows the finger (0…1).
    private var pull: [Double] = []

    private var time = 0.0
    private var last: Date?
    /// Each bar's own clock, so the finger can speed up the bars near it.
    private var clock: [Double] = []
    /// Up (+1) to down (-1): where the finger sits on the band, eased.
    private var energy = 0.0

    private var finger: CGPoint?
    private var lastFinger: CGPoint?
    private var lastFingerTime = 0.0
    private var lastTickBar = -1
    private var fingerGlow = 0.0
    private var ripples: [Ripple] = []

    /// Debug: play the scripted finger and stop the clock at this time.
    var scriptStop: Double?

    // MARK: Touch

    /// Returns true when the finger has moved onto a new bar (for a haptic tick).
    func touch(_ p: CGPoint, size: CGSize) -> Bool {
        let first = finger == nil
        finger = p
        if first {
            ripples.append(Ripple(x: p.x, born: time, amplitude: 70))
            lastFinger = p
            lastFingerTime = time
        } else if let lp = lastFinger, time - lastFingerTime > 0.05 {
            // A quick swipe throws ripples off the finger, bigger the faster it goes.
            let v = abs(p.x - lp.x) / max(0.016, time - lastFingerTime)
            if v > 120 {
                ripples.append(Ripple(x: p.x, born: time, amplitude: min(95, v / 24)))
            }
            lastFinger = p
            lastFingerTime = time
        }
        if ripples.count > 12 { ripples.removeFirst(ripples.count - 12) }

        guard count > 0 else { return false }
        let bar = barIndex(atX: p.x)
        defer { lastTickBar = bar }
        return !first && bar != lastTickBar && bar % 2 == 0
    }

    func release(snap: Bool) {
        finger = nil
        lastFinger = nil
        lastTickBar = -1
        if snap {
            // Reduce Motion: settle at once instead of wobbling back.
            for i in 0..<count { pull[i] = 0; speed[i] = 0 }
            ripples.removeAll()
            fingerGlow = 0
            for i in 0..<count { shown[i] = rest(i, still: true) }
        }
    }

    private func barIndex(atX x: Double) -> Int {
        guard let first = xs.first else { return 0 }
        return min(count - 1, max(0, Int(((x - first) / Self.pitch).rounded())))
    }

    // MARK: Step

    func step(date: Date, size: CGSize, still: Bool) -> Frame {
        if size != self.size { layout(size) }
        var dt = last.map { min(1.0 / 30, max(0, date.timeIntervalSince($0))) } ?? 0
        last = date
        if let stop = scriptStop {
            dt = min(dt, max(0, stop - time))
            if dt > 0 { playScript(size) }
        }
        time += dt

        let centerY = size.height / 2
        let k = scale
        let maxH = max(20, size.height - 16)

        fingerGlow += ((finger == nil ? 0 : 1) - fingerGlow) * min(1, dt * (finger == nil ? 3 : 14))
        if let f = finger {
            let e = max(-1, min(1, (centerY - f.y) / max(1, size.height / 2)))
            energy += (e - energy) * min(1, dt * 8)
        }
        ripples.removeAll { time - $0.born > 2.2 }

        var bars: [Bar] = []
        bars.reserveCapacity(count)
        for i in 0..<count {
            let x = xs[i]
            // Near the finger: higher on the band runs livelier, lower calmer.
            let near: Double = finger.map { f in
                let d = (x - f.x) / 80
                return exp(-d * d)
            } ?? 0
            let live = near * fingerGlow * energy
            clock[i] += dt * (1 + (live > 0 ? 1.1 : 0.6) * live)
            let idle = rest(i, still: still)

            // Follow the finger: its distance from the horizon sets the height.
            var reach = idle
            if let f = finger {
                let d = (x - f.x) / 28
                let g = exp(-d * d)
                pull[i] += (g - pull[i]) * min(1, dt * 16)
                reach = max(6, min(maxH, abs(f.y - centerY) * 2))
            } else {
                pull[i] -= pull[i] * min(1, dt * 2.5)
            }
            var target = idle + (reach - idle) * pull[i]

            // Ripples run out both ways along the line and fade.
            for r in ripples {
                let age = time - r.born
                let front = abs(x - r.x) - age * 260
                let bump = exp(-(front * front) / (2 * 22 * 22))
                target += r.amplitude * k * bump * exp(-age * 1.6)
            }
            target = min(maxH, target)

            if still && finger == nil {
                shown[i] = target
                speed[i] = 0
            } else {
                // A bouncy spring, so the bars wobble when they're let go.
                let acc = 260 * (target - shown[i]) - 13 * speed[i]
                speed[i] += acc * dt
                shown[i] += speed[i] * dt
            }

            var glow = 0.0
            if let f = finger {
                let d = (x - f.x) / 40
                glow = exp(-d * d) * fingerGlow
            }
            // Warmer up high, cooler down low, a touch brighter right under it.
            var (r, g, b) = colors[i]
            let tint = Self.palette[energy > 0 ? 3 : 0].1
            let wt = abs(live) * 0.75
            r += (tint.0 - r) * wt; g += (tint.1 - g) * wt; b += (tint.2 - b) * wt
            let w = glow * 0.3
            let color = Color(red: (r + (255 - r) * w) / 255,
                              green: (g + (255 - g) * w) / 255,
                              blue: (b + (255 - b) * w) / 255)
            bars.append(Bar(x: x, height: max(3, shown[i]), color: color, glow: glow))
        }

        return Frame(bars: bars, centerY: centerY, finger: finger,
                     fingerGlow: fingerGlow, lineGlow: fingerGlow)
    }

    /// Debug script: press and lift (bump), swipe right (ripples), sink to the
    /// line (flatten, cool), let go at 2.4 s (spring back).
    private func playScript(_ size: CGSize) {
        let w = size.width, c = size.height / 2, h = size.height
        func lerp(_ a: Double, _ b: Double, _ u: Double) -> Double { a + (b - a) * max(0, min(1, u)) }
        let t = time
        if t < 0.6 || t >= 2.4 {
            if finger != nil { release(snap: false) }
            return
        }
        let p: CGPoint
        if t < 1.6 {
            p = CGPoint(x: 0.3 * w, y: lerp(c - 20, c - 0.42 * h, (t - 0.6) / 0.8))
        } else if t < 2.0 {
            p = CGPoint(x: lerp(0.3 * w, 0.8 * w, (t - 1.6) / 0.4), y: lerp(c - 0.42 * h, c - 0.3 * h, (t - 1.6) / 0.4))
        } else {
            p = CGPoint(x: 0.8 * w, y: lerp(c - 0.3 * h, c + 12, (t - 2.0) / 0.3))
        }
        _ = touch(p, size: size)
    }

    /// The bar's own bounce (CSS `alternate ease-in-out` between 28% and 100%).
    private func rest(_ i: Int, still: Bool) -> Double {
        let j = dataIndex[i]
        let full = Self.heights[j] * scale
        if still { return full * 0.64 }
        let p = (clock[i] + Self.delays[j]) / Self.periods[j]
        var f = p - p.rounded(.down)
        if Int(p.rounded(.down)) % 2 != 0 { f = 1 - f }
        let eased = 0.5 - 0.5 * cos(.pi * f)
        return full * (0.28 + 0.72 * eased)
    }

    /// Bars are drawn at the design's size on a phone, smaller on a short band.
    private var scale: Double { min(1, size.height / 330) }

    private func layout(_ size: CGSize) {
        self.size = size
        let n = max(12, Int((size.width - 40) / Self.pitch) + 1)
        let span = Double(n - 1) * Self.pitch
        let x0 = (size.width - span) / 2
        let old = shown
        count = n
        xs = (0..<n).map { x0 + Double($0) * Self.pitch }
        // Wider screens repeat the design's pattern, mirrored so it never jumps.
        let m = Self.heights.count
        dataIndex = (0..<n).map { i in
            let r = i % (2 * m)
            return r < m ? r : 2 * m - 1 - r
        }
        colors = (0..<n).map { Self.color(at: n == 1 ? 0 : Double($0) / Double(n - 1)) }
        shown = (0..<n).map { $0 < old.count ? old[$0] : 0 }
        speed = Array(repeating: 0, count: n)
        pull = Array(repeating: 0, count: n)
        clock = Array(repeating: time, count: n)
    }

    private static func color(at t: Double) -> (Double, Double, Double) {
        for k in 1..<palette.count where t <= palette[k].0 {
            let (t0, a) = palette[k - 1], (t1, b) = palette[k]
            let u = (t - t0) / (t1 - t0)
            return (a.0 + (b.0 - a.0) * u, a.1 + (b.1 - a.1) * u, a.2 + (b.2 - a.2) * u)
        }
        return palette.last!.1
    }

    // MARK: Draw

    static func draw(_ f: Frame, in context: inout GraphicsContext, size: CGSize) {
        let cy = f.centerY

        // A soft bloom where the finger is.
        if let p = f.finger, f.fingerGlow > 0.01 {
            let r = 90.0
            context.fill(
                Path(ellipseIn: CGRect(x: p.x - r, y: cy - r, width: 2 * r, height: 2 * r)),
                with: .radialGradient(
                    Gradient(colors: [Color(red: 0.75, green: 0.5, blue: 1).opacity(0.28 * f.fingerGlow), .clear]),
                    center: CGPoint(x: p.x, y: cy), startRadius: 0, endRadius: r))
        }

        context.drawLayer { layer in
            layer.addFilter(.shadow(color: Color(red: 190 / 255, green: 120 / 255, blue: 1).opacity(0.8), radius: 6))
            for bar in f.bars {
                let rect = CGRect(x: bar.x, y: cy - bar.height / 2, width: barWidth, height: bar.height)
                layer.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(bar.color))
            }
        }

        // The horizon line, brighter under the finger.
        let line = CGRect(x: 0, y: cy - 1, width: size.width, height: 2)
        context.opacity = 0.7
        context.fill(Path(line), with: .linearGradient(
            Gradient(stops: [
                .init(color: Color(red: 0x4F / 255, green: 0xE3 / 255, blue: 0xF5 / 255).opacity(0), location: 0),
                .init(color: Color(red: 0x4F / 255, green: 0xE3 / 255, blue: 0xF5 / 255), location: 0.18),
                .init(color: Color(red: 1, green: 0x5F / 255, blue: 0xB0 / 255), location: 0.6),
                .init(color: Color(red: 1, green: 0x8A / 255, blue: 0x4C / 255), location: 0.86),
                .init(color: Color(red: 1, green: 0x8A / 255, blue: 0x4C / 255).opacity(0), location: 1),
            ]),
            startPoint: CGPoint(x: 0, y: cy), endPoint: CGPoint(x: size.width, y: cy)))
        context.opacity = 1
        if let p = f.finger, f.lineGlow > 0.01 {
            let half = 70.0
            context.fill(Path(CGRect(x: p.x - half, y: cy - 1, width: 2 * half, height: 2)), with: .linearGradient(
                Gradient(colors: [.white.opacity(0), .white.opacity(0.9 * f.lineGlow), .white.opacity(0)]),
                startPoint: CGPoint(x: p.x - half, y: cy), endPoint: CGPoint(x: p.x + half, y: cy)))
        }
    }
}
