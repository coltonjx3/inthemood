import SwiftUI

// Beat visualizers 21–30, ported from the prototype boards.

extension DesignStyles {

    // MARK: 21 Visualizer

    static func visualizer(_ g: inout GraphicsContext, _ f: DesignFrame) {
        let s = f.s, v = f.v, inten = f.inten, pulse = f.pulse, dropK = f.dropK
        let BG: [RGB] = [(8, 16, 34), (20, 12, 44), (38, 8, 30), (42, 12, 6)]
        let AC: [RGB] = [(90, 210, 225), (130, 140, 255), (214, 110, 255), (255, 84, 150), (255, 132, 48)]
        let accent = col(AC, v), ink = hex(0xF4F2FF)
        let L = f.L, K = L.k
        let cx = s.ox, cy = s.oy
        let breath = f.live ? 0.5 + 0.5 * sin(s.mt * 1.4) : 0.5
        let th = pulse * (0.3 + 0.7 * inten) + 0.25 * breath * (1 - inten) + (1 - dropK) * 0.9
        let sc = (1 + 0.14 * th) * (1 - 0.08 * s.grip)
        let R = 86 * sc * K, w = 0.3 + 0.7 * inten, r0 = R + 14 * K
        let mood = v < 0.2 ? "Drift" : v < 0.45 ? "Easy" : v < 0.7 ? "Groove" : v < 0.9 ? "Hype" : "Peak"

        g.radialBackground(L, center: CGPoint(x: L.cx, y: 0.46 * L.h), inner: col(BG, v), outer: hex(0x04040A), at: 0.92)
        // Halo
        g.glowDot(cx, cy, 260 * K * (0.86 + 0.22 * th + 0.2 * inten), col(AC, v, 0.55), opacity: 0.3 + 0.35 * inten + 0.3 * th)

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
            let slow = 0.5 + 0.5 * sin(k * 0.45 + s.mt * 1.2)
            let fast = abs(sin(k * 1.7 + s.mt * 2.3) * cos(k * 0.61 - s.mt * 1.7))
            let len = (5 + (10 + 64 * v) * ((1 - w) * slow * 0.6 + w * (0.25 + 0.75 * pulse) * fast) + (1 - dropK) * 30) * K
            bars.segment(cx + r0 * ca, cy + r0 * sa, cx + (r0 + len) * ca, cy + (r0 + len) * sa)
            echo.segment(cx + (r0 + len + 9 * K) * ca, cy + (r0 + len + 9 * K) * sa,
                         cx + (r0 + len * 1.6 + 12 * K) * ca, cy + (r0 + len * 1.6 + 12 * K) * sa)
            if sp > 0.05 && i % 2 == 0 {
                ghost1.segment(g1.0 + r0 * ca, g1.1 + r0 * sa, g1.0 + (r0 + len) * ca, g1.1 + (r0 + len) * sa)
                ghost2.segment(g2.0 + r0 * ca, g2.1 + r0 * sa, g2.0 + (r0 + len) * ca, g2.1 + (r0 + len) * sa)
            }
        }
        // Drifting dots: off a phone they reach the far corners, and there are more of them.
        let reach = L.legacy ? 400 : max(400 * K, hypot(L.w, L.h) / 2)
        for i in 0..<Int(30 * reach / 400) {
            let di = Double(i)
            let a = di * 2.399
            let fr = fract(di * 0.137 + s.phase * 0.2 * (1 + Double(i % 3) * 0.35))
            let r = 120 * K + fr * reach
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
            var p = Path(); p.circle(cx, cy, 109 * K * k)
            c.stroke(p, accent.opacity((1 - fr) * (0.12 + 0.7 * inten)), 2 * k)
        }
        if dropK < 1 {
            let k = 1 + 3.4 * dropK
            var p = Path(); p.circle(cx, cy, 109 * K * k)
            c.stroke(p, .white.opacity(1 - dropK), 2 * k)
        }

