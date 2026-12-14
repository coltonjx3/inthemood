import SwiftUI

// Beat visualizers 21–30, ported from the prototype boards.

extension DesignStyles {

    // MARK: 21 Visualizer

    static func visualizer(_ g: inout GraphicsContext, _ f: DesignFrame) {
        let s = f.s, v = f.v, inten = f.inten, pulse = f.pulse, dropK = f.dropK
        let BG: [RGB] = [(8, 16, 34), (20, 12, 44), (38, 8, 30), (42, 12, 6)]
        let AC: [RGB] = [(90, 210, 225), (130, 140, 255), (214, 110, 255), (255, 84, 150), (255, 132, 48)]
        let accent = col(AC, v), ink = hex(0xF4F2FF)
        let cx = s.ox, cy = s.oy
        let breath = f.live ? 0.5 + 0.5 * sin(s.time * 1.4) : 0.5
        let th = pulse * (0.3 + 0.7 * inten) + 0.25 * breath * (1 - inten) + (1 - dropK) * 0.9
        let sc = (1 + 0.14 * th) * (1 - 0.08 * s.grip)
        let R = 86 * sc, w = 0.3 + 0.7 * inten, r0 = R + 14
        let mood = v < 0.2 ? "Drift" : v < 0.45 ? "Easy" : v < 0.7 ? "Groove" : v < 0.9 ? "Hype" : "Peak"

        g.radialBackground(center: CGPoint(x: 201, y: 0.46 * Design.height), inner: col(BG, v), outer: hex(0x04040A), at: 0.92)
        // Halo
        g.glowDot(cx, cy, 260 * (0.86 + 0.22 * th + 0.2 * inten), col(AC, v, 0.55), opacity: 0.3 + 0.35 * inten + 0.3 * th)

        var c = g
        shake(&c, f)

        // History of the orb, for ghosts and tail
        func at(_ age: Double) -> (Double, Double, Double) {
            var best = s.oh.first ?? (cx, cy, s.time)
            for h in s.oh { if s.time - h.2 >= age { best = h } else { break } }
            return best
        }
        let g1 = at(0.1), g2 = at(0.22)
        let sp = min(1, hypot(cx - g2.0, cy - g2.1) / 60)

        var bars = Path(), echo = Path(), ghost1 = Path(), ghost2 = Path(), dots = Path()
        let N = 72
        for i in 0..<N {
            let k = Double(i <= N / 2 ? i : N - i)
            let a = Double(i) / Double(N) * .pi * 2 - .pi / 2, ca = cos(a), sa = sin(a)
            let slow = 0.5 + 0.5 * sin(k * 0.45 + s.time * 1.2)
            let fast = abs(sin(k * 1.7 + s.time * 2.3) * cos(k * 0.61 - s.time * 1.7))
            let len = 5 + (10 + 64 * v) * ((1 - w) * slow * 0.6 + w * (0.25 + 0.75 * pulse) * fast) + (1 - dropK) * 30
            bars.segment(cx + r0 * ca, cy + r0 * sa, cx + (r0 + len) * ca, cy + (r0 + len) * sa)
            echo.segment(cx + (r0 + len + 9) * ca, cy + (r0 + len + 9) * sa,
                         cx + (r0 + len * 1.6 + 12) * ca, cy + (r0 + len * 1.6 + 12) * sa)
            if sp > 0.05 && i % 2 == 0 {
                ghost1.segment(g1.0 + r0 * ca, g1.1 + r0 * sa, g1.0 + (r0 + len) * ca, g1.1 + (r0 + len) * sa)
                ghost2.segment(g2.0 + r0 * ca, g2.1 + r0 * sa, g2.0 + (r0 + len) * ca, g2.1 + (r0 + len) * sa)
            }
        }
        for i in 0..<30 {
            let di = Double(i)
            let a = di * 2.399
            let fr = fract(di * 0.137 + s.phase * 0.2 * (1 + Double(i % 3) * 0.35))
            let r = 120 + fr * 400
            dots.circle(cx + cos(a) * r, cy + sin(a) * r, 1 + 3.4 * fr)
        }
        c.fill(dots, accent.opacity(0.22 + 0.6 * inten))

        // Soft tail
        if sp > 0.05 {
            let H = s.oh.map { (CGPoint(x: $0.0, y: $0.1), s.time - $0.2) }
            func seg(_ a0: Double, _ a1: Double) -> Path {
                var p = Path()
                p.smooth(H.filter { $0.1 >= a0 - 0.03 && $0.1 <= a1 + 0.03 }.map(\.0))
                return p
            }
            c.stroke(seg(0.5, 0.95), accent.opacity(0.12), 16)
            c.stroke(seg(0.2, 0.5), accent.opacity(0.14), 44)
            c.stroke(seg(0, 0.2), accent.opacity(0.16), 90)
        }

        // Beat rings + drop ring
        for i in 0..<3 {
            let fr = fract(s.beat + Double(i) / 3)
            let k = 1 + 2.6 * fr
            var p = Path(); p.circle(cx, cy, 109 * k)
            c.stroke(p, accent.opacity((1 - fr) * (0.12 + 0.7 * inten)), 2 * k)
        }
        if dropK < 1 {
            let k = 1 + 3.4 * dropK
            var p = Path(); p.circle(cx, cy, 109 * k)
            c.stroke(p, .white.opacity(1 - dropK), 2 * k)
        }

        // Tempo rail beside the finger while holding
        if s.grip > 0.01 {
            var r = c
            r.opacity = s.grip
            let rx = s.side == 1 ? 318.0 : 14.0
            let ry = max(150, min(486, s.ay - (1 - s.t0) * 250))
            r.translateBy(x: rx, y: ry)
            r.fill(Path(roundedRect: CGRect(x: s.side == 1 ? 60 : 8, y: 0, width: 2, height: 250), cornerRadius: 1), ink.opacity(0.55))
            for (i, n) in [180, 150, 120, 90, 60].enumerated() {
                let y = Double(i) * 62.5
                r.fill(Path(CGRect(x: s.side == 1 ? 52 : 8, y: y - 1, width: 10, height: 2)), ink.opacity(0.8))
                r.draw(Text("\(n)").font(.system(size: 12, weight: .semibold)).foregroundStyle(ink.opacity(0.85)),
                       at: CGPoint(x: s.side == 1 ? 44 : 26, y: y), anchor: s.side == 1 ? .trailing : .leading)
            }
            var dot = Path(); dot.circle(s.side == 1 ? 61 : 9, (1 - v) * 250, 7)
            var dl = r; dl.addFilter(.shadow(color: accent, radius: 7))
            dl.fill(dot, accent)
            r.stroke(dot, ink.opacity(0.9), 2)
        }

        // Bars with glow
        c.drawLayer { l in
            l.addFilter(.shadow(color: col(AC, v, 0.8), radius: (3 + 10 * inten + 6 * pulse * inten) / 2))
            if sp > 0.05 {
                l.stroke(ghost2, accent.opacity(0.22 * sp), 3)
                l.stroke(ghost1, accent.opacity(0.42 * sp), 4)
            }
            l.stroke(echo, accent.opacity(0.3), 2)
            l.stroke(bars, accent, 4.5)
        }

        // Orb
        let deep = col(AC.map { ($0.0 * 0.42, $0.1 * 0.42, $0.2 * 0.42) }, v)
        let orbR = 86 * sc
        var orb = Path(); orb.circle(cx, cy, orbR)
        c.drawLayer { l in
            l.addFilter(.shadow(color: col(AC, v, 0.45 + 0.4 * inten), radius: (30 + 60 * inten + 50 * th) / 2))
            l.fill(orb, accent)
        }
        let hl = CGPoint(x: cx - orbR + 0.36 * 2 * orbR, y: cy - orbR + 0.30 * 2 * orbR)
        c.fill(orb, with: .radialGradient(Gradient(stops: [.init(color: .white.opacity(0.96), location: 0),
                                                           .init(color: accent, location: 0.44),
                                                           .init(color: deep, location: 1)]),
                                          center: hl, startRadius: 0, endRadius: 1.9 * orbR))
        if s.grip > 0.01 {
            var ring = Path(); ring.circle(cx, cy, orbR + 5 * s.grip)
            c.stroke(ring, ink.opacity(0.22 * s.grip), 10 * s.grip)
        }
        var o = c
        o.translateBy(x: cx, y: cy); o.scaleBy(x: sc, y: sc)
        let dark = hex(0x0B0A18)
        o.draw(Text(f.bpmText).font(.system(size: 56, weight: .heavy)).monospacedDigit().tracking(-1.7).foregroundStyle(dark),
               at: CGPoint(x: 0, y: -8), anchor: .center)
        o.draw(Text("BPM").font(.system(size: 11, weight: .semibold)).tracking(2.2).foregroundStyle(dark),
               at: CGPoint(x: 0, y: 28), anchor: .center)

        // Resting labels, and the readout while holding
        c.text(Text(mood.uppercased()).font(.system(size: 22, weight: .heavy)).tracking(6.6).foregroundStyle(accent),
               201, 632, anchor: .top, opacity: 1 - s.grip)
        c.text(Text("Press and hold anywhere, then slide up or down").font(.system(size: 13)).foregroundStyle(ink.opacity(0.8)),
               201, 668, anchor: .top, opacity: 1 - s.grip)
        sourceLabel(c, f, ink: ink)
        c.text(Text(f.bpmText).font(.system(size: 44, weight: .heavy)).monospacedDigit().tracking(-1.3).foregroundStyle(accent),
               378, 56, anchor: .topTrailing, opacity: s.grip)
        c.text(Text(mood.uppercased()).font(.system(size: 11, weight: .semibold)).tracking(2).foregroundStyle(ink),
               378, 108, anchor: .topTrailing, opacity: s.grip)
        track(c, f, ink: ink)

        flash(g, col(AC, v, 0.1 * pulse * inten + 0.14 * (1 - dropK)))
    }

