import SwiftUI

// Shared helpers for the prototype-board styles (06, 07, 21–30). On a phone
// everything is drawn in the prototypes' 402 × 874 design space and scaled to
// the screen; on other screen shapes the space is the screen itself (see
// `DesignLayout`), so positions are written against its width and height.

enum Design {
    static let width = 402.0
    static let height = 874.0
}

typealias RGB = (Double, Double, Double)

/// Blend evenly spaced colour stops (0–255) at v in 0...1, like the
/// prototypes' `col()`.
func col(_ stops: [RGB], _ v: Double, _ a: Double = 1) -> Color {
    let n = Double(stops.count - 1)
    let x = min(max(v, 0), 0.9999) * n
    let i = Int(x)
    let f = x - Double(i)
    let p = stops[i], q = stops[i + 1]
    let r = (p.0 + (q.0 - p.0) * f).rounded() / 255
    let g = (p.1 + (q.1 - p.1) * f).rounded() / 255
    let b = (p.2 + (q.2 - p.2) * f).rounded() / 255
    return Color(.sRGB, red: r, green: g, blue: b, opacity: a)
}

func hex(_ value: UInt32, _ a: Double = 1) -> Color {
    Color(.sRGB, red: Double((value >> 16) & 0xFF) / 255,
          green: Double((value >> 8) & 0xFF) / 255,
          blue: Double(value & 0xFF) / 255, opacity: a)
}

func rnd(_ i: Double) -> Double {
    let x = sin(i * 127.1 + 311.7) * 43758.5453
    return x - floor(x)
}

func fract(_ x: Double) -> Double { x - floor(x) }

func clamp01(_ x: Double) -> Double { min(max(x, 0), 1) }

extension Path {
    mutating func circle(_ x: Double, _ y: Double, _ r: Double) {
        guard r > 0 else { return }
        addEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
    }

    mutating func segment(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) {
        move(to: CGPoint(x: x0, y: y0))
        addLine(to: CGPoint(x: x1, y: y1))
    }

    /// Quadratic smoothing through midpoints (the prototypes' `smooth()`).
    mutating func smooth(_ p: [CGPoint]) {
        guard p.count >= 2 else { return }
        move(to: p[0])
        if p.count > 2 {
            for i in 1..<(p.count - 1) {
                let mid = CGPoint(x: (p[i].x + p[i + 1].x) / 2, y: (p[i].y + p[i + 1].y) / 2)
                addQuadCurve(to: mid, control: p[i])
            }
        }
        addLine(to: p[p.count - 1])
    }
}

extension GraphicsContext {
    func stroke(_ path: Path, _ color: Color, _ width: Double, round: Bool = true) {
        stroke(path, with: .color(color),
               style: StrokeStyle(lineWidth: width, lineCap: round ? .round : .butt, lineJoin: .round))
    }

    func fill(_ path: Path, _ color: Color) {
        fill(path, with: .color(color))
    }

    /// CSS-style radial gradient over the whole design frame.
    func radialBackground(_ L: DesignLayout, center: CGPoint, inner: Color, outer: Color, at stop: Double) {
        let far = [CGPoint(x: 0, y: 0), CGPoint(x: L.w, y: 0),
                   CGPoint(x: 0, y: L.h), CGPoint(x: L.w, y: L.h)]
            .map { hypot($0.x - center.x, $0.y - center.y) }.max() ?? 500
        fill(Path(CGRect(x: -40, y: -40, width: L.w + 80, height: L.h + 80)),
             with: .radialGradient(Gradient(stops: [.init(color: inner, location: 0),
                                                    .init(color: outer, location: stop)]),
                                   center: center, startRadius: 0, endRadius: far))
    }

    /// A soft round glow: colour at the centre fading to clear.
    func glowDot(_ x: Double, _ y: Double, _ r: Double, _ color: Color, opacity: Double = 1) {
        guard r > 0, opacity > 0.001 else { return }
        var p = Path(); p.circle(x, y, r)
        var l = self
        l.opacity = opacity
        l.fill(p, with: .radialGradient(Gradient(colors: [color, color.opacity(0)]),
                                        center: CGPoint(x: x, y: y), startRadius: 0, endRadius: r))
    }