        // Tempo rail beside the finger while holding
        if s.grip > 0.01 {
            var r = c
            r.opacity = s.grip
            let rh = L.travel(250)   // as long as the drag that crosses it
            let rx = s.side == 1 ? L.w - (L.legacy ? 0 : L.inset.trailing) - 84
                                 : (L.legacy ? 0 : L.inset.leading) + 14
            let ry = max(L.y(150), min(L.y(486), s.ay - (1 - s.t0) * rh))
            r.translateBy(x: rx, y: ry)
            r.fill(Path(roundedRect: CGRect(x: s.side == 1 ? 60 : 8, y: 0, width: 2, height: rh), cornerRadius: 1), ink.opacity(0.55))
            for (i, n) in ["INTENSE", "", "", "", "CHILL"].enumerated() {
                let y = Double(i) * rh / 4
                r.fill(Path(CGRect(x: s.side == 1 ? 52 : 8, y: y - 1, width: 10, height: 2)), ink.opacity(0.8))
                r.draw(Text(n).font(.system(size: 12, weight: .semibold)).foregroundStyle(ink.opacity(0.85)),
                       at: CGPoint(x: s.side == 1 ? 44 : 26, y: y), anchor: s.side == 1 ? .trailing : .leading)
            }
            var dot = Path(); dot.circle(s.side == 1 ? 61 : 9, (1 - v) * rh, 7)
            var dl = r; dl.addFilter(.shadow(color: accent, radius: 7))
            dl.fill(dot, accent)
            r.stroke(dot, ink.opacity(0.9), 2)
        }

        // Bars with glow
        c.drawLayer { l in
            l.addFilter(.shadow(color: col(AC, v, 0.8), radius: (3 + 10 * inten + 6 * pulse * (0.4 + 0.6 * inten)) / 2))
            if sp > 0.05 {
                l.stroke(ghost2, accent.opacity(0.22 * sp), 3)
                l.stroke(ghost1, accent.opacity(0.42 * sp), 4)
            }
            l.stroke(echo, accent.opacity(0.3), 2)
            l.stroke(bars, accent, 4.5)
        }

        // Orb
        let deep = col(AC.map { ($0.0 * 0.42, $0.1 * 0.42, $0.2 * 0.42) }, v)
        let orbR = 86 * sc * K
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
        o.translateBy(x: cx, y: cy); o.scaleBy(x: sc * K, y: sc * K)
        let dark = hex(0x0B0A18)
        let orbWord = Text(mood.uppercased()).font(.system(size: 30, weight: .heavy)).tracking(-0.5).foregroundStyle(dark)
        var ow = o
        let ofit = ow.fitScale(orbWord, maxWidth: 140)
        ow.scaleBy(x: ofit, y: ofit)
        ow.draw(orbWord, at: CGPoint(x: 0, y: -6), anchor: .center)
        o.draw(Text(f.pips).font(.system(size: 10)).tracking(2).foregroundStyle(dark),
               at: CGPoint(x: 0, y: 24), anchor: .center)

        // Resting labels, and the readout while holding
        c.text(Text(mood.uppercased()).font(.system(size: 22, weight: .heavy)).tracking(6.6).foregroundStyle(accent),
               L.cx, L.legacy ? 632 : L.hintY - 36, anchor: .top, opacity: 1 - s.grip)
        c.text(Text("Press and hold anywhere, then slide up or down").font(.system(size: 13)).foregroundStyle(ink.opacity(0.8)),
               L.cx, L.legacy ? 668 : L.hintY, anchor: .top, opacity: 1 - s.grip)
        sourceLabel(c, f, ink: ink)
        c.text(Text(mood.uppercased()).font(.system(size: 34, weight: .heavy)).tracking(-0.5).foregroundStyle(accent),
               L.right, L.topRow - 22, anchor: .topTrailing, opacity: s.grip)
        c.text(Text("INTENSITY  \(f.pips)").font(.system(size: 11, weight: .semibold)).tracking(2).foregroundStyle(ink),
               L.right, L.topRow + 24, anchor: .topTrailing, opacity: s.grip)
        track(c, f, ink: ink)