    // MARK: 22 Water

    static func water(_ g: inout GraphicsContext, _ f: DesignFrame) {
        let s = f.s, v = f.v, inten = f.inten, pulse = f.pulse
        let BG: [RGB] = [(5, 30, 46), (4, 36, 70), (10, 30, 92)]
        let AC: [RGB] = [(130, 226, 224), (104, 204, 255), (220, 246, 255)]
        let accent = col(AC, v)
        let mood = v < 0.2 ? "Still" : v < 0.45 ? "Drifting" : v < 0.7 ? "Flowing" : v < 0.9 ? "Rapids" : "Storm"

        g.fill(fullRect, with: .linearGradient(Gradient(colors: [col(BG, v), hex(0x020D18)]),
                                               startPoint: .zero, endPoint: CGPoint(x: 0, y: Design.height)))
        var c = g
        shake(&c, f)
        c.fill(fullRect, with: .radialGradient(
            Gradient(stops: [.init(color: col(AC, v, 0.2 + 0.2 * inten + 0.12 * pulse), location: 0),
                             .init(color: .clear, location: 0.62)]),
            center: CGPoint(x: 201, y: -87), startRadius: 0, endRadius: 982))
        c.glowDot(s.fx, s.fy, 110, .white.opacity(0.5), opacity: 0.55 * s.press)

        // Water lines bent by the beat and by the finger's wake
        let T = s.trail.filter { s.time - $0.t < 0.9 }
        let env = 0.4 + 0.6 * pulse, tw = Double.pi * 2
        var L = [Path(), Path()]
        for j in 0..<15 {
            let y0 = 70 + Double(j) * 52
            var pts: [CGPoint] = []
            for i in 0...16 {
                let x = -7 + Double(i) * 26
                let dc = hypot(x - 201, y0 - 437)
                let dy = (1.5 + 5 * inten) * sin(x * 0.022 + s.time * (0.8 + 1.6 * v) + Double(j) * 0.9)
                    + (4 + 16 * inten) * env * sin(dc * 0.045 - s.beat * tw) * exp(-dc / 260)
                var fd = 0.0
                for p in T {
                    let a = s.time - p.t, dx = x - p.x, dq = y0 - p.y
                    fd += exp(-(dx * dx + dq * dq) / 9000) * exp(-a * 2.6) * p.vy * 0.02 * cos(a * 9)
                }
                let d2 = (x - s.fx) * (x - s.fx) + (y0 - s.fy) * (y0 - s.fy)
                fd += (y0 > s.fy ? 1 : -1) * 26 * exp(-d2 / 7200) * s.press
                pts.append(CGPoint(x: x, y: y0 + dy + max(-58, min(58, fd))))
            }
            L[j % 2].smooth(pts)
        }
        var R = [Path(), Path(), Path()]
        for r in s.rip {
            let a = s.time - r.2
            if a < 1.5 { R[a < 0.4 ? 0 : a < 0.9 ? 1 : 2].circle(r.0, r.1, 10 + a * 80) }
        }
        let W = s.trail.filter { s.time - $0.t < 0.8 }
        var wake = Path()
        wake.smooth(W.map { p in let a = s.time - p.t; return CGPoint(x: p.x - 10 - a * 90 - sin(a * 14) * 4, y: p.y) })
        wake.smooth(W.map { p in let a = s.time - p.t; return CGPoint(x: p.x + 10 + a * 90 + sin(a * 14) * 4, y: p.y) })
        var bub = Path()
        for b in s.bub {
            let a = s.time - b.2
            if a < 1.6 { bub.circle(b.0 + sin(a * 5 + b.4) * 6, b.1 - a * 60 - a * a * 20, b.3 * (1 - a / 2)) }
        }
        if f.live {
            for i in 0..<3 {
                let fr = fract(s.beat + Double(i) / 3)
                if i == 0 || inten > 0.1 { R[fr < 0.33 ? 0 : fr < 0.66 ? 1 : 2].circle(201, 437, 40 + fr * (180 + 220 * inten)) }
            }
        }
        c.stroke(L[1], accent.opacity(0.45), 1.4)
        c.stroke(L[0], accent.opacity(0.95), 1.8)
        c.stroke(wake, .white.opacity(0.55 * min(1, hypot(s.fvx, s.fvy) / 250)), 2.2)
        c.stroke(bub, .white.opacity(0.7), 1.4)
        c.stroke(R[2], .white.opacity(0.16), 1.2)
        c.stroke(R[1], .white.opacity(0.32), 1.5)
        c.stroke(R[0], .white.opacity(0.6), 2)
        fingerRing(c, f)
        sourceLabel(c, f)
        number(c, f, font: .system(size: 112, weight: .light), size: 112, color: .white, centered: true, y: 372,
               mood: mood, glow: Color(.sRGB, red: 0, green: 20 / 255, blue: 40 / 255, opacity: 0.6), glowRadius: 12,
               scale: 1 + 0.04 * pulse * inten,
               dy: (f.live ? sin(s.time * 1.2) * 4 : 0) + pulse * inten * 5, tracking: -0.03)
        hint(c, f)
        track(c, f)
    }