    /// Scale (≤ 1) that makes the text fit `maxWidth`.
    func fitScale(_ t: Text, maxWidth: Double) -> Double {
        let w = resolve(t).measure(in: CGSize(width: 10_000, height: 10_000)).width
        return w > maxWidth ? maxWidth / w : 1
    }

    /// Draw text with its top-left (or other anchor) at a point, optionally glowing.
    func text(_ t: Text, _ x: Double, _ y: Double, anchor: UnitPoint = .topLeading,
              glow: Color? = nil, glowRadius: Double = 0, opacity: Double = 1) {
        guard opacity > 0.001 else { return }
        var l = self
        l.opacity = opacity
        if let glow, glowRadius > 0 {
            l.addFilter(.shadow(color: glow, radius: glowRadius))
        }
        l.draw(t, at: CGPoint(x: x, y: y), anchor: anchor)
    }

    func text(_ t: Text, in rect: CGRect, opacity: Double = 1, shadow: Color? = nil, radius: Double = 0) {
        var l = self
        l.opacity = opacity
        if let shadow { l.addFilter(.shadow(color: shadow, radius: radius)) }
        l.draw(t, in: rect)
    }
}

// MARK: - Engine state

struct TrailPoint {
    var x, y, t, vy, vx: Double
}

/// Per-frame simulation state, ported from the prototypes' shared engine.
/// A plain class: mutating it never triggers a SwiftUI update.
final class DesignState {
    /// The design space this frame is laid out in (set by the view).
    var L = DesignLayout() {
        didSet { if L != oldValue { relayout(from: oldValue) } }
    }
    var time = 0.0, beat = 0.0, phase = 0.0, drop = -9.0
    /// Musical time: advances in a surge on every beat, then glides (about
    /// one unit per second at 120 BPM). Ambient motion runs on this so it
    /// moves with the music instead of on its own clock.
    var mt = 0.0
    var grip = 0.0, press = 0.0
    var fx = 201.0, fy = 437.0, pfx = 201.0, pfy = 437.0, fvx = 0.0, fvy = 0.0
    var trail: [TrailPoint] = []
    var dragging = false
    var dragStart = Date.distantPast
    var demoFinger = false
    var t0 = 0.5, y0 = 0.0
    /// Dot Grid pad: where the sideways drag started, the brightness then,
    /// and the pad point on screen, easing toward its target.
    var x0 = 0.0, b0 = 0.5
    var padShown: (Double, Double)?
    var last: Date?

    // 07 Level meter
    var peak = 0.4
    // 21 Visualizer
    var ox = 201.0, oy = 400.0, ovx = 0.0, ovy = 0.0
    var oh: [(Double, Double, Double)] = []
    var side = 0, ay = 400.0, was = false
    // 22 Water
    var rip: [(Double, Double, Double)] = []
    var lastRip = (0.0, 0.0)
    var bub: [(Double, Double, Double, Double, Double)] = []
    // 23 Neon trail
    var sparks: [(Double, Double, Double, Double, Double, Double)] = []
    // 25 Harp
    var amp = [Double](repeating: 0, count: 22)
    var ly = 437.0, lb = 0
    // 27 Elastic
    var pull = 0.0, pv = 0.0, p1 = 0.0, p2 = 0.0, px = 201.0
    // 28 Tunnel
    var vx = 201.0, vy = 437.0
    // 29 Fireflies
    var flies: [[Double]] = DesignState.makeFlies(44, DesignLayout())
    var fliesBeat = 0

    var holding: Bool { dragging || demoFinger }

    /// More fireflies on a wide screen, so the field fills it.
    static func fliesCount(_ L: DesignLayout) -> Int {
        Int((44 * fliesSpread(L)).rounded())
    }

    /// How much wider than on a phone the fireflies' resting orbit is.
    static func fliesSpread(_ L: DesignLayout) -> Double {
        L.legacy ? 1 : max(1, (L.w / 2 - 60) / 180)
    }

    static func makeFlies(_ n: Int, _ L: DesignLayout) -> [[Double]] {
        (0..<n).map { i in
            let a = Double(i) * 2.399
            return [L.cx + cos(a) * 130 * fliesSpread(L), L.y(420) + sin(a) * 130, 0, 0]
        }
    }

