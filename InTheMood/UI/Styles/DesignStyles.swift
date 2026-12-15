import SwiftUI

/// Canvas drawing for each prototype-board style, ported from the boards'
/// JavaScript (`vals()`), in design coordinates: the boards' 402 × 874 on a
/// phone, the screen's own size elsewhere (`f.L`).
enum DesignStyles {
    static func draw(_ style: PlayerStyle, in g: inout GraphicsContext, _ f: DesignFrame) {
        switch style {
        case .bigType: bigType(&g, f)
        case .levelMeter: levelMeter(&g, f)
        case .visualizer: visualizer(&g, f)
        case .water: water(&g, f)
        case .neonTrail: neonTrail(&g, f)
        case .harp: harp(&g, f)
        case .dotGrid: dotGrid(&g, f)
        case .elastic: elastic(&g, f)
        case .tunnel: tunnel(&g, f)
        case .fireflies: fireflies(&g, f)
        case .adaptive: adaptive(&g, f)
        case .current: break
        }
    }

    static func fullRect(_ L: DesignLayout) -> Path { Path(CGRect(x: -40, y: -40, width: L.w + 80, height: L.h + 80)) }

    /// Beat spike used by 06 and 07 (a slightly softer curve than 21–30).
    static func pulse5(_ f: DesignFrame) -> Double {
        guard f.live && f.playing else { return 0 }
        let accent = Int(floor(f.s.beat)).isMultiple(of: 4) ? 1 : 0.72
        return pow(1 - fract(f.s.beat), 5) * accent
    }

    // MARK: - Shared pieces for 21–30

    static func shake(_ g: inout GraphicsContext, _ f: DesignFrame) {
        let t = f.s.time
        g.translateBy(x: sin(t * 83) * f.top * 2, y: cos(t * 61) * f.top * 2)
    }

    static func sourceLabel(_ g: GraphicsContext, _ f: DesignFrame, ink: Color = .white) {
        guard f.chrome else { return }
        g.text(Text(f.source.uppercased()).font(.system(size: 12, weight: .semibold)).tracking(1.44)
                .foregroundStyle(ink.opacity(0.8)), f.L.left, f.L.topRow - 2, anchor: .leading)
    }

    static func hint(_ g: GraphicsContext, _ f: DesignFrame, ink: Color = .white,
                     text: String = "Press and hold, then slide up or down") {
        guard f.chrome else { return }
        g.text(Text(text).font(.system(size: 13))
                .foregroundStyle(ink.opacity(0.8)), f.L.cx, f.L.hintY, anchor: .top, opacity: 1 - f.s.grip)
    }

    static func track(_ g: GraphicsContext, _ f: DesignFrame, titleFont: Font = .system(size: 24, weight: .heavy),
                      ink: Color = .white, shadow: Bool = false) {
        guard f.chrome else { return }
        let t = Text(f.title).font(titleFont).foregroundStyle(ink)
            + Text("\n") + Text(f.artist).font(.system(size: 14)).foregroundStyle(ink.opacity(0.8))
        g.text(t, in: f.L.trackRect,
               shadow: shadow ? .black.opacity(0.9) : nil, radius: 7)
    }

    static func fingerRing(_ g: GraphicsContext, _ f: DesignFrame, ink: Color = .white) {
        let s = f.s
        guard f.chrome, s.press > 0.01 else { return }
        var p = Path(); p.circle(s.fx, s.fy, 27 * (1 - 0.15 * s.grip))
        var l = g; l.opacity = 0.6 * s.press
        l.stroke(p, ink, 2)
    }