    // MARK: 23 Neon Trail

    static func neonTrail(_ g: inout GraphicsContext, _ f: DesignFrame) {
        let s = f.s, v = f.v, inten = f.inten, pulse = f.pulse, dropK = f.dropK
        let BG: [RGB] = [(8, 14, 30), (18, 10, 40), (34, 6, 30), (36, 14, 4)]
        let AC: [RGB] = [(90, 220, 255), (150, 130, 255), (255, 80, 190), (255, 210, 90)]
        let accent = col(AC, v), w = 0.3 + 0.7 * inten
        let mood = v < 0.2 ? "Glow" : v < 0.45 ? "Flow" : v < 0.7 ? "Bright" : v < 0.9 ? "Blaze" : "Overload"

        g.radialBackground(center: CGPoint(x: 201, y: 437), inner: col(BG, v), outer: hex(0x030208), at: 0.92)
        var c = g
        shake(&c, f)
        c.fill(Path(CGRect(x: 0, y: 436, width: Design.width, height: 2)), accent.opacity(0.25))
        var bars = Path()
        for i in 0..<30 {
            let k = abs(Double(i) - 14.5), x = 12 + Double(i) * 13
            let slow = 0.5 + 0.5 * sin(k * 0.5 + s.time * 1.2)
            let fast = abs(sin(k * 1.7 + s.time * 2.3) * cos(k * 0.61 - s.time * 1.7))
            let h = 3 + (12 + 150 * v) * ((1 - w) * slow * 0.5 + w * (0.2 + 0.8 * pulse) * fast) * (1 - k / 26) + (1 - dropK) * 40
            bars.segment(x, 437 - h, x, 437 + h)
        }
        c.stroke(bars, accent.opacity(0.55 + 0.45 * inten), 8)

        let T = s.trail.filter { s.time - $0.t < 1.0 }.map { (CGPoint(x: $0.x, y: $0.y), s.time - $0.t) }
        func seg(_ a0: Double, _ a1: Double) -> Path {
            var p = Path(); p.smooth(T.filter { $0.1 >= a0 - 0.04 && $0.1 <= a1 + 0.04 }.map(\.0)); return p
        }
        var S = [Path(), Path()]
        for sp in s.sparks {
            let a = s.time - sp.4
            if a < 0.7 { S[a < 0.3 ? 0 : 1].circle(sp.0 + sp.2 * a, sp.1 + sp.3 * a + 420 * a * a, sp.5 * (1 - a / 0.7) + 0.6) }
        }
        c.drawLayer { l in
            l.addFilter(.shadow(color: accent, radius: (8 + 12 * inten) / 2))
            l.stroke(seg(0.55, 1.0), accent.opacity(0.5), 4)
            l.stroke(seg(0.2, 0.55), accent.opacity(0.85), 9)
            l.stroke(seg(0, 0.2), .white, 14)
            l.fill(S[1], accent.opacity(0.55))
            l.fill(S[0], .white)
        }
        fingerRing(c, f)
        sourceLabel(c, f)
        number(c, f, font: .system(size: 96, weight: .heavy), size: 96, color: accent, centered: false, y: 104,
               mood: mood, glow: col(AC, v, 0.7), glowRadius: (10 + 30 * inten + 20 * pulse * inten) / 2,
               scale: 1 + 0.05 * pulse * (0.3 + inten), tracking: -0.04)
        hint(c, f)
        track(c, f)
        flash(g, col(AC, v, 0.1 * pulse * inten + 0.12 * (1 - dropK)))
    }