    /// The screen changed shape (a foldable opened or closed): move resting
    /// things to the new centre so nothing flies across the screen.
    private func relayout(from old: DesignLayout) {
        let sx = L.w / old.w, sy = L.h / old.h
        fx *= sx; fy *= sy; pfx = fx; pfy = fy
        ox *= sx; oy *= sy; ovx = 0; ovy = 0; oh.removeAll()
        vx *= sx; vy *= sy; px *= sx; ly *= sy
        trail.removeAll(); rip.removeAll(); bub.removeAll(); sparks.removeAll()
        flies = Self.makeFlies(Self.fliesCount(L), L)
    }

    /// Advance one frame. `v` is the slider value, `bpm` the beat tempo.
    /// `songBeat` is the playing song's position in beats; without it the beat
    /// free-runs at `bpm`.
    func step(date: Date, v: Double, bpm: Double, songBeat: Double?, playing: Bool,
              style: PlayerStyle, travel: Double) {
        guard let previous = last else { last = date; return }
        let dt = min(0.05, date.timeIntervalSince(previous))
        last = date
        guard dt > 0 else { return }
        time += dt

        if demoFinger && !dragging {
            fx = L.cx + sin(time * 0.9) * 46 + sin(time * 0.37) * 22
            fy = L.h / 2 + (0.5 - v) * travel * 0.92
        }
        grip += ((holding ? 1 : 0) - grip) * min(1, dt * 14)
        let before = beat
        if let songBeat {
            // Follow the song. Small differences (poll corrections) are eased
            // out; a seek or a new song snaps.
            let next = beat + (playing ? dt * bpm / 60 : 0)
            beat = abs(songBeat - next) > 0.5 ? songBeat : next + (songBeat - next) * min(1, dt * 6)
        } else if playing {
            beat += dt * bpm / 60
        }
        var dg = Self.groove(beat) - Self.groove(before)
        if !(0...1.5).contains(dg) { dg = 0 }   // jumps don't fling everything forward
        if !playing { dg += dt * 0.12 }          // a slow idle drift while paused
        mt += dg * 0.5
        phase += dg * 0.5 * (0.15 + pow(v, 1.6) * 3.35)
        fvx += (max(-2500, min(2500, (fx - pfx) / dt)) - fvx) * min(1, dt * 12)
        fvy += (max(-2500, min(2500, (fy - pfy) / dt)) - fvy) * min(1, dt * 12)
        pfx = fx; pfy = fy
        press += ((holding ? 1 : 0) - press) * min(1, dt * 8)
        if holding, trail.last.map({ time - $0.t > 0.03 }) ?? true {
            trail.append(TrailPoint(x: fx, y: fy, t: time, vy: fvy, vx: fvx))
            if trail.count > 60 { trail.removeFirst() }
        }
        if style == .adaptive {
            stepAdaptive(dt: dt, bpm: bpm)
            field.update(self, dt: dt, v: v, playing: playing, live: true)
        } else {
            tick(dt: dt, v: v, style: style, bpm: bpm)
        }
    }

    /// Beat count shaped so each beat lands as a quick surge that settles.
    static func groove(_ b: Double) -> Double {
        let f = fract(b)
        return floor(b) + 1 - pow(1 - f, 3)
    }

    // MARK: Adaptive

    /// Where the music sits on the vibe map (intensity rank, character rank),
    /// set each frame by the view; `mapPoint` eases toward it.
    var mapTarget = (0.5, 0.5), mapPoint = (0.5, 0.5)
    var mapFast = false
    /// Adaptive's point field.
    let field = AdaptiveField()
    private var mapStarted = false

    /// A song-change target waiting for the next beat to start its settle.
    private var pendingTarget: (Double, Double)?
    private var settleTarget = (0.5, 0.5)
    private var lastWholeBeat = 0