    /// The mood word (the headline) with its "INTENSITY ●●●○○" line underneath.
    /// On a phone it sits where each board puts it. Elsewhere it is always
    /// centred, at most 96 pt, about 42% down — unless `placed` keeps `y`.
    static func number(_ g: GraphicsContext, _ f: DesignFrame, font: Font, size: Double, color: Color,
                       centered: Bool, y: Double, mood: String, glow: Color? = nil, glowRadius: Double = 0,
                       scale: Double = 1, dy: Double = 0, tracking: Double = 0, subInk: Color = .white,
                       placed: Bool = false) {
        guard f.chrome else { return }
        let L = f.L
        let centered = centered || !L.legacy
        let shrink = L.legacy ? 1 : min(1, 96 / size)
        let y = L.legacy || placed ? y : L.moodTop(size: size)
        var l = g
        let x = centered ? L.cx : L.left
        let blockH = size * 0.95 + 22
        let oy = y + dy + blockH / 2
        l.translateBy(x: x, y: oy); l.scaleBy(x: scale * shrink, y: scale * shrink); l.translateBy(x: -x, y: -oy)
        let anchor: UnitPoint = centered ? .top : .topLeading
        // The mood word is the headline; it shrinks to fit long words.
        let word = Text(mood).font(font).tracking(tracking * size).foregroundStyle(color)
        let fit = l.fitScale(word, maxWidth: L.textWidth / shrink)
        var w = l
        let wy = y + dy - size * 0.1 + size * 0.5
        w.translateBy(x: x, y: wy); w.scaleBy(x: fit, y: fit); w.translateBy(x: -x, y: -wy)
        w.text(word, x, y + dy - size * 0.1, anchor: anchor, glow: glow, glowRadius: glowRadius)
        l.text(Text("INTENSITY  \(f.pips)").font(.system(size: 12, weight: .semibold)).tracking(2.16)
                .foregroundStyle(subInk), x, y + dy + size * 0.95 + 8, anchor: anchor)
    }

    static func flash(_ g: GraphicsContext, _ f: DesignFrame, _ color: Color) {
        g.fill(fullRect(f.L), color)
    }
}

// MARK: - 06 Big Type

/// Pre-rendered type for 06. Re-laying-out and rasterising 200-pt text (and
/// eight offset copies per outlined row) every frame is what made it lag, so
/// the word and the outlined row unit are rendered once per look and then
/// only moved, scaled and tinted per frame.
struct BigTypeAssets {
    /// Outlined "MOOD " unit, white; tinted when drawn.
    let rowUnit: Image
    let rowUnitSize: CGSize
    /// The headline word at 200 pt, white; tinted when drawn.
    let word: Image
    let wordSize: CGSize
}

@MainActor
final class BigTypeCache {
    static let shared = BigTypeCache()
    private var rows: [String: (Image, CGSize)] = [:]
    private var words: [String: (Image, CGSize)] = [:]

    func assets(v: Double) -> BigTypeAssets {
        let mood = BigTypeLook.mood(v).uppercased()
        let row = rows[mood] ?? {
            let r = Self.outlinedUnit(mood + " ")
            rows[mood] = r
            return r
        }()
        let weight = BigTypeLook.weight(100 + 900 * v), width = BigTypeLook.width(151 - 96 * v)
        let trackStep = (v * 10).rounded() / 10
        let key = "\(mood)|\(weight)|\(width)|\(trackStep)"
        let word = words[key] ?? {
            if words.count > 80 { words.removeAll() }
            let text = Text(mood).font(.system(size: 200, weight: weight).width(width))
                .tracking((0.04 - 0.07 * trackStep) * 200).foregroundStyle(.white)
            let r = ImageRenderer(content: text.fixedSize())
            r.scale = 3
            let ui = r.uiImage ?? UIImage()
            let w = (Image(uiImage: ui).renderingMode(.template), ui.size)
            words[key] = w
            return w
        }()
        return BigTypeAssets(rowUnit: row.0, rowUnitSize: row.1, word: word.0, wordSize: word.1)
    }

    /// Outline-only text: eight offset copies with the glyphs punched out,
    /// the same look the prototype draws per frame — done once here.
    private static func outlinedUnit(_ string: String) -> (Image, CGSize) {
        let text = Text(string).font(.system(size: 76, weight: .black))
        let offsets: [(Double, Double)] = [(-1.5, 0), (1.5, 0), (0, -1.5), (0, 1.5), (-1, -1), (1, 1), (-1, 1), (1, -1)]
        let view = ZStack {
            ForEach(0..<offsets.count, id: \.self) { i in
                text.foregroundStyle(.white).offset(x: offsets[i].0, y: offsets[i].1)
            }
            text.foregroundStyle(.black).blendMode(.destinationOut)
        }
        .compositingGroup()
        .fixedSize()
        let r = ImageRenderer(content: view)
        r.scale = 3
        let ui = r.uiImage ?? UIImage()
        return (Image(uiImage: ui).renderingMode(.template), ui.size)
    }
}