    // MARK: 24 Plasma

    static func plasma(_ g: inout GraphicsContext, _ f: DesignFrame) {
        let s = f.s, v = f.v, inten = f.inten, pulse = f.pulse, dropK = f.dropK
        let BG: [RGB] = [(14, 10, 40), (30, 8, 44), (34, 10, 10)]
        let AC: [RGB] = [(150, 130, 255), (255, 96, 224), (255, 176, 96)]
        let accent = col(AC, v), cx = 201.0, cy = 420.0
        let mood = v < 0.2 ? "Idle" : v < 0.45 ? "Charged" : v < 0.7 ? "Arcing" : v < 0.9 ? "Surging" : "Overload"
        let n = 3 + Int((4 * v).rounded()) + (dropK < 1 ? 2 : 0)
        let fdx = s.fx - cx, fdy = s.fy - cy, fd = max(hypot(fdx, fdy), 1), fr = min(fd, 176)
        let tx = cx + fdx / fd * fr, ty = cy + fdy / fd * fr
        let seedT = floor(s.time * 22)

        g.radialBackground(center: CGPoint(x: 201, y: 0.48 * Design.height), inner: col(BG, v), outer: hex(0x04030A), at: 0.9)
        var c = g
        shake(&c, f)
        var globe = Path(); globe.circle(cx, cy, 180)
        c.drawLayer { l in
            l.addFilter(.shadow(color: col(AC, v, 0.2 + 0.4 * inten), radius: (30 + 60 * inten + 30 * pulse * inten) / 2))
            l.fill(globe, with: .radialGradient(
                Gradient(stops: [.init(color: col(AC, v, 0.2 + 0.16 * inten + 0.12 * pulse), location: 0),
                                 .init(color: col(AC, v, 0.04), location: 0.72)]),
                center: CGPoint(x: cx, y: cy), startRadius: 0, endRadius: 254))
        }
        var arcs = Path()
        for i in 0..<min(n, 9) {
            let di = Double(i)
            let ang = di * 0.7 * .pi + sin(s.time * (0.5 + rnd(di) * 0.9) + di * 2) * 0.9 + s.time * 0.12 * (i % 2 == 1 ? 1 : -1)
            let wgt = (i % 3 == 0 ? 1 : i % 3 == 1 ? 0.8 : 0.12) * s.press
            let ex = cx + cos(ang) * 176, ey = cy + sin(ang) * 176
            let x1 = ex + (tx - ex) * wgt, y1 = ey + (ty - ey) * wgt
            let len = max(hypot(x1 - cx, y1 - cy), 1), nx = -(y1 - cy) / len, ny = (x1 - cx) / len
            let amp = (9 + 13 * inten) * (0.6 + 0.4 * pulse) * min(1, len / 120)
            for k in 0...9 {
                let u = Double(k) / 9
                let o = (k == 0 || k == 9) ? 0
                    : (rnd(di * 31 + Double(k) * 7 + seedT * 13) - 0.5) * 2 * amp * sin(.pi * u) + sin(u * 9 + s.time * 6 + di) * 4
                let p = CGPoint(x: cx + (x1 - cx) * u + nx * o, y: cy + (y1 - cy) * u + ny * o)
                if k == 0 { arcs.move(to: p) } else { arcs.addLine(to: p) }
            }
        }
        c.drawLayer { l in
            l.addFilter(.shadow(color: accent, radius: (5 + 9 * inten + 5 * pulse) / 2))
            l.stroke(arcs, accent.opacity(0.3 + 0.3 * pulse + 0.2 * inten), 7)
            l.stroke(arcs, .white, 2)
        }
        let coreR = 46 * (1 + 0.1 * pulse * (0.3 + inten) + (1 - dropK) * 0.4)
        var core = Path(); core.circle(cx, cy, coreR)
        c.drawLayer { l in
            l.addFilter(.shadow(color: accent, radius: (26 + 40 * inten + 40 * pulse) / 2))
            l.fill(core, with: .radialGradient(
                Gradient(stops: [.init(color: .white, location: 0), .init(color: accent, location: 0.55),
                                 .init(color: col(AC, v, 0.2), location: 1)]),
                center: CGPoint(x: cx - coreR * 0.2, y: cy - coreR * 0.3), startRadius: 0, endRadius: coreR * 1.5))
        }
        let touchR = 60 * (0.5 + 0.3 * inten + 0.2 * pulse)
        var touch = Path(); touch.circle(tx, ty, touchR)
        var tl = c; tl.opacity = s.press * (0.6 + 0.4 * pulse)
        tl.fill(touch, with: .radialGradient(
            Gradient(stops: [.init(color: .white, location: 0), .init(color: col(AC, v, 0.7), location: 0.3),
                             .init(color: .clear, location: 1)]),
            center: CGPoint(x: tx, y: ty), startRadius: 0, endRadius: touchR))
        c.fill(globe, with: .radialGradient(
            Gradient(stops: [.init(color: .white.opacity(0.16), location: 0), .init(color: .clear, location: 0.36)]),
            center: CGPoint(x: cx - 180 + 0.32 * 360, y: cy - 180 + 0.26 * 360), startRadius: 0, endRadius: 440))
        c.stroke(globe, .white.opacity(0.28), 1.5)

        fingerRing(c, f)
        sourceLabel(c, f)
        number(c, f, font: .system(size: 76, weight: .black).width(.expanded), size: 76, color: accent, centered: false,
               y: 104, mood: mood, glow: col(AC, v, 0.8), glowRadius: (8 + 22 * inten) / 2,
               scale: 1 + 0.04 * pulse * inten)
        hint(c, f)
        track(c, f, titleFont: .system(size: 20, weight: .bold).width(.expanded))
    }

