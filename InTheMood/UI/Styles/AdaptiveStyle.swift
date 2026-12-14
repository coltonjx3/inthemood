import SwiftUI

/// The "Adaptive" style: one field of points drawn by one renderer with one
/// palette. A "look" is a formation — where each point wants to be, how big
/// and bright it is, and whether it joins its neighbour into a line. The
/// song's vibe (intensity × character) weights the nearest formations, and
/// every point travels toward the blended target at its own pace, so looks
/// flow into one another instead of dissolving.
enum AdaptiveMap {
    struct Formation {
        let name: String
        /// Intensity rank in your library (0 chill … 1 intense).
        let intensity: Double
        /// Character (0 electric/dark … 1 warm/organic).
        let character: Double
    }

    /// Order matters: it is the index used by `AdaptiveField.target`.
    static let formations: [Formation] = [
        Formation(name: "Surface", intensity: 0.18, character: 0.35),
        Formation(name: "Swarm", intensity: 0.28, character: 0.75),
        Formation(name: "Strings", intensity: 0.42, character: 0.97),
        Formation(name: "Lattice", intensity: 0.52, character: 0.15),
        Formation(name: "Band", intensity: 0.6, character: 0.7),
        Formation(name: "Ring", intensity: 0.72, character: 0.45),
        Formation(name: "Ribbon", intensity: 0.88, character: 0.75),
        Formation(name: "Tunnel", intensity: 0.92, character: 0.15),
    ]

    /// Weights over the formations for a point on the map: soft (Gaussian),
    /// trimmed to the nearest two, summing to 1. Narrow, so
    /// each look shows cleanly at its own spot and hybrids live in between.
    static func weights(_ p: (Double, Double)) -> [Double] {
        var w = formations.map { f -> Double in
            let di = p.0 - f.intensity, dc = (p.1 - f.character) * 0.8
            return exp(-(di * di + dc * dc) / (2 * 0.055 * 0.055))
        }
        let cut = w.sorted(by: >)[1]
        for i in w.indices where w[i] < cut { w[i] = 0 }
        let total = max(w.reduce(0, +), 1e-9)
        return w.map { $0 / total }
    }

    static func nearestName(_ p: (Double, Double)) -> String {
        let w = weights(p)
        return formations[w.indices.max { w[$0] < w[$1] }!].name
    }

    /// One palette for the whole field: cool → hot with intensity, nudged
    /// warm or cool by character. The background stays dark throughout.
    static func palette(_ p: (Double, Double)) -> (bg: RGB, ac: RGB) {
        let i = min(max(p.0, 0), 1), c = min(max(p.1, 0), 1)
        func mix(_ a: RGB, _ b: RGB, _ t: Double) -> RGB {
            (a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t, a.2 + (b.2 - a.2) * t)
        }
        // Corners: (chill, cool) (chill, warm) (intense, cool) (intense, warm)
        let bg = mix(mix((8, 36, 62), (44, 32, 12), c), mix((40, 10, 64), (66, 16, 8), c), i)
        let ac = mix(mix((90, 220, 245), (255, 214, 110), c), mix((176, 110, 255), (255, 96, 52), c), i)
        return (bg, ac)
    }
}

/// The points and their motion. Lives in `DesignState`; updated once a frame.
final class AdaptiveField {
    static let count = 320
    private static let n = Double(count)

    var x = [Double](repeating: 201, count: count), y = [Double](repeating: 437, count: count)
    var r = [Double](repeating: 1, count: count), b = [Double](repeating: 0.5, count: count)
    var link = [Double](repeating: 0, count: count)
    /// Smoothed formation weights.
    var weights = [Double](repeating: 0, count: AdaptiveMap.formations.count)
    private var started = false
    /// Pace varies smoothly along the field (first points move first), so
    /// neighbours on a line stay together and a change flows along it.
    private let pace: [Double] = (0..<count).map { 4.4 - 3.0 * Double($0) / Double(count - 1) }
    /// Each point's own copy of the formation weights, lagging the field's
    /// by its pace: points cross over one by one, so a change travels.
    private var pw = [Double](repeating: 0, count: count * AdaptiveMap.formations.count)
    /// Where Ring and Tunnel are centred: the finger while held, else the middle.
    private var cx = 201.0, cy = 420.0
    /// Strings' vibration amplitudes.
    private var amps = [Double](repeating: 0, count: 16)
    private var lastBeat = 0, lastFy = 437.0

    private struct Ctx {
        let t, mt, beat, pulse, v, inten, fx, fy, press, phase, cx, cy: Double
        let held: Bool
        /// The design space; line formations span its width, round ones keep their shape.
        let L: DesignLayout
        /// How much further than on a phone loose formations spread sideways.
        var spread: Double { L.wide ? max(1, (L.w / 2 - 60) / 240) : 1 }
    }