    private func stepAdaptive(dt: Double, bpm: Double) {
        if !mapStarted { mapPoint = mapTarget; settleTarget = mapTarget; mapStarted = true }
        let whole = Int(floor(beat))
        let onBeat = whole != lastWholeBeat
        lastWholeBeat = whole
        if mapFast {
            settleTarget = mapTarget; pendingTarget = nil
        } else if abs(mapTarget.0 - settleTarget.0) + abs(mapTarget.1 - settleTarget.1) > 0.01 {
            // A new song: start moving on the next beat.
            pendingTarget = mapTarget
        }
        if let p = pendingTarget, onBeat { settleTarget = p; pendingTarget = nil }
        // Dragging previews quickly; a new song settles over about two beats.
        let k = min(1, dt * (mapFast ? 6 : max(1.2, bpm / 60 * 1.6)))
        mapPoint.0 += (settleTarget.0 - mapPoint.0) * k
        mapPoint.1 += (settleTarget.1 - mapPoint.1) * k
    }

    /// Reduce Motion: no clock, just reflect the finger.
    func still() {
        mapPoint = mapTarget
        grip = dragging ? 1 : 0
        press = grip
        ox = dragging ? fx : L.cx; oy = dragging ? fy : L.y(400)
        field.update(self, dt: 1 / 60, v: 0.5, playing: false, live: false)
    }

    private func tick(dt: Double, v: Double, style: PlayerStyle, bpm: Double) {
        let inten = max(0, (v - 0.45) / 0.55)
        switch style {
        case .levelMeter:
            let level = min(1, v + pow(1 - fract(beat), 5) * 0.09 * v)
            peak = max(peak - dt * 0.22, level)

        case .visualizer:
            if dragging && !was { side = fx < L.w * 150 / Design.width ? 1 : 0; ay = fy }
            was = dragging
            if dragging || demoFinger {
                let k = min(1, dt * 22)
                ox += (fx - ox) * k; oy += (fy - oy) * k; ovx = 0; ovy = 0
            } else {
                ovx += ((L.cx - ox) * 150 - ovx * 13) * dt
                ovy += ((L.y(400) - oy) * 150 - ovy * 13) * dt
                ox += ovx * dt; oy += ovy * dt
            }
            if oh.last.map({ time - $0.2 > 0.025 }) ?? true {
                oh.append((ox, oy, time))
                if oh.count > 40 { oh.removeFirst() }
            }

        case .water:
            if holding && hypot(fx - lastRip.0, fy - lastRip.1) > 70 {
                rip.append((fx, fy, time)); lastRip = (fx, fy)
                if rip.count > 6 { rip.removeFirst() }
            }
            if holding && Double.random(in: 0..<1) < min(0.5, hypot(fvx, fvy) / 900 + 0.04) {
                bub.append((fx + (Double.random(in: 0..<1) - 0.5) * 30, fy, time,
                            1.5 + Double.random(in: 0..<1) * 3.5, Double.random(in: 0..<1) * 6))
                if bub.count > 26 { bub.removeFirst() }
            }

        case .neonTrail, .dotGrid:
            let sp = hypot(fvx, fvy)
            if holding && sp > 50 {
                for _ in 0..<min(3, Int(ceil(sp / 300))) {
                    sparks.append((fx, fy,
                                   -fvx * 0.12 + (Double.random(in: 0..<1) - 0.5) * 220,
                                   -fvy * 0.12 + (Double.random(in: 0..<1) - 0.5) * 220,
                                   time, 1 + Double.random(in: 0..<1) * 2.4))
                    if sparks.count > 60 { sparks.removeFirst() }
                }
            }

        case .harp:
            let k = exp(-dt * 2.4)
            for j in 0..<22 {
                let y = Self.harpY(j, L)
                amp[j] *= k
                if holding && (ly - y) * (fy - y) < 0 {
                    amp[j] = min(26, amp[j] + 9 + abs(fvy) * 0.012)
                }
            }
            let b = Int(floor(beat))
            if b != lb {
                lb = b
                for j in 0..<22 where (j + b) % 3 == 0 || inten > 0.7 {
                    amp[j] = min(26, amp[j] + 2.5 + 9 * inten)
                }
            }
            ly = fy

        case .elastic:
            if holding {
                pull += (fy - L.fieldLine - pull) * min(1, dt * 30); pv = 0
                px += (fx - px) * min(1, dt * 30)
            } else {
                pv += (-300 * pull - 6.5 * pv) * dt
                pull += pv * dt
            }
            p1 += (pull - p1) * min(1, dt * 9)
            p2 += (p1 - p2) * min(1, dt * 9)

        case .tunnel:
            let tx = L.cx + (fx - L.cx) * 0.9 * press, ty = L.h / 2 + (fy - L.h / 2) * 0.9 * press
            vx += (tx - vx) * min(1, dt * 9); vy += (ty - vy) * min(1, dt * 9)

        case .fireflies:
            let held = press > 0.5
            let b = Int(floor(beat)), kick = b != fliesBeat
            fliesBeat = b
            let hx = held ? fx : L.cx, hy = held ? fy : L.y(420)
            let spread = Self.fliesSpread(L)
            if flies.count != Self.fliesCount(L) { flies = Self.makeFlies(Self.fliesCount(L), L) }
            for i in flies.indices {
                let di = Double(i)
                let ang = di * 2.399 + mt * (0.5 + rnd(di) * 0.9) * (0.6 + 2 * v) * (i % 2 == 1 ? 1 : -1)
                let r = held ? 16 + rnd(di + 50) * 70 : 104 + rnd(di + 90) * 76
                let tx = hx + cos(ang) * r * (held ? 1 : spread), ty = hy + sin(ang) * r
                let k = 14 + 34 * rnd(di + 7)
                var p = flies[i]
                p[2] += ((tx - p[0]) * k - p[2] * 5.5 + (Double.random(in: 0..<1) - 0.5) * 420 * (0.1 + inten)) * dt
                p[3] += ((ty - p[1]) * k - p[3] * 5.5 + (Double.random(in: 0..<1) - 0.5) * 420 * (0.1 + inten)) * dt
                if kick {
                    let dx = p[0] - hx, dy = p[1] - hy, d = max(hypot(dx, dy), 1)
                    let hit = (b.isMultiple(of: 4) ? 1.3 : 1) * (90 + 260 * inten)
                    p[2] += dx / d * hit; p[3] += dy / d * hit
                }
                p[0] += p[2] * dt; p[1] += p[3] * dt
                flies[i] = p
            }

        default:
            break
        }
    }