    // MARK: 25 Harp

    static func harp(_ g: inout GraphicsContext, _ f: DesignFrame) {
        let s = f.s, v = f.v, inten = f.inten, pulse = f.pulse
        let BG: [RGB] = [(14, 24, 22), (30, 20, 14), (44, 10, 12)]
        let AC: [RGB] = [(232, 204, 146), (255, 176, 96), (255, 104, 84)]
        let accent = col(AC, v), dim = col(AC, v, 0.5)
        let mood = v < 0.2 ? "Lullaby" : v < 0.45 ? "Gentle" : v < 0.7 ? "Lively" : v < 0.9 ? "Fiery" : "Furioso"

        g.radialBackground(center: CGPoint(x: 201, y: 0.44 * Design.height), inner: col(BG, v), outer: hex(0x050606), at: 0.92)
        var c = g
        shake(&c, f)
        var G = [Path(), Path(), Path()]
        var lit = Path()
        for j in 0..<22 {
            let y = 252 + Double(j) * 21.5
            let held = s.press > 0.5 && abs(s.fy - y) < 10
            let a = s.amp[j] * sin(s.time * (34 + Double(21 - j) * 2.2) + Double(j))
            if held {
                lit.move(to: CGPoint(x: 0, y: y))
                lit.addLine(to: CGPoint(x: s.fx, y: s.fy))
                lit.addLine(to: CGPoint(x: 402, y: y))
            } else if s.amp[j] > 2 {
                lit.move(to: CGPoint(x: 0, y: y)); lit.addQuadCurve(to: CGPoint(x: 402, y: y), control: CGPoint(x: 201, y: y + 2 * a))
                lit.move(to: CGPoint(x: 0, y: y)); lit.addQuadCurve(to: CGPoint(x: 402, y: y), control: CGPoint(x: 201, y: y - 2 * a))
            } else {
                let b = j < 8 ? 0 : j < 15 ? 1 : 2
                G[b].move(to: CGPoint(x: 0, y: y)); G[b].addQuadCurve(to: CGPoint(x: 402, y: y), control: CGPoint(x: 201, y: y + 2 * a))
            }
        }
        c.stroke(G[0], dim, 1.2)
        c.stroke(G[1], dim, 2)
        c.stroke(G[2], dim, 3)
        c.drawLayer { l in
            l.addFilter(.shadow(color: accent, radius: (4 + 10 * inten) / 2))
            l.stroke(lit, accent, 2.6)
        }
        c.glowDot(s.fx, s.fy, 45, accent, opacity: 0.5 * s.press)
        fingerRing(c, f)
        sourceLabel(c, f)
        number(c, f, font: .system(size: 104, design: .serif), size: 104, color: accent, centered: false, y: 104,
               mood: mood, glow: .black.opacity(0.85), glowRadius: 13, scale: 1 + 0.04 * pulse * inten)
        hint(c, f)
        track(c, f, titleFont: .system(size: 27, design: .serif), shadow: true)
    }