enum BigTypeLook {
    static let bg: [RGB] = [(11, 16, 32), (58, 20, 92), (255, 84, 20)]
    static let inkStops: [RGB] = [(201, 210, 255), (255, 240, 222), (255, 244, 230)]

    static func ink(_ v: Double) -> Color { v >= 0.9 ? hex(0x0A0604) : col(inkStops, v) }
    static func bgSolid(_ v: Double) -> Color { col(bg, v) }

    static func mood(_ v: Double) -> String {
        switch v {
        case ..<0.15: "Drifting"
        case ..<0.32: "Chilled"
        case ..<0.5: "Mellow"
        case ..<0.66: "Cruising"
        case ..<0.82: "Driving"
        case ..<0.94: "Intense"
        default: "Full send"
        }
    }

    static func weight(_ w: Double) -> Font.Weight {
        switch w {
        case ..<150: .ultraLight
        case ..<250: .thin
        case ..<350: .light
        case ..<450: .regular
        case ..<550: .medium
        case ..<650: .semibold
        case ..<750: .bold
        case ..<850: .heavy
        default: .black
        }
    }

    static func width(_ stretch: Double) -> Font.Width {
        switch stretch {
        case 125...: .expanded
        case 95...: .standard
        case 70...: .condensed
        default: .compressed
        }
    }
}

extension DesignStyles {
    static func bigType(_ g: inout GraphicsContext, _ f: DesignFrame) {
        let s = f.s, v = f.v, inten = f.inten
        let pulse = pulse5(f)
        let top = f.live ? max(0, (v - 0.9) / 0.1) : 0
        let d = s.time - s.drop
        let kick = d < 0.45 && f.live ? 1 - d / 0.45 : 0
        let flip = v >= 0.9
        let ink = BigTypeLook.ink(v), bgSolid = BigTypeLook.bgSolid(v)
        let L = f.L

        // Background
        if flip {
            g.fill(fullRect(L), bgSolid)
        } else {
            g.fill(fullRect(L), with: .linearGradient(Gradient(colors: [bgSolid, col(BigTypeLook.bg, v * 0.8)]),
                                                      startPoint: .zero, endPoint: CGPoint(x: 0, y: L.h)))
        }

        // Scrolling outlined mood rows
        let assets = f.bigType
        let unit: GraphicsContext.ResolvedImage? = assets.map {
            var r = g.resolve($0.rowUnit); r.shading = .color(ink); return r
        }
        for (i, y) in [196.0, 292, 388, 484, 664].map(L.y).enumerated() {
            guard let unit, let assets else { break }
            let dir: Double = i % 2 == 1 ? 1 : -1
            let tx = -520 + sin(s.phase * 0.5 + Double(i) * 1.7) * 380 * dir
            var row = g
            row.opacity = 0.1 + 0.16 * v
            let cy = y + 38 * L.ky
            row.translateBy(x: tx, y: cy)
            row.scaleBy(x: L.k, y: L.k)
            row.concatenate(CGAffineTransform(a: 1, b: 0, c: tan(-14 * inten * .pi / 180), d: 1, tx: 0, ty: 0))
            row.translateBy(x: 0, y: -cy)
            let uw = assets.rowUnitSize.width
            // Only the copies that can be on screen.
            let first = max(0, Int(floor((-tx - 120) / (uw * L.k))))
            let last = Int(ceil((L.w - tx + 120) / (uw * L.k)))
            for k in first...max(first, last) {
                row.draw(unit, in: CGRect(origin: CGPoint(x: Double(k) * uw, y: y), size: assets.rowUnitSize))
            }
        }

        // The number
        let size = 150 + 50 * v
        var n = g
        let cx = L.cx, cy = L.y(405)
        n.translateBy(x: cx + sin(s.time * 86) * top * 3, y: cy + cos(s.time * 63) * top * 3)
        n.scaleBy(x: 1 + 0.05 * pulse * (0.4 + 0.6 * inten) + 0.1 * kick,
                  y: (1 + 1.05 * v * v) * (1 + 0.06 * pulse * (0.4 + 0.6 * inten) + 0.1 * kick))
        n.concatenate(CGAffineTransform(a: 1, b: 0, c: tan(-9 * inten * .pi / 180), d: 1, tx: 0, ty: 0))
        if let assets = f.bigType {
            // The cached 200-pt word, scaled to this size and to fit the width.
            let ws = assets.wordSize
            let wordScale: Double
            if L.legacy {
                let k = size / 200
                wordScale = k * min(1, 340 / max(ws.width * k, 1))
            } else {
                // Off a phone the hero spans the width, as tall as the screen allows.
                let stretch = 1 + 1.05 * v * v
                // Centred, so as wide as the nearer side allows, clear of the rail.
                let half = min(L.cx - L.left, L.right - 24 - L.cx)
                wordScale = min(2 * half / max(ws.width, 1),
                                L.h * 0.36 / max(ws.height * stretch, 1))
            }
            n.scaleBy(x: wordScale, y: wordScale)
            var word = n.resolve(assets.word); word.shading = .color(ink)
            n.draw(word, in: CGRect(x: -ws.width / 2, y: -ws.height / 2, width: ws.width, height: ws.height))
        }

        // Mood + BPM line
        g.text(Text(f.pips).font(.system(size: 26)).tracking(6).foregroundStyle(ink), L.left, L.y(606))
        g.text(Text("INTENSITY").font(.system(size: 13, weight: .semibold)).tracking(2.08).foregroundStyle(ink),
               L.right, L.y(636), anchor: .bottomTrailing)

        // Rail on the right edge
        let railX = L.legacy ? 389 : L.w - L.inset.trailing - 13
        g.fill(Path(CGRect(x: railX, y: L.y(130), width: 3, height: L.y(560))),
               flip ? hex(0x0A0604, 0.3) : .white.opacity(0.25))
        g.fill(Path(CGRect(x: railX - 6, y: L.y(130) + (1 - v) * L.y(556), width: 15, height: 4)), ink)

        // Top: source, title, artist
        g.text(Text(f.source.uppercased()).font(.system(size: 13, weight: .semibold)).tracking(2.08)
                .foregroundStyle(ink), L.left, L.topRow, anchor: .leading)
        let info = Text(f.title.uppercased()).font(.system(size: 26, weight: .heavy)).foregroundStyle(ink)
            + Text("\n") + Text(f.artist.uppercased()).font(.system(size: 15, weight: .medium)).tracking(1.2).foregroundStyle(ink)
        g.text(info, in: CGRect(x: L.left, y: L.topRow + 40,
                                width: L.legacy ? 338 : min(L.right - L.left - 16, 560), height: 110))
    }
}