    /// 25 Harp: string j's resting height.
    static func harpY(_ j: Int, _ L: DesignLayout) -> Double {
        L.y(252 + Double(j) * 21.5)
    }
}

/// Values every style's draw function gets for one frame.
struct PadInfo {
    /// Where the pad points (intensity rank, brightness rank), eased.
    var point: (Double, Double)
    /// The playing song's own spot, when known.
    var song: (Double, Double)?
    /// How much of the library sits under each dot, row 0 at the top.
    var density: [Double]
    var cols: Int, rows: Int
    var holding: Bool
}

struct DesignFrame {
    /// The frame's timestamp. Everything else that moves lives in `s`, a
    /// class SwiftUI can't see into: without a value that changes every
    /// frame, SwiftUI decides the Canvas is unchanged and skips redrawing it.
    let t: Double
    let s: DesignState
    /// The design space (402 × 874 on a phone, the screen elsewhere).
    let L: DesignLayout
    let v: Double
    let live: Bool
    let source: String
    let title: String
    let artist: String

    var inten: Double { max(0, (v - 0.45) / 0.55) }
    /// A plain chill → intense level for the slider, e.g. "●●●○○".
    var pips: String {
        let n = max(1, min(5, Int((v * 5).rounded(.up))))
        return String(repeating: "●", count: n) + String(repeating: "○", count: 5 - n)
    }
    var top: Double { live ? max(0, (v - 0.85) / 0.15) : 0 }
    /// Beat hit: jumps to 1 on each beat and decays fast; every 4th beat
    /// hits hardest (the downbeat is estimated when the song has no beat grid).
    var pulse: Double {
        guard live && playing else { return 0 }
        let accent = Int(floor(s.beat)).isMultiple(of: 4) ? 1 : 0.72
        return pow(1 - fract(s.beat), 6) * accent
    }
    var dropK: Double { live ? min(1, (s.time - s.drop) / 0.6) : 1 }
    let playing: Bool
    /// false when a scene is drawn inside Adaptive (which draws its own labels).
    var chrome = true
    /// Dot Grid's two-axis pad, when that style is showing.
    var pad: PadInfo? = nil
    /// 06 only: pre-rendered type (made on the main thread).
    var bigType: BigTypeAssets? = nil
}