    // MARK: 26 Dot Grid

    static func dotGrid(_ g: inout GraphicsContext, _ f: DesignFrame) {
        let s = f.s, v = f.v, inten = f.inten, pulse = f.pulse, dropK = f.dropK
        let BG: [RGB] = [(10, 22, 36), (26, 22, 12), (40, 8, 10)]
        let AC: [RGB] = [(140, 232, 204), (255, 220, 120), (255, 96, 96)]
        let mood = v < 0.2 ? "Calm" : v < 0.45 ? "Steady" : v < 0.7 ? "Pulsing" : v < 0.9 ? "Racing" : "Maxed"
        let tw = Double.pi * 2
        let lag = s.trail.count > 8 ? s.trail[s.trail.count - 8] : nil

        g.radialBackground(center: CGPoint(x: 201, y: 437), inner: col(BG, v), outer: hex(0x040507), at: 0.94)
        var c = g
        shake(&c, f)
        var D = [Path(), Path(), Path()]
        for j in 0..<21 {
            for i in 0..<11 {
                var x = 31 + Double(i) * 34, y = 97 + Double(j) * 34
                let dc = hypot(x - 201, y - 437)
                let wave = pow(max(0, sin(dc * 0.03 - s.beat * tw)), 3) * (0.35 + 0.65 * inten)
                    + (1 - dropK) * max(0, 1 - abs(dc - dropK * 520) / 60)
                let dx = x - s.fx, dy = y - s.fy, d = max(hypot(dx, dy), 1)
                let gg = exp(-(d * d) / 9800) * s.press
                var r = 2 + 3.6 * wave + 4.5 * gg
                x += dx / d * 30 * gg; y += dy / d * 30 * gg
                if let lag {
                    let lx = x - lag.x, ly = y - lag.y, ld = max(hypot(lx, ly), 1)
                    let lg = exp(-(ld * ld) / 5000) * s.press * min(1, abs(s.fvy) / 300)
                    x += lx / ld * 12 * lg; y += ly / ld * 12 * lg; r += 1.5 * lg
                }
                D[gg > 0.45 ? 2 : (wave > 0.45 || gg > 0.12) ? 1 : 0].circle(x, y, r)
            }
        }
        c.fill(D[0], col(AC, v, 0.42))
        c.fill(D[1], col(AC, v))
        c.fill(D[2], .white)
        fingerRing(c, f)
        sourceLabel(c, f)
        number(c, f, font: .system(size: 100, weight: .black), size: 100, color: .white, centered: false, y: 104,
               mood: mood, glow: .black.opacity(0.9), glowRadius: 12, scale: 1 + 0.05 * pulse * inten, tracking: -0.03)
        hint(c, f)
        track(c, f, titleFont: .system(size: 24, weight: .black), shadow: true)
    }

    // MARK: 27 Elastic

    static func elastic(_ g: inout GraphicsContext, _ f: DesignFrame) {
        let s = f.s, v = f.v, inten = f.inten, pulse = f.pulse
        let BG: [RGB] = [(245, 243, 236), (255, 226, 150), (255, 122, 86)]
        let AC: [RGB] = [(70, 112, 255), (232, 60, 40), (255, 255, 255)]
        let accent = col(AC, v), ink = hex(0x15120F)
        let mood = v < 0.2 ? "Slack" : v < 0.45 ? "Loose" : v < 0.7 ? "Taut" : v < 0.9 ? "Tight" : "Snapping"
        let A = (5 + 34 * inten) * (0.3 + 0.7 * pulse) + 3, sp = 2 + 6 * v

        func line(_ pull: Double, _ k: Double) -> [CGPoint] {
            var pts: [CGPoint] = []
            var x = -6.0
            while x <= 408 {
                let span = x < s.px ? s.px + 6 : 408 - s.px
                let sh = max(0, 1 - abs(x - s.px) / max(span, 1))
                let y = 437 + pull * sh + A * k * sin(.pi * (x + 6) / 414) * (1 - 0.75 * sh * s.press)
                    * sin(x * 0.09 + s.time * sp) * sin(x * 0.021 - s.time * 1.3)
                pts.append(CGPoint(x: x, y: y))
                x += 12
            }
            return pts
        }

        g.fill(fullRect, col(BG, v))
        var c = g
        shake(&c, f)
        var band = Path(); band.smooth(line(s.pull, 1))
        var fill = band
        fill.addLine(to: CGPoint(x: 408, y: 874)); fill.addLine(to: CGPoint(x: -6, y: 874)); fill.closeSubpath()
        var e1 = Path(); e1.smooth(line(s.p1, 1.4))
        var e2 = Path(); e2.smooth(line(s.p2, 1.9))
        c.fill(fill, accent.opacity(0.14))
        c.stroke(e2, accent.opacity(0.3), 3)
        c.stroke(e1, accent.opacity(0.6), 4)
        c.stroke(band, ink, 5 + 5 * inten + 2 * pulse * inten)
        var pins = Path(); pins.circle(4, 437, 9); pins.circle(398, 437, 9)
        c.fill(pins, ink)
        if s.press > 0.01 {
            var k = c; k.opacity = s.press
            let r = 13 * (1 + 0.3 * s.grip)
            var knot = Path(); knot.circle(s.px, 437 + s.pull, r + 6)
            k.fill(knot, accent)
            var inner = Path(); inner.circle(s.px, 437 + s.pull, r)
            k.fill(inner, ink)
        }
        fingerRing(c, f, ink: ink)
        sourceLabel(c, f, ink: ink)
        number(c, f, font: .system(size: 100, weight: .black).width(.expanded), size: 100, color: ink, centered: false,
               y: 104, mood: mood, scale: 1 + 0.04 * pulse * inten, tracking: -0.03, subInk: ink)
        hint(c, f, ink: ink)
        track(c, f, titleFont: .system(size: 24, weight: .black), ink: ink)
    }