    func update(_ s: DesignState, dt: Double, v: Double, playing: Bool, live: Bool) {
        // Weights: quick while sliding, unhurried when a song settles.
        let wanted = AdaptiveMap.weights(s.mapPoint)
        if !started { weights = wanted }
        let wk = live ? min(1, dt * (s.mapFast ? 7 : 2.5)) : 1
        for k in weights.indices { weights[k] += (wanted[k] - weights[k]) * wk }
        let total = max(weights.reduce(0, +), 1e-9)
        let w = weights.map { $0 / total }

        let held = s.press > 0.5
        let follow = min(1, dt * 7)
        let L = s.L
        if !started { cx = L.cx; cy = L.y(420) }
        cx += ((held ? s.fx : L.cx) - cx) * follow
        cy += ((held ? s.fy : L.y(420)) - cy) * follow

        let pulse = live && playing ? pow(1 - fract(s.beat), 6) * (Int(floor(s.beat)).isMultiple(of: 4) ? 1 : 0.72) : 0
        let inten = max(0, (v - 0.45) / 0.55)

        // Strings ring on the beat and when the finger crosses them.
        let decay = exp(-dt * 2.6)
        let whole = Int(floor(s.beat))
        for j in amps.indices {
            amps[j] *= decay
            let sy = L.y(200 + Double(j) * 30)
            if held && (lastFy - sy) * (s.fy - sy) < 0 { amps[j] = min(22, amps[j] + 9 + abs(s.fvy) * 0.01) }
            if live && playing && whole != lastBeat && ((j + whole) % 3 == 0 || inten > 0.7) {
                amps[j] = min(22, amps[j] + 2.5 + 8 * inten)
            }
        }
        lastBeat = whole; lastFy = s.fy

        let c = Ctx(t: s.time, mt: s.mt, beat: s.beat, pulse: pulse, v: v, inten: inten,
                    fx: s.fx, fy: s.fy, press: s.press, phase: s.phase, cx: cx, cy: cy,
                    held: held, L: L)
        let F = w.count
        for i in 0..<Self.count {
            let base = i * F
            var sum = 0.0
            let k = !started || !live ? 1 : min(1, dt * pace[i] * (s.mapFast ? 2.2 : 1))
            for f in 0..<F {
                pw[base + f] += (w[f] - pw[base + f]) * k
                if pw[base + f] < 0.003 { pw[base + f] = 0 }
                sum += pw[base + f]
            }
            sum = max(sum, 1e-9)
            var tx = 0.0, ty = 0.0, tr = 0.0, tb = 0.0, tl = 0.0
            for f in 0..<F where pw[base + f] > 0 {
                let wf = pw[base + f] / sum
                let p = target(f, i, c)
                tx += p.0 * wf; ty += p.1 * wf; tr += p.2 * wf; tb += p.3 * wf; tl += p.4 * wf
            }
            x[i] = tx; y[i] = ty; r[i] = tr; b[i] = tb; link[i] = tl
        }
        started = true
    }