// MARK: - 07 Level Meter

extension DesignStyles {
    static func segColor(_ i: Int) -> RGB {
        i < 10 ? (0, 229, 255) : i < 17 ? (170, 255, 0) : i < 21 ? (255, 176, 0) : (255, 45, 85)
    }

    static func rgb(_ c: RGB, _ a: Double = 1) -> Color {
        Color(.sRGB, red: c.0 / 255, green: c.1 / 255, blue: c.2 / 255, opacity: a)
    }

    static func levelMeter(_ g: inout GraphicsContext, _ f: DesignFrame) {
        let s = f.s, v = f.v, inten = f.inten
        let pulse = pulse5(f)
        let d = s.time - s.drop
        let kick = d < 0.5 && f.live ? 1 - d / 0.5 : 0
        let level = f.live ? min(1, v + pulse * 0.09 * v) : v
        let lit = max(1, Int((level * 24).rounded()))
        let topC = segColor(lit - 1)
        let ink = hex(0xEEF2F6)
        let L = f.L
        let mt = L.meterTop, mh = L.meterHeight, mb = mt + mh

        g.fill(fullRect(L), hex(0x07080A))
        g.radialBackground(L, center: CGPoint(x: L.cx, y: 0.48 * L.h),
                           inner: rgb(topC, 0.1 + 0.16 * inten + 0.14 * pulse * (0.4 + 0.6 * inten) + 0.2 * kick),
                           outer: .clear, at: 0.7)
        var scan = Path()
        for y in stride(from: 0.0, to: L.h, by: 3) { scan.addRect(CGRect(x: 0, y: y, width: L.w, height: 1)) }
        g.fill(scan, .white.opacity(0.035))

        // Top
        g.text(Text(f.source.uppercased()).font(.system(size: 13, weight: .semibold)).tracking(2.34)
                .foregroundStyle(ink.opacity(0.78)), L.left, L.topRow, anchor: .leading)
        let info = Text(f.title).font(.system(size: 26, weight: .bold)).foregroundStyle(ink)
            + Text("\n") + Text(f.artist).font(.system(size: 15)).foregroundStyle(ink.opacity(0.78))
        g.text(info, in: CGRect(x: L.left, y: L.topRow + 32, width: L.right - L.left, height: 70))

        // Side bars: as many as fit either side of the meter (three a side on a phone).
        let leftBars = Array(stride(from: L.left, through: L.cx - 115 - 16, by: 22))
        let rightBars = Array(stride(from: L.right - 16, through: L.cx + 115, by: -22).reversed())
        for (i, x) in (leftBars + rightBars).enumerated() {
            let di = Double(i)
            let lvl = f.live
                ? v * (0.3 + 0.7 * abs(sin(s.beat * .pi * (0.5 + Double(i % 3) * 0.5) + di * 1.3))) * (0.75 + 0.25 * pulse)
                : v * 0.7
            let h = max(6, (lvl * mh / 9).rounded() * 9)
            var p = Path()
            var y = mb
            while y > mb - h { p.addRect(CGRect(x: x, y: max(y - 6, mb - h), width: 16, height: min(6, y - (mb - h)))); y -= 9 }
            g.fill(p, rgb(segColor(Int((lvl * 23).rounded())), 0.45 + 0.4 * v))
        }

        // Main meter
        let glowR = 8 + 10 * inten + 14 * kick
        // One blurred layer for every lit segment's glow (one blur pass,
        // not one per segment).
        var glows: [(Path, Color)] = []
        for k in 0..<24 {
            let i = 23 - k, on = i < lit
            let pitch = mh / 24
            let rect = CGRect(x: L.cx - 85, y: mt + Double(k) * pitch, width: 170, height: pitch * 14 / 19)
            let seg = Path(roundedRect: rect, cornerRadius: 3)
            if on {
                let breathe = f.live ? 0.62 + 0.38 * sin(s.phase * 2.4 - Double(i) * 0.45) : 1
                let o = breathe + (1 - breathe) * inten
                glows.append((seg, rgb(segColor(i), 0.8 * o)))
                var l = g; l.opacity = o
                l.fill(seg, i == lit - 1 ? .white : rgb(segColor(i)))
            } else {
                g.fill(seg, .white.opacity(0.07))
            }
        }
        g.drawLayer { l in
            l.addFilter(.blur(radius: glowR / 2))
            for (p, c) in glows { l.fill(p, c) }
        }
        let peak = f.live ? s.peak : v
        let peakRect = Path(roundedRect: CGRect(x: L.cx - 97, y: mt + (1 - peak) * mh - 8, width: 194, height: 4), cornerRadius: 2)
        var pl = g; pl.addFilter(.shadow(color: .white, radius: 5)); pl.fill(peakRect, .white)

        // Readout
        let mood = v < 0.2 ? "LOW" : v < 0.42 ? "WARM" : v < 0.7 ? "LOUD" : v < 0.88 ? "HOT" : "CLIPPING"
        let word = Text(mood).font(.system(size: 64, weight: .bold, design: .monospaced))
            .foregroundStyle(rgb(topC))
        var wl = g
        let fit = wl.fitScale(word, maxWidth: 250)
        let ry = L.meterReadoutY
        wl.translateBy(x: L.left, y: ry); wl.scaleBy(x: fit, y: fit); wl.translateBy(x: -L.left, y: -ry)
        wl.text(word, L.left, ry, anchor: .leading,
                glow: rgb(topC, 0.7), glowRadius: (10 + 20 * inten + 14 * pulse * (0.4 + 0.6 * inten)) / 2)
        g.text(Text("LEVEL").font(.system(size: 13, weight: .semibold)).tracking(2.6)
                .foregroundStyle(ink.opacity(0.78)), L.right, ry - 18, anchor: .topTrailing)
        g.text(Text(f.pips).font(.system(size: 15)).tracking(3)
                .foregroundStyle(rgb(topC)), L.right, ry + 4, anchor: .topTrailing)
    }
}