    // MARK: 28 Tunnel

    static func tunnel(_ g: inout GraphicsContext, _ f: DesignFrame) {
        let s = f.s, v = f.v, inten = f.inten, pulse = f.pulse, dropK = f.dropK
        let BG: [RGB] = [(10, 12, 40), (24, 8, 44), (30, 4, 26), (16, 10, 2)]
        let AC: [RGB] = [(130, 160, 255), (200, 120, 255), (255, 80, 170), (255, 220, 80)]
        let accent = col(AC, v), near = col(AC, min(1, v + 0.12))
        let mood = v < 0.2 ? "Drift" : v < 0.45 ? "Glide" : v < 0.7 ? "Rush" : v < 0.9 ? "Dive" : "Freefall"
        let beatK = 1 + 0.08 * pulse * (0.3 + inten) + (1 - dropK) * 0.15

        g.radialBackground(center: CGPoint(x: s.vx, y: s.vy), inner: col(BG, v), outer: hex(0x030308), at: 0.85)
        var c = g
        shake(&c, f)
        c.glowDot(s.vx, s.vy, 150 * (0.5 + 0.4 * inten + 0.25 * pulse), col(AC, v, 0.5 + 0.3 * pulse))
        var H = [Path(), Path(), Path()]
        for k in 0..<14 {
            let z = fract((Double(k) + s.phase * 0.55) / 14)
            let R = (12 + 480 * z * z) * beatK, u = pow(z, 1.3)
            let cx = s.vx + (201 - s.vx) * u, cy = s.vy + (437 - s.vy) * u
            let rot = z * 0.9 + s.time * 0.1 + pulse * inten * 0.08
            let b = z < 0.36 ? 0 : z < 0.68 ? 1 : 2
            for sIdx in 0..<6 {
                let a = rot + Double(sIdx) * .pi / 3
                let p = CGPoint(x: cx + cos(a) * R, y: cy + sin(a) * R * 1.12)
                if sIdx == 0 { H[b].move(to: p) } else { H[b].addLine(to: p) }
            }
            H[b].closeSubpath()
        }
        var sl = Path()
        for i in 0..<16 {
            let a = Double(i) * 2.399, fr = fract(rnd(Double(i)) + s.phase * 0.7)
            let r1 = 30 + fr * fr * 420, r2 = r1 + 14 + (60 + 120 * inten) * fr
            sl.segment(s.vx + cos(a) * r1, s.vy + sin(a) * r1, s.vx + cos(a) * r2, s.vy + sin(a) * r2)
        }
        c.stroke(sl, .white.opacity(0.15 + 0.7 * inten), 1.4)
        c.stroke(H[0], accent.opacity(0.35), 1.5)
        c.stroke(H[1], accent.opacity(0.7), 2.6)
        c.stroke(H[2], near, 4.5)
        fingerRing(c, f)
        sourceLabel(c, f)
        number(c, f, font: .system(size: 100, weight: .heavy).italic(), size: 100, color: .white, centered: false,
               y: 104, mood: mood, glow: col(AC, v, 0.9), glowRadius: (8 + 24 * inten) / 2,
               scale: 1 + 0.05 * pulse * inten, tracking: -0.02)
        hint(c, f)
        track(c, f, titleFont: .system(size: 24, weight: .bold), shadow: true)
    }

    // MARK: 29 Fireflies

    static func fireflies(_ g: inout GraphicsContext, _ f: DesignFrame) {
        let s = f.s, v = f.v, inten = f.inten, pulse = f.pulse
        let BG: [RGB] = [(8, 24, 26), (24, 20, 10), (40, 10, 6)]
        let AC: [RGB] = [(214, 255, 150), (255, 214, 110), (255, 122, 60)]
        let accent = col(AC, v)
        let mood = v < 0.2 ? "Dusk" : v < 0.45 ? "Glow" : v < 0.7 ? "Dance" : v < 0.9 ? "Swirl" : "Wildfire"

        g.radialBackground(center: CGPoint(x: 201, y: 0.46 * Design.height), inner: col(BG, v), outer: hex(0x030706), at: 0.92)
        var c = g
        shake(&c, f)
        c.fill(Path(CGRect(x: 0, y: 574, width: Design.width, height: 300)), with: .linearGradient(
            Gradient(colors: [.clear, .black.opacity(0.55)]), startPoint: CGPoint(x: 0, y: 574), endPoint: CGPoint(x: 0, y: 874)))
        var halo = Path(), cores = Path(), tails = Path()
        for (i, p) in s.flies.enumerated() {
            let di = Double(i)
            let tw = 0.6 + 0.4 * sin(s.time * (2 + rnd(di) * 3) + di)
            halo.circle(p[0], p[1], (6 + 5 * rnd(di + 3)) * (0.8 + 0.5 * pulse) * tw)
            cores.circle(p[0], p[1], 1.6 + 1.6 * tw + pulse * inten)
            tails.segment(p[0], p[1], p[0] - p[2] * 0.045, p[1] - p[3] * 0.045)
        }
        c.fill(halo, accent.opacity(0.2 + 0.14 * inten + 0.12 * pulse))
        c.stroke(tails, accent.opacity(0.6), 1.6)
        c.fill(cores, hex(0xFFFBE6))
        fingerRing(c, f)
        sourceLabel(c, f)
        number(c, f, font: .system(size: 92, weight: .bold, design: .rounded), size: 92, color: accent, centered: true,
               y: 372, mood: mood, glow: col(AC, v, 0.6), glowRadius: (10 + 26 * inten + 16 * pulse * inten) / 2,
               scale: 1 + 0.05 * pulse * (0.3 + inten), tracking: -0.02)
        hint(c, f)
        track(c, f, titleFont: .system(size: 24, weight: .bold, design: .rounded))
    }