    /// Formation k's wish for point i: (x, y, radius, brightness, link to i+1).
    private func target(_ k: Int, _ i: Int, _ c: Ctx) -> (Double, Double, Double, Double, Double) {
        let di = Double(i), u = di / (Self.n - 1), tw = Double.pi * 2
        let L = c.L, W = L.w, mx = L.cx, my = L.h / 2
        switch k {
        case 0: // Surface: wave lines that swell on the beat and part round the finger
            let line = Double(i / 40), col = Double(i % 40)
            let x = -10 + col * (W + 20) / 39, y0 = L.y(150 + line * 82)
            let dc = hypot(x - mx, y0 - my)
            var dy = (2 + 6 * c.inten) * sin(x * 0.02 + c.mt * 1.6 + line * 0.9)
                + (6 + 16 * c.inten) * (0.4 + 0.6 * c.pulse) * sin(dc * 0.045 - c.beat * tw) * exp(-dc / 260)
            let d2 = (x - c.fx) * (x - c.fx) + (y0 - c.fy) * (y0 - c.fy)
            dy += (y0 > c.fy ? 1 : -1) * 32 * exp(-d2 / 6000) * c.press
            return (x, y0 + dy, 1.1, 0.75, i % 40 < 39 ? 1 : 0)

        case 1: // Swarm: drifting fireflies that gather round the finger
            let dir: Double = i % 2 == 0 ? 1 : -1
            let ang = di * 2.399 + c.mt * (0.35 + rnd(di) * 0.8) * dir
            let ox = c.held ? c.fx : mx, oy = c.held ? c.fy : L.y(430)
            var rad = c.held ? 18 + rnd(di + 50) * 95 : 60 + rnd(di + 90) * 180
            rad *= 1 + 0.16 * c.pulse
            let rx = c.held ? 1 : c.spread, ry = c.held ? 1 : L.k
            let twinkle = 0.55 + 0.45 * sin(c.t * (1.5 + rnd(di) * 3) + di)
            return (ox + cos(ang) * rad * rx + sin(c.t * 1.3 + di) * 5, oy + sin(ang) * rad * 1.1 * ry,
                    1.4 + 2.2 * rnd(di + 3) + c.pulse, twinkle, 0)

        case 2: // Strings: horizontal strings that ring when crossed and on the beat
            let s = i / 20, p = Double(i % 20)
            let x = -10 + p * (W + 20) / 19, y0 = L.y(200 + Double(s) * 30)
            let disp = amps[s] * sin(p / 19 * .pi) * sin(c.t * (30 + Double(s) * 2) + Double(s))
            return (x, y0 + disp, 0.9, 0.6 + 0.4 * min(1, amps[s] / 10), i % 20 < 19 ? 1 : 0)

        case 3: // Lattice: a grid that ripples from the centre on each beat
            // 16 × 20 on a phone; 20 × 16 on a wide screen, so the cells stay square-ish.
            let cols = L.wide ? 20 : 16, rows = AdaptiveField.count / cols
            let col = Double(i % cols), row = Double(i / cols)
            var x = 18 + col * (W - 36) / Double(cols - 1), y = L.y(120) + row * L.y(640) / Double(rows - 1)
            let dc = hypot(x - mx, y - my)
            let wave = pow(max(0, sin(dc * 0.03 - c.beat * tw)), 3) * (0.35 + 0.65 * c.inten)
            let dx = x - c.fx, dy = y - c.fy, d = max(hypot(dx, dy), 1)
            let gg = exp(-(d * d) / 9000) * c.press
            x += dx / d * 28 * gg; y += dy / d * 28 * gg
            return (x, y, 1.5 + 3 * wave + 3 * gg, 0.4 + 0.6 * max(wave, gg), 0)

        case 4: // Band: one thick waveform above the readout, pulled toward the finger
            let x = -10 + u * (W + 20), y0 = L.y(245)
            let A = (6 + 30 * c.inten) * (0.35 + 0.65 * c.pulse)
            let pull = (c.fy - y0) * exp(-((x - c.fx) * (x - c.fx)) / (2 * 110 * 110)) * c.press
            let y = y0 + pull + A * sin(.pi * (x + 10) / (W + 20)) * sin(x * 0.05 + c.mt * 3) * sin(x * 0.013 - c.mt)
            return (x, y, 1.3, 0.95, i < AdaptiveField.count - 1 ? 1 : 0)

        case 5: // Ring: the band's line closed into a circle, spiking on the beat.
            // Same point order as Band (starting at the left, over the top),
            // so Band ↔ Ring bends the line round instead of tangling it.
            let ang = .pi + u * tw + c.mt * 0.15
            let ry = c.cy - L.y(180) * (1 - c.press)          // above the readout unless held
            let R = 100 * L.k * (1 + 0.07 * c.pulse)
            let spike = (0.5 + 0.5 * sin(u * 44 * .pi + c.mt * 3)) * abs(sin(u * 7 * .pi + c.mt * 1.3))
            let rad = R + (6 + (16 + 44 * c.v) * (0.3 + 0.7 * c.pulse)) * L.k * spike
            return (c.cx + cos(ang) * rad, ry + sin(ang) * rad, 1.3, 0.95, i < AdaptiveField.count - 1 ? 1 : 0)

        case 6: // Ribbon: a fast neon ribbon led by the finger, throwing sparks
            // A wandering neon line whose head sits at the finger (or the middle).
            let ex = c.spread * L.k, ey = L.k
            func path(_ u: Double) -> (Double, Double) {
                ((150 * sin(c.mt * 1.1 + u * 4.2) + 40 * sin(c.mt * 2.3 + u * 9)) * ex,
                 (230 * sin(c.mt * 0.7 + u * 3.1 + 1) + 30 * sin(c.mt * 1.9 + u * 7)) * ey)
            }
            let sparks = 60, line = AdaptiveField.count - sparks
            if i >= line {
                // Sparks thrown off along the ribbon, flung out on the beat.
                let su = rnd(di) * 0.6, p = path(su), h = path(0), a = rnd(di + 7) * tw
                let out = 8 + 34 * c.pulse * (0.4 + rnd(di + 3))
                return (c.cx + (p.0 - h.0) * 0.9 + cos(a) * out, c.cy + (p.1 - h.1) * 0.9 + sin(a) * out,
                        1 + 1.4 * c.pulse, 0.9, 0)
            }
            let lu = di / Double(line - 1), p = path(lu), h = path(0)
            return (c.cx + (p.0 - h.0) * 0.9, c.cy + (p.1 - h.1) * 0.9, 1.3, 1, i < line - 1 ? 1 : 0)

        default: // Tunnel: hexagon rings rushing outward from a vanishing point
            let ring = Double(i / 40), col = Double(i % 40)
            let z = fract((ring + c.phase * 0.55) / 8)
            let ang = col / 40 * tw + z * 0.9 + c.mt * 0.1
            let sector = Double.pi / 3
            let hex = 1 / cos(ang.truncatingRemainder(dividingBy: sector) - sector / 2)
            let reach = L.legacy ? 1 : max(1, hypot(L.w, L.h) / hypot(Design.width, Design.height))
            let rad = (14 + z * z * 520 * reach) * hex * (1 + 0.06 * c.pulse)
            return (c.cx + cos(ang) * rad, c.cy + sin(ang) * rad, 0.7 + 2 * z, 0.15 + z * (0.6 + 0.4 * c.pulse),
                    i % 40 < 39 ? 1 : 0)
        }
    }
}