        flash(g, f, col(AC, v, 0.1 * pulse * (0.4 + 0.6 * inten) + 0.14 * (1 - dropK)))
    }

    // MARK: 22 Water

    static func water(_ g: inout GraphicsContext, _ f: DesignFrame) {
        let s = f.s, v = f.v, inten = f.inten, pulse = f.pulse
        let BG: [RGB] = [(5, 30, 46), (4, 36, 70), (10, 30, 92)]
        let AC: [RGB] = [(130, 226, 224), (104, 204, 255), (220, 246, 255)]
        let accent = col(AC, v)
        let mood = v < 0.2 ? "Still" : v < 0.45 ? "Drifting" : v < 0.7 ? "Flowing" : v < 0.9 ? "Rapids" : "Storm"
        let L = f.L, mx = L.cx, my = L.h / 2

        g.fill(fullRect(L), with: .linearGradient(Gradient(colors: [col(BG, v), hex(0x020D18)]),
                                                  startPoint: .zero, endPoint: CGPoint(x: 0, y: L.h)))
        var c = g
        shake(&c, f)
        c.fill(fullRect(L), with: .radialGradient(
            Gradient(stops: [.init(color: col(AC, v, 0.2 + 0.2 * inten + 0.12 * pulse), location: 0),
                             .init(color: .clear, location: 0.62)]),
            center: CGPoint(x: mx, y: L.y(-87)), startRadius: 0,
            endRadius: L.legacy ? 982 : hypot(mx, L.h - L.y(-87))))
        c.glowDot(s.fx, s.fy, 110, .white.opacity(0.5), opacity: 0.55 * s.press)

        // Water lines bent by the beat and by the finger's wake
        let T = s.trail.filter { s.time - $0.t < 0.9 }
        let env = 0.4 + 0.6 * pulse, tw = Double.pi * 2
        var lines = [Path(), Path()]
        // As many lines, and points along them, as the screen needs (15 × 17 on a phone).
        for j in 0..<(Int((L.h - 146) / 52) + 1) {
            let y0 = 70 + Double(j) * 52
            var pts: [CGPoint] = []
            for i in 0...Int((L.w + 14) / 26) {
                let x = -7 + Double(i) * 26
                let dc = hypot(x - mx, y0 - my)
                let dy = (1.5 + 5 * inten) * sin(x * 0.022 + s.mt * (0.8 + 1.6 * v) + Double(j) * 0.9)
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
            lines[j % 2].smooth(pts)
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
                if i == 0 || inten > 0.1 { R[fr < 0.33 ? 0 : fr < 0.66 ? 1 : 2].circle(mx, my, 40 + fr * (180 + 220 * inten)) }
            }
        }
        c.stroke(lines[1], accent.opacity(0.45), 1.4)
        c.stroke(lines[0], accent.opacity(0.95), 1.8)
        c.stroke(wake, .white.opacity(0.55 * min(1, hypot(s.fvx, s.fvy) / 250)), 2.2)
        c.stroke(bub, .white.opacity(0.7), 1.4)
        c.stroke(R[2], .white.opacity(0.16), 1.2)
        c.stroke(R[1], .white.opacity(0.32), 1.5)
        c.stroke(R[0], .white.opacity(0.6), 2)
        fingerRing(c, f)
        sourceLabel(c, f)
        number(c, f, font: .system(size: 112, weight: .light), size: 112, color: .white, centered: true, y: 372,
               mood: mood, glow: Color(.sRGB, red: 0, green: 20 / 255, blue: 40 / 255, opacity: 0.6), glowRadius: 12,
               scale: 1 + 0.04 * pulse * (0.4 + 0.6 * inten),
               dy: (f.live ? sin(s.mt * 1.2) * 4 : 0) + pulse * (0.4 + 0.6 * inten) * 5, tracking: -0.03)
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

        let L = f.L, my = L.fieldLine
        // Off a phone the bars sit under the readout, scaled to the room there.
        let room = L.legacy ? 1 : min(1, L.fieldRoom / 170)
        g.radialBackground(L, center: CGPoint(x: L.cx, y: L.h / 2), inner: col(BG, v), outer: hex(0x030208), at: 0.92)
        var c = g
        shake(&c, f)
        c.fill(Path(CGRect(x: 0, y: my - 1, width: L.w, height: 2)), accent.opacity(0.25))
        // 30 bars on a phone; a wider screen gets more, keeping the spacing.
        let nb = L.legacy ? 30 : Int((L.w - 24) / 13) + 1
        let x0 = L.legacy ? 12 : (L.w - Double(nb - 1) * 13) / 2
        var bars = Path()
        for i in 0..<nb {
            let k = abs(Double(i) - Double(nb - 1) / 2), x = x0 + Double(i) * 13
            let slow = 0.5 + 0.5 * sin(k * 0.5 + s.mt * 1.2)
            let fast = abs(sin(k * 1.7 + s.mt * 2.3) * cos(k * 0.61 - s.mt * 1.7))
            let h = (3 + (12 + 150 * v) * ((1 - w) * slow * 0.5 + w * (0.2 + 0.8 * pulse) * fast) * (1 - k / (26 * Double(nb) / 30)) + (1 - dropK) * 40) * room
            bars.segment(x, my - h, x, my + h)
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
               mood: mood, glow: col(AC, v, 0.7), glowRadius: (10 + 30 * inten + 20 * pulse * (0.4 + 0.6 * inten)) / 2,
               scale: 1 + 0.05 * pulse * (0.3 + inten), tracking: -0.04)
        hint(c, f)
        track(c, f)
        flash(g, f, col(AC, v, 0.1 * pulse * (0.4 + 0.6 * inten) + 0.12 * (1 - dropK)))
    }

    // MARK: 25 Harp

    static func harp(_ g: inout GraphicsContext, _ f: DesignFrame) {
        let s = f.s, v = f.v, inten = f.inten, pulse = f.pulse
        let BG: [RGB] = [(14, 24, 22), (30, 20, 14), (44, 10, 12)]
        let AC: [RGB] = [(232, 204, 146), (255, 176, 96), (255, 104, 84)]
        let accent = col(AC, v), dim = col(AC, v, 0.5)
        let mood = v < 0.2 ? "Lullaby" : v < 0.45 ? "Gentle" : v < 0.7 ? "Lively" : v < 0.9 ? "Fiery" : "Furioso"

        let L = f.L, W = L.w, mx = L.cx
        g.radialBackground(L, center: CGPoint(x: mx, y: 0.44 * L.h), inner: col(BG, v), outer: hex(0x050606), at: 0.92)
        var c = g
        shake(&c, f)
        var G = [Path(), Path(), Path()]
        var lit = Path()
        for j in 0..<22 {
            let y = DesignState.harpY(j, L)
            let held = s.press > 0.5 && abs(s.fy - y) < 10
            let a = s.amp[j] * sin(s.time * (34 + Double(21 - j) * 2.2) + Double(j))
            if held {
                lit.move(to: CGPoint(x: 0, y: y))
                lit.addLine(to: CGPoint(x: s.fx, y: s.fy))
                lit.addLine(to: CGPoint(x: W, y: y))
            } else if s.amp[j] > 2 {
                lit.move(to: CGPoint(x: 0, y: y)); lit.addQuadCurve(to: CGPoint(x: W, y: y), control: CGPoint(x: mx, y: y + 2 * a))
                lit.move(to: CGPoint(x: 0, y: y)); lit.addQuadCurve(to: CGPoint(x: W, y: y), control: CGPoint(x: mx, y: y - 2 * a))
            } else {
                let b = j < 8 ? 0 : j < 15 ? 1 : 2
                G[b].move(to: CGPoint(x: 0, y: y)); G[b].addQuadCurve(to: CGPoint(x: W, y: y), control: CGPoint(x: mx, y: y + 2 * a))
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
               mood: mood, glow: .black.opacity(0.85), glowRadius: 13, scale: 1 + 0.04 * pulse * (0.4 + 0.6 * inten))
        hint(c, f)
        track(c, f, titleFont: .system(size: 27, design: .serif), shadow: true)
    }

    // MARK: 26 Dot Grid

    /// The Dot Grid's layout: a centred grid at a fixed pitch, 11 × 21 on a
    /// phone, more columns on a wide screen.
    static func dotGridDims(_ L: DesignLayout) -> (cols: Int, rows: Int, gx: Double, gy: Double, r0: Int, r1: Int) {
        let cols = Int((L.w - 62) / 34) + 1, rows = Int((L.h - (L.legacy ? 194 : 120)) / 34) + 1
        let gx = (L.w - Double(cols - 1) * 34) / 2, gy = (L.h - Double(rows - 1) * 34) / 2
        // The pad uses the rows between the headline and the hint.
        // On a phone that's under the headline and above the hint; on the
        // unfolded Duo and other wide shapes the headline sits in the middle,
        // so the pad runs from just under the top row to just above the bottom.
        let topY = L.legacy ? 250 : L.topRow + 56, bottomY = L.legacy ? L.hintY - 30 : L.bottom - 40
        let r0 = max(0, Int(ceil((topY - gy) / 34))), r1 = min(rows - 1, Int(floor((bottomY - gy) / 34)))
        return (cols, rows, gx, gy, r0, max(r0 + 1, r1))
    }

    /// The headline for a pad spot: intensity (rows) × dark ↔ bright (columns).
    static func padWord(_ p: (Double, Double)) -> String {
        let words = [["Heavy", "Driving", "Euphoric"],
                     ["Brooding", "Steady", "Groovy"],
                     ["Moody", "Dreamy", "Sunny"]]
        let row = p.0 > 0.66 ? 0 : p.0 > 0.33 ? 1 : 2
        let col = p.1 < 0.33 ? 0 : p.1 < 0.66 ? 1 : 2
        return words[row][col]
    }

    static func dotGrid(_ g: inout GraphicsContext, _ f: DesignFrame) {
        let s = f.s, v = f.v, inten = f.inten, pulse = f.pulse, dropK = f.dropK
        let BG: [RGB] = [(10, 22, 36), (26, 22, 12), (40, 8, 10)]
        let AC: [RGB] = [(140, 232, 204), (255, 220, 120), (255, 96, 96)]
        let pad = f.pad
        let mood = pad.map { padWord($0.point) }
            ?? (v < 0.2 ? "Calm" : v < 0.45 ? "Steady" : v < 0.7 ? "Pulsing" : v < 0.9 ? "Racing" : "Maxed")
        let tw = Double.pi * 2
        let lag = s.trail.count > 8 ? s.trail[s.trail.count - 8] : nil

        // Colour: heat with intensity; hue leans violet on the dark side, gold on the bright.
        func mix(_ a: RGB, _ b: RGB, _ t: Double) -> RGB {
            (a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t, a.2 + (b.2 - a.2) * t)
        }
        func stop(_ stops: [RGB], _ x: Double) -> RGB {
            let t = min(max(x, 0), 1) * Double(stops.count - 1), k = min(Int(t), stops.count - 2)
            return mix(stops[k], stops[k + 1], t - Double(k))
        }
        let b = pad?.point.1 ?? 0.5
        let lean: RGB = b < 0.5 ? mix((150, 112, 255), (255, 255, 255), b * 2) : mix((255, 255, 255), (255, 200, 80), (b - 0.5) * 2)
        let acc = mix(stop(AC, v), mix(stop(AC, v), lean, 1), 0.45 * abs(b - 0.5) * 2)
        let bg = mix(stop(BG, v), b < 0.5 ? (24, 12, 44) : (40, 30, 8), 0.5 * abs(b - 0.5) * 2)

        let L = f.L, mx = L.cx, my = L.h / 2
        g.radialBackground(L, center: CGPoint(x: mx, y: my), inner: rgb(bg), outer: hex(0x040507), at: 0.94)
        var c = g
        shake(&c, f)
        let (cols, rows, gx, gy, r0, r1) = dotGridDims(L)
        let span = (w: Double(cols - 1) * 34, h: Double(r1 - r0) * 34), top0 = gy + Double(r0) * 34
        func spot(_ p: (Double, Double)) -> (Double, Double) { (gx + p.1 * span.w, top0 + (1 - p.0) * span.h) }
        // Dots swell round the pad's target (strongly while holding), else the finger.
        let focus = pad.map { spot($0.point) } ?? (s.fx, s.fy)
        let focusK = pad == nil ? s.press : 0.3 + 0.7 * s.press
        // The beat ripple spreads from the playing song's spot when it has one.
        let origin = pad.flatMap { $0.song }.map(spot) ?? (mx, my)
        // The neon trail from 23 Neon Trail: where the finger has been in the
        // last second. Dots it passes over light up, then relax.
        let T = s.trail.filter { s.time - $0.t < 1.0 }.map { (CGPoint(x: $0.x, y: $0.y), s.time - $0.t) }
        let lit = T.filter { $0.1 < 0.7 }
        var D = [Path(), Path(), Path(), Path()]
        for j in 0..<rows {
            for i in 0..<cols {
                var x = gx + Double(i) * 34, y = gy + Double(j) * 34
                let dc = hypot(x - origin.0, y - origin.1)
                let wave = pow(max(0, sin(dc * 0.03 - s.beat * tw)), 3) * (0.35 + 0.65 * inten)
                    + (1 - dropK) * max(0, 1 - abs(dc - dropK * 520) / 60)
                let dx = x - focus.0, dy = y - focus.1, d = max(hypot(dx, dy), 1)
                let gg = exp(-(d * d) / 6000) * focusK
                let lib = (j >= r0 && j <= r1) ? pad?.density[(j - r0) * cols + i] ?? 0 : 0
                var r = 2 + 3.6 * wave + 4.5 * gg + 1.3 * lib
                // The finger parts the dots around it, and they swell, as in the original grid.
                let px = x - s.fx, py = y - s.fy, pd = max(hypot(px, py), 1)
                let push = exp(-(pd * pd) / 9800) * s.press
                x += px / pd * 30 * push; y += py / pd * 30 * push; r += 2 * push
                if let lag {
                    // A wake behind a moving finger, in any direction.
                    let lx = x - lag.x, ly = y - lag.y, ld = max(hypot(lx, ly), 1)
                    let lg = exp(-(ld * ld) / 5000) * s.press * min(1, hypot(s.fvx, s.fvy) / 300)
                    x += lx / ld * 12 * lg; y += ly / ld * 12 * lg; r += 1.5 * lg
                }
                var glow = 0.0
                for (p, age) in lit where abs(p.x - x) < 40 && abs(p.y - y) < 40 {
                    let dd = (p.x - x) * (p.x - x) + (p.y - y) * (p.y - y)
                    glow = max(glow, exp(-dd / 500) * (1 - age / 0.7))
                }
                r += 3 * glow
                let tier = (gg > 0.45 || glow > 0.6) ? 3 : (wave > 0.45 || gg > 0.12 || glow > 0.2) ? 2 : lib > 0.35 ? 1 : 0
                D[tier].circle(x, y, r)
            }
        }
        c.fill(D[0], rgb(acc, 0.3))
        c.fill(D[1], rgb(acc, 0.6))
        c.fill(D[2], rgb(acc))
        c.fill(D[3], .white)
        // The ribbon: layered strokes, widest and faintest first (no filters),
        // tapering as it ages; sparks fly off with speed and fall.
        if T.count > 1 {
            func seg(_ a0: Double, _ a1: Double) -> Path {
                var p = Path(); p.smooth(T.filter { $0.1 >= a0 - 0.04 && $0.1 <= a1 + 0.04 }.map(\.0)); return p
            }
            let young = seg(0, 0.2), mid = seg(0.2, 0.55), old = seg(0.55, 1.0)
            c.stroke(old, rgb(acc, 0.12), 12); c.stroke(old, rgb(acc, 0.45), 4)
            c.stroke(mid, rgb(acc, 0.15), 22); c.stroke(mid, rgb(acc, 0.8), 8)
            c.stroke(young, rgb(acc, 0.2), 30); c.stroke(young, rgb(acc), 14); c.stroke(young, .white, 6)
        }
        var S = [Path(), Path()]
        for sp in s.sparks {
            let a = s.time - sp.4
            if a < 0.7 { S[a < 0.3 ? 0 : 1].circle(sp.0 + sp.2 * a, sp.1 + sp.3 * a + 420 * a * a, sp.5 * (1 - a / 0.7) + 0.6) }
        }
        c.fill(S[1], rgb(acc, 0.6))
        c.fill(S[0], .white)
        if let pad {
            // Where the playing song sits, and the target while holding.
            if let song = pad.song {
                var p = spot(song)
                if pad.holding {
                    // While steering, just a quiet ring where the song sits.
                    var ring = Path(); ring.circle(p.0, p.1, 11)
                    c.stroke(ring, Color.white.opacity(0.75), 1.5)
                } else {
                    // At rest: a little firefly. It bobs on musical time,
                    // breathes on each beat, sends out a ripple every bar,
                    // and a tiny moon circles it. No filters, just a few
                    // fills, so it's cheap.
                    let live = f.playing ? 1.0 : 0.35
                    p.0 += sin(s.mt * 0.9) * 3 * live; p.1 += cos(s.mt * 0.7) * 2.5 * live
                    let bar = fract(s.beat / 4)
                    var ripple = Path(); ripple.circle(p.0, p.1, 10 + 34 * bar)
                    c.stroke(ripple, rgb(acc, 0.55 * (1 - bar) * (1 - bar) * live), 1.5)
                    var halo = Path(); halo.circle(p.0, p.1, 15 + 5 * pulse)
                    c.fill(halo, rgb(acc, 0.18 + 0.2 * pulse))
                    var mid = Path(); mid.circle(p.0, p.1, 9 + 2.5 * pulse)
                    c.fill(mid, rgb(acc, 0.55))
                    var core = Path(); core.circle(p.0, p.1, 4.5 + 2 * pulse)
                    c.fill(core, .white)
                    let a = s.mt * 2.2, orbit = 19 + 3 * pulse
                    var moon = Path(); moon.circle(p.0 + cos(a) * orbit, p.1 + sin(a) * orbit * 0.8, 2.2)
                    c.fill(moon, Color.white.opacity(0.85))
                    var moon2 = Path(); moon2.circle(p.0 + cos(a * 0.6 + 2.4) * (orbit + 7), p.1 + sin(a * 0.6 + 2.4) * (orbit + 7) * 0.8, 1.4)
                    c.fill(moon2, rgb(acc, 0.8))
                }
            }
            if pad.holding {
                let p = spot(pad.point)
                var ring = Path(); ring.circle(p.0, p.1, 20 + 4 * pulse)
                c.stroke(ring, rgb(acc), 2.5)
            }
            // While holding, the corners and edges name what each direction
            // means. They pop in with a little overshoot, and the ones you're
            // heading toward grow and brighten while the others shrink back.
            if f.chrome && s.press > 0.02 {
                let pop = s.press >= 0.99 ? 1 : 0.55 + 0.45 * s.press + 0.35 * sin(s.press * .pi)
                let (pi, pb) = pad.point
                func label(_ t: String, _ x: Double, _ y: Double, _ a: UnitPoint, near: Double, size: Double, pill: Bool) {
                    let k = near * near
                    var l = c
                    l.opacity = s.press * (0.4 + 0.6 * k)
                    let scale = pop * (pill ? 0.8 + 0.6 * k : 0.85 + 0.4 * k)
                    l.translateBy(x: x, y: y); l.scaleBy(x: scale, y: scale)
                    let text = Text(t).font(.system(size: size, weight: .heavy)).tracking(size * 0.16).foregroundStyle(.white)
                    let r = l.resolve(text), sz = r.measure(in: CGSize(width: 400, height: 100))
                    let ox = -a.x * (sz.width + 16), oy = -a.y * (sz.height + 8)
                    if pill {
                        let box = CGRect(x: ox, y: oy, width: sz.width + 16, height: sz.height + 8)
                        l.fill(Path(roundedRect: box, cornerRadius: box.height / 2), rgb(acc, 0.22 + 0.4 * k))
                        l.stroke(Path(roundedRect: box, cornerRadius: box.height / 2), rgb(acc, 0.5 + 0.5 * k), 1.2)
                    }
                    l.draw(r, at: CGPoint(x: ox + 8, y: oy + 4), anchor: .topLeading)
                }
                func corner(_ ci: Double, _ cb: Double) -> Double {
                    max(0, 1 - hypot(pi - ci, pb - cb) / 1.1)
                }
                let top = top0 - 30, bottom = top0 + span.h + 30, midY = top0 + span.h / 2
                label("HEAVY", gx - 8, top, .topLeading, near: corner(1, 0), size: 12, pill: true)
                label("EUPHORIC", gx + span.w + 8, top, .topTrailing, near: corner(1, 1), size: 12, pill: true)
                label("MOODY", gx - 8, bottom, .bottomLeading, near: corner(0, 0), size: 12, pill: true)
                label("SUNNY", gx + span.w + 8, bottom, .bottomTrailing, near: corner(0, 1), size: 12, pill: true)
                // The two axes, at the middle of each edge.
                label("▲ INTENSE", L.cx, top, UnitPoint(x: 0.5, y: 0), near: pi, size: 10, pill: false)
                label("▼ CALM", L.cx, bottom, UnitPoint(x: 0.5, y: 1), near: 1 - pi, size: 10, pill: false)
                label("◀ DARK", gx - 8, midY, UnitPoint(x: 0, y: 0.5), near: 1 - pb, size: 10, pill: false)
                label("BRIGHT ▶", gx + span.w + 8, midY, UnitPoint(x: 1, y: 0.5), near: pb, size: 10, pill: false)
            }
        }
        fingerRing(c, f)
        sourceLabel(c, f)
        number(c, f, font: .system(size: 100, weight: .black), size: 100, color: .white, centered: false, y: 104,
               mood: mood, glow: .black.opacity(0.9), glowRadius: 12, scale: 1 + 0.05 * pulse * (0.4 + 0.6 * inten), tracking: -0.03)
        hint(c, f, text: pad == nil ? "Press and hold, then slide up or down" : "Hold where you want the mood, then let go")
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
        let L = f.L, W = L.w, my = L.fieldLine

        func line(_ pull: Double, _ k: Double) -> [CGPoint] {
            var pts: [CGPoint] = []
            var x = -6.0
            while x <= W + 6 {
                let span = x < s.px ? s.px + 6 : W + 6 - s.px
                let sh = max(0, 1 - abs(x - s.px) / max(span, 1))
                let y = my + pull * sh + A * k * sin(.pi * (x + 6) / (W + 12)) * (1 - 0.75 * sh * s.press)
                    * sin(x * 0.09 + s.mt * sp) * sin(x * 0.021 - s.mt * 1.3)
                pts.append(CGPoint(x: x, y: y))
                x += 12
            }
            return pts
        }

        g.fill(fullRect(L), col(BG, v))
        var c = g
        shake(&c, f)
        var band = Path(); band.smooth(line(s.pull, 1))
        var fill = band
        fill.addLine(to: CGPoint(x: W + 6, y: L.h)); fill.addLine(to: CGPoint(x: -6, y: L.h)); fill.closeSubpath()
        var e1 = Path(); e1.smooth(line(s.p1, 1.4))
        var e2 = Path(); e2.smooth(line(s.p2, 1.9))
        c.fill(fill, accent.opacity(0.14))
        c.stroke(e2, accent.opacity(0.3), 3)
        c.stroke(e1, accent.opacity(0.6), 4)
        c.stroke(band, ink, 5 + 5 * inten + 2 * pulse * (0.4 + 0.6 * inten))
        var pins = Path(); pins.circle(4, my, 9); pins.circle(W - 4, my, 9)
        c.fill(pins, ink)
        if s.press > 0.01 {
            var k = c; k.opacity = s.press
            let r = 13 * (1 + 0.3 * s.grip)
            var knot = Path(); knot.circle(s.px, my + s.pull, r + 6)
            k.fill(knot, accent)
            var inner = Path(); inner.circle(s.px, my + s.pull, r)
            k.fill(inner, ink)
        }
        fingerRing(c, f, ink: ink)
        sourceLabel(c, f, ink: ink)
        number(c, f, font: .system(size: 100, weight: .black).width(.expanded), size: 100, color: ink, centered: false,
               y: 104, mood: mood, scale: 1 + 0.04 * pulse * (0.4 + 0.6 * inten), tracking: -0.03, subInk: ink)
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
        let L = f.L, mx = L.cx, my = L.h / 2
        // Rings stay round; on a bigger screen they just reach further.
        let reach = L.legacy ? 1 : max(1, hypot(L.w, L.h) / hypot(Design.width, Design.height))

        g.radialBackground(L, center: CGPoint(x: s.vx, y: s.vy), inner: col(BG, v), outer: hex(0x030308), at: 0.85)
        var c = g
        shake(&c, f)
        c.glowDot(s.vx, s.vy, 150 * (0.5 + 0.4 * inten + 0.25 * pulse), col(AC, v, 0.5 + 0.3 * pulse))
        var H = [Path(), Path(), Path()]
        for k in 0..<14 {
            let z = fract((Double(k) + s.phase * 0.55) / 14)
            let R = (12 + 480 * reach * z * z) * beatK, u = pow(z, 1.3)
            let cx = s.vx + (mx - s.vx) * u, cy = s.vy + (my - s.vy) * u
            let rot = z * 0.9 + s.mt * 0.1 + pulse * (0.4 + 0.6 * inten) * 0.08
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
            let r1 = 30 + fr * fr * 420 * reach, r2 = r1 + 14 + (60 + 120 * inten) * fr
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
               scale: 1 + 0.05 * pulse * (0.4 + 0.6 * inten), tracking: -0.02)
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

        let L = f.L, ground = L.h - 300 * L.ky
        g.radialBackground(L, center: CGPoint(x: L.cx, y: 0.46 * L.h), inner: col(BG, v), outer: hex(0x030706), at: 0.92)
        var c = g
        shake(&c, f)
        c.fill(Path(CGRect(x: 0, y: ground, width: L.w, height: L.h - ground)), with: .linearGradient(
            Gradient(colors: [.clear, .black.opacity(0.55)]), startPoint: CGPoint(x: 0, y: ground), endPoint: CGPoint(x: 0, y: L.h)))
        var halo = Path(), cores = Path(), tails = Path()
        for (i, p) in s.flies.enumerated() {
            let di = Double(i)
            let tw = 0.6 + 0.4 * sin(s.mt * (2 + rnd(di) * 3) + di)
            halo.circle(p[0], p[1], (6 + 5 * rnd(di + 3)) * (0.8 + 0.5 * pulse) * tw)
            cores.circle(p[0], p[1], 1.6 + 1.6 * tw + pulse * (0.4 + 0.6 * inten))
            tails.segment(p[0], p[1], p[0] - p[2] * 0.045, p[1] - p[3] * 0.045)
        }
        c.fill(halo, accent.opacity(0.2 + 0.14 * inten + 0.12 * pulse))
        c.stroke(tails, accent.opacity(0.6), 1.6)
        c.fill(cores, hex(0xFFFBE6))
        fingerRing(c, f)
        sourceLabel(c, f)
        number(c, f, font: .system(size: 92, weight: .bold, design: .rounded), size: 92, color: accent, centered: true,
               y: 372, mood: mood, glow: col(AC, v, 0.6), glowRadius: (10 + 26 * inten + 16 * pulse * (0.4 + 0.6 * inten)) / 2,
               scale: 1 + 0.05 * pulse * (0.3 + inten), tracking: -0.02)
        hint(c, f)
        track(c, f, titleFont: .system(size: 24, weight: .bold, design: .rounded))
    }
}