    // MARK: 30 Kaleidoscope

    static func kaleidoscope(_ g: inout GraphicsContext, _ f: DesignFrame) {
        let s = f.s, v = f.v, inten = f.inten, pulse = f.pulse, dropK = f.dropK
        let BG: [RGB] = [(6, 32, 36), (30, 12, 46), (46, 8, 22)]
        let AC: [RGB] = [(120, 230, 200), (250, 200, 110), (255, 92, 150)]
        let A2: [RGB] = [(250, 212, 130), (255, 120, 200), (255, 222, 120)]
        let accent = col(AC, v), second = col(A2, v)
        let cx = 201.0, cy = 412.0, tw = Double.pi * 2
        let th = pulse * (0.3 + 0.7 * inten) + (1 - dropK) * 0.8
        let mood = v < 0.2 ? "Bloom" : v < 0.45 ? "Unfold" : v < 0.7 ? "Spin" : v < 0.9 ? "Blaze" : "Supernova"

        g.radialBackground(center: CGPoint(x: 201, y: 0.47 * Design.height), inner: col(BG, v), outer: hex(0x040509), at: 0.92)
        var c = g
        shake(&c, f)
        // Slowly turning wheel of faint wedges
        var wheel = Path()
        let rot = (s.phase * 8).truncatingRemainder(dividingBy: 360) * .pi / 180
        for k in 0..<16 {
            let a0 = rot + Double(k) * 22.5 * .pi / 180 - .pi / 2
            wheel.move(to: CGPoint(x: cx, y: cy))
            wheel.addArc(center: CGPoint(x: cx, y: cy), radius: 450, startAngle: .radians(a0),
                         endAngle: .radians(a0 + 11.25 * .pi / 180), clockwise: false)
            wheel.closeSubpath()
        }
        c.fill(wheel, .white.opacity(0.045))

        func rose(_ R: Double, _ ph: Double, _ k: Double) -> Path {
            var p = Path()
            for i in 0...96 {
                let a = Double(i) / 96 * tw, r = R * (1 + k * cos(8 * a + ph))
                let pt = CGPoint(x: cx + cos(a) * r, y: cy + sin(a) * r)
                if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
            }
            p.closeSubpath()
            return p
        }
        var dots = Path()
        for i in 0..<16 {
            let a = Double(i) / 16 * tw + s.phase * 0.25
            dots.circle(cx + cos(a) * (178 + 14 * th), cy + sin(a) * (178 + 14 * th), 2.5 + 2.5 * th + Double(i % 2))
        }
        let T = s.trail.filter { s.time - $0.t < 1.4 }.map { (CGPoint(x: $0.x - cx, y: $0.y - cy), s.time - $0.t) }
        let young = T.filter { $0.1 < 0.5 }.map(\.0), old = T.filter { $0.1 >= 0.42 }.map(\.0)
        var M0 = Path(), M1 = Path()
        for k in 0..<8 {
            let ca = cos(Double(k) * .pi / 4), sa = sin(Double(k) * .pi / 4)
            for sx in [1.0, -1.0] {
                func map(_ p: CGPoint) -> CGPoint {
                    CGPoint(x: cx + (p.x * sx) * ca - p.y * sa, y: cy + (p.x * sx) * sa + p.y * ca)
                }
                M0.smooth(young.map(map)); M1.smooth(old.map(map))
            }
        }
        let ro1 = rose(96 * (1 + 0.12 * th), s.time * 0.4, 0.2 + 0.1 * inten)
        let ro2 = rose(136 * (1 + 0.16 * th), -s.time * 0.3 + .pi / 8, 0.16 + 0.12 * inten)
        c.drawLayer { l in
            l.addFilter(.shadow(color: col(AC, v, 0.8), radius: (3 + 9 * inten + 4 * pulse) / 2))
            l.stroke(M1, accent.opacity(0.6), 2)
            l.stroke(M0, .white, 3.2)
            l.stroke(ro2, second.opacity(0.8), 2)
            l.fill(ro1, col(AC, v, 0.12 + 0.2 * th))
            l.stroke(ro1, accent, 2.6)
            l.fill(dots, second)
        }
        fingerRing(c, f)
        sourceLabel(c, f)
        number(c, f, font: .system(size: 60, weight: .bold), size: 60, color: .white, centered: true, y: 372,
               mood: mood, glow: .black.opacity(0.7), glowRadius: 8, scale: 1 + 0.06 * th)
        hint(c, f)
        track(c, f, titleFont: .system(size: 24, weight: .bold))
    }
}