extension DesignStyles {
    static func adaptive(_ g: inout GraphicsContext, _ f: DesignFrame) {
        let s = f.s, field = s.field
        let pal = AdaptiveMap.palette(s.mapPoint)
        let accent = rgb(pal.ac), pulse = f.pulse

        g.radialBackground(f.L, center: CGPoint(x: f.L.cx, y: 0.47 * f.L.h),
                           inner: rgb(pal.bg), outer: hex(0x030306), at: 0.95)
        g.glowDot(s.fx, s.fy, 120, rgb(pal.ac, 0.5), opacity: 0.4 * s.press)

        // Lines between linked neighbours (skipped while they're far apart mid-morph).
        var strong = Path(), soft = Path(), halos = Path(), dim = Path(), bright = Path()
        let n = AdaptiveField.count
        for i in 0..<n {
            let x = field.x[i], y = field.y[i]
            if i + 1 < n, field.link[i] > 0.6 {
                let nx = field.x[i + 1], ny = field.y[i + 1]
                if abs(nx - x) + abs(ny - y) < (field.link[i] > 0.9 ? 130 : 34) {
                    if field.link[i] > 0.8 { strong.segment(x, y, nx, ny) } else { soft.segment(x, y, nx, ny) }
                }
            }
            let rr = field.r[i] * (1 - 0.6 * field.link[i])
            if field.link[i] < 0.6 { halos.circle(x, y, rr * 3.2) }
            if field.b[i] > 0.7 { bright.circle(x, y, rr) } else { dim.circle(x, y, rr) }
        }
        let width = 1.3 + 2.4 * f.inten + 1.2 * pulse
        g.drawLayer { l in
            l.addFilter(.shadow(color: accent.opacity(0.7), radius: 3 + 5 * f.inten + 4 * pulse))
            l.stroke(soft, accent.opacity(0.45), width * 0.8)
            l.stroke(strong, accent, width)
        }
        g.fill(halos, accent.opacity(0.14 + 0.1 * pulse))
        g.fill(dim, accent.opacity(0.75))
        g.fill(bright, Color.white.opacity(0.95))
        flash(g, f, accent.opacity(0.06 * pulse * (0.4 + 0.6 * f.inten)))

        // Labels.
        var c = g
        c.addFilter(.shadow(color: .black.opacity(0.5), radius: 6))
        sourceLabel(c, f)
        // Kept at the board's proportion everywhere (not raised to 42%), so the
        // band and ring above it have room.
        let top = f.L.y(372)
        number(c, f, font: .system(size: 96, weight: .bold, design: .rounded), size: 96, color: .white,
               centered: true, y: top, mood: VibeTheme(f.v).descriptor,
               scale: 1 + 0.05 * pulse * (0.4 + 0.6 * f.inten), tracking: -0.02, placed: true)
        c.text(Text(AdaptiveMap.nearestName(s.mapPoint).uppercased()).font(.system(size: 11, weight: .semibold))
                .tracking(2.2).foregroundStyle(.white.opacity(0.7)), f.L.cx, top + 96 * 0.95 + 30, anchor: .top)
        hint(c, f)
        track(c, f, shadow: true)
        fingerRing(c, f)
    }
}
