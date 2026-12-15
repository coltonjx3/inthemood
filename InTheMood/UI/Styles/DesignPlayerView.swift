import SwiftUI

/// Player screen for the prototype-board styles (06, 07, 21–30): one
/// full-screen canvas, press-and-hold-and-slide to set the tempo, release to
/// play a new song, plus the ⋯ menu and play/pause/skip buttons.
struct DesignPlayerView: View {
    let style: PlayerStyle
    @Binding var showSourcePicker: Bool

    @Environment(ServiceSession.self) private var services
    @Environment(MoodSession.self) private var mood
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var state = DesignState()
    @State private var isDragging = false
    @State private var lastTick: Int?

    /// How far a drag moves the tempo across its whole range, in design points
    /// (scaled to the screen's height off a phone).
    private func travel(_ L: DesignLayout) -> Double {
        switch style {
        case .visualizer: L.travel(250)
        case .bigType: L.h * 0.5
        default: L.travel(430)
        }
    }

    var body: some View {
        // The outer reader sees the safe area; the board itself runs edge to edge.
        GeometryReader { outer in
            let i = outer.safeAreaInsets
            let full = CGSize(width: outer.size.width + i.leading + i.trailing,
                              height: outer.size.height + i.top + i.bottom)
            board(DesignLayout(size: full, safe: i))
                #if DEBUG
                .onAppear { LayoutLog.log("player", full, i) }
                .onChange(of: full) { LayoutLog.log("player", full, i) }
                #endif
        }
        .onAppear {
            #if DEBUG
            state.demoFinger = ProcessInfo.processInfo.arguments.contains("-demoFinger")
            #endif
            state.peak = mood.sliderValue
        }
        .onChange(of: mood.dropCount) { state.drop = state.time }
    }

    private func board(_ L: DesignLayout) -> some View {
        GeometryReader { geo in
            let sx = geo.size.width / L.w
            let sy = geo.size.height / L.h

            ZStack(alignment: .topLeading) {
                TimelineView(.animation(minimumInterval: 1.0 / 75, paused: reduceMotion)) { timeline in  // ≤ 60 fps on 120 Hz screens
                    #if DEBUG
                    let s0 = CACurrentMediaTime()
                    let frame = makeFrame(date: timeline.date, layout: L)
                    let _ = PerfLog.shared.recordStep(CACurrentMediaTime() - s0)
                    #else
                    let frame = makeFrame(date: timeline.date, layout: L)
                    #endif
                    Canvas(opaque: true, rendersAsynchronously: true) { context, size in
                        context.scaleBy(x: size.width / frame.L.w, y: size.height / frame.L.h)
                        #if DEBUG
                        let t0 = CACurrentMediaTime()
                        DesignStyles.draw(style, in: &context, frame)
                        PerfLog.shared.record(style: style, draw: CACurrentMediaTime() - t0)
                        #else
                        DesignStyles.draw(style, in: &context, frame)
                        #endif
                    }
                }
                .ignoresSafeArea()

                gestureLayer(L, sx: sx, sy: sy)

                PlayerMenu(showSourcePicker: $showSourcePicker, ink: ink,
                           background: ink.opacity(0.12))
                    .position(x: L.menuX * sx, y: L.topRow * sy)
                    // 21 shows its tempo readout in this corner while you hold.
                    .opacity(style == .visualizer && (isDragging || state.demoFinger) ? 0 : 1)
                    .animation(.easeOut(duration: 0.15), value: isDragging)

                transport(L)
                    .position(x: transportCenter(L).x * sx, y: transportCenter(L).y * sy)

                // Playback problems (no Spotify device, API errors) must stay visible.
                if let message = services.analysisStatus ?? services.loadStatus ?? services.statusMessage ?? mood.prepareError {
                    Label(message, systemImage: (services.analysisStatus ?? services.loadStatus) != nil ? "waveform" : "exclamationmark.circle")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.leading)
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .background(.black.opacity(0.8), in: RoundedRectangle(cornerRadius: 14))
                        // Top-left row (over the source label), clear of the ⋯ button.
                        .frame(width: pillWidth(L) * sx, alignment: .leading)
                        .position(x: (pillLeft(L) + pillWidth(L) / 2) * sx, y: L.topRow * sy)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .coordinateSpace(name: "designSpace")
        }
        .ignoresSafeArea()
    }

    private func pillLeft(_ L: DesignLayout) -> Double { L.legacy ? 16 : L.inset.leading + 16 }
    private func pillWidth(_ L: DesignLayout) -> Double {
        L.legacy ? Design.width - 16 - 70 : min(520, L.menuX - 28 - pillLeft(L))
    }

    // MARK: - Frame

    private func makeFrame(date: Date, layout L: DesignLayout) -> DesignFrame {
        state.L = L
        let dragTravel = travel(L)
        let v = mood.sliderValue
        let playing = mood.isPlaying || (mood.nowPlaying == nil)
        if style == .adaptive {
            // Holding: preview along the intensity axis, keeping the song's
            // character. Otherwise: the playing song's own place on the map.
            let song = mood.vibePoint(forTrackID: mood.nowPlaying?.id)
            let holding = isDragging || state.demoFinger
            let character = song?.character ?? 0.5
            state.mapTarget = holding || song == nil
                ? (mood.intensityRank(v), character)
                : (song!.intensity, character)
            state.mapFast = holding
        }
        if reduceMotion {
            state.still()
        } else {
            state.step(date: date, v: v, bpm: mood.beatBPM(isDragging: isDragging),
                       songBeat: mood.beatPosition(at: date), playing: playing, style: style, travel: dragTravel)
        }
        var frame = DesignFrame(t: date.timeIntervalSinceReferenceDate, s: state, L: L, v: v, live: !reduceMotion,
                           source: services.source?.title ?? "In the Mood",
                           title: Self.short(mood.nowPlaying?.name ?? "Press and hold to start"),
                           artist: mood.nowPlaying?.artist ?? (mood.isPreparing ? "Reading your library…" : "Your whole library"),
                           playing: playing)
        if style == .bigType { frame.bigType = BigTypeCache.shared.assets(v: v) }
        if style == .dotGrid {
            // The pad: while holding it follows the target. After you let go
            // it stays where you dropped it; if a song started some other way
            // (e.g. in Spotify), it sits on that song's own spot.
            let holding = isDragging || state.demoFinger
            if let id = mood.nowPlaying?.id, id != mood.lastPickedID, mood.padDrop != nil { mood.forgetPadDrop() }
            let ownSpot = mood.padPoint(forTrackID: mood.nowPlaying?.id)
            let song = holding ? ownSpot : mood.padDrop ?? ownSpot
            if !holding, mood.padDrop == nil, let ownSpot { mood.brightnessTarget = ownSpot.1 }
            let target = holding || song == nil ? (mood.padIntensityTarget, mood.brightnessTarget) : song!
            var shown = state.padShown ?? target
            let k: Double = reduceMotion ? 1 : min(1, (holding ? 14.0 : 4.0) / 60)
            shown.0 += (target.0 - shown.0) * k; shown.1 += (target.1 - shown.1) * k
            state.padShown = shown
            let dims = DesignStyles.dotGridDims(L)
            let padRows = dims.r1 - dims.r0 + 1
            frame.pad = PadInfo(point: shown, song: song, density: mood.padDensity(cols: dims.cols, rows: padRows),
                                cols: dims.cols, rows: padRows, holding: holding)
        }
        return frame
    }

    /// Skip: another song from the same spot (on the Dot Grid, the same pad spot).
    private func skip() {
        Task { if style == .dotGrid { await mood.playNextOnPad() } else { await mood.playNext() } }
    }

    /// Canvas text can't line-limit, so keep long titles to about two lines.
    private static func short(_ s: String) -> String {
        s.count > 34 ? String(s.prefix(33)).trimmingCharacters(in: .whitespaces) + "…" : s
    }

    // MARK: - Gesture

    @ViewBuilder
    private func gestureLayer(_ L: DesignLayout, sx: Double, sy: Double) -> some View {
        let meter = style == .levelMeter
        let dragTravel = travel(L)
        // 07 drags inside the meter only, absolute; everything else anywhere, relative.
        let rect = meter
            ? CGRect(x: (L.cx - 97) * sx, y: (L.meterTop - 10) * sy, width: 194 * sx, height: (L.meterHeight + 20) * sy)
            : CGRect(x: 0, y: 0, width: L.w * sx, height: L.h * sy)

        Color.clear
            .contentShape(Rectangle())
            .frame(width: rect.width, height: rect.height)
            .offset(x: rect.minX, y: rect.minY)
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named("designSpace"))
                    .onChanged { g in
                        if !state.dragging {
                            state.dragging = true
                            state.dragStart = Date()
                            isDragging = true
                            state.t0 = mood.sliderValue
                            state.y0 = g.startLocation.y
                            state.x0 = g.startLocation.x
                            state.b0 = mood.brightnessTarget
                            state.trail.removeAll()
                            state.fx = g.location.x / sx; state.fy = g.location.y / sy
                            state.pfx = state.fx; state.pfy = state.fy
                            state.fvx = 0; state.fvy = 0
                            lastTick = Int(mood.sliderValue * 12)
                            Haptics.grab()
                        }
                        let t: Double = meter
                            ? 1 - (g.location.y / sy - L.meterTop) / L.meterHeight
                            : state.t0 + (state.y0 - g.location.y) / (dragTravel * sy)
                        if style == .dotGrid {
                            // The pad is absolute: the spot under your finger is the target
                            // (up = intense, right = bright), clamped to the grid.
                            let d = DesignStyles.dotGridDims(L)
                            let top = d.gy + Double(d.r0) * 34, h = Double(d.r1 - d.r0) * 34, w = Double(d.cols - 1) * 34
                            let b = clamp01((g.location.x / sx - d.gx) / w)
                            let i = clamp01(1 - (g.location.y / sy - top) / h)
                            mood.brightnessTarget = b
                            mood.padIntensity = i
                            mood.sliderValue = mood.sliderValue(atRank: i)
                        } else {
                            mood.sliderValue = clamp01(t)
                        }
                        state.fx = g.location.x / sx
                        state.fy = g.location.y / sy
                        if reduceMotion { state.peak = mood.sliderValue }
                        let tick = Int(mood.sliderValue * 12)
                        if tick != lastTick {
                            lastTick = tick
                            Haptics.tick(value: mood.sliderValue)
                        }
                    }
                    .onEnded { g in
                        state.dragging = false
                        isDragging = false
                        if style == .dotGrid {
                            // A quick tap on the grid does nothing; a hold or a slide drops the dot.
                            let moved = hypot(g.translation.width, g.translation.height) > 10
                            if moved || Date().timeIntervalSince(state.dragStart) > 0.35 {
                                Task { await mood.playNextOnPad() }
                            }
                        }
                        else { Task { await mood.playNext() } }
                    }
            )
            .accessibilityElement()
            .accessibilityLabel("Intensity")
            .accessibilityValue("\(Int((mood.sliderValue * 100).rounded())) percent intensity")
            .accessibilityHint("Press and hold, then slide up or down")
            .accessibilityAdjustableAction { direction in
                let step = 5.0 / 120
                mood.sliderValue = clamp01(mood.sliderValue + (direction == .increment ? step : -step))
                Task { await mood.playNext() }
            }
    }

    // MARK: - Chrome

    private var ink: Color {
        switch style {
        case .bigType: BigTypeLook.ink(mood.sliderValue)
        case .elastic: hex(0x15120F)
        case .levelMeter: hex(0xEEF2F6)
        case .visualizer: hex(0xF4F2FF)
        default: .white
        }
    }

    private func transportCenter(_ L: DesignLayout) -> CGPoint {
        switch style {
        case .bigType: L.bigTypeTransport
        case .levelMeter: L.meterTransport
        default: L.transport
        }
    }

    @ViewBuilder
    private func transport(_ L: DesignLayout) -> some View {
        switch style {
        case .bigType:
            let v = mood.sliderValue
            let ink = BigTypeLook.ink(v), bg = BigTypeLook.bgSolid(v)
            HStack(spacing: 12) {
                Button { Task { await mood.togglePlayPause() } } label: {
                    Text(mood.isPlaying ? "PAUSE" : "PLAY")
                        .font(.system(size: 18, weight: .heavy)).tracking(3.6)
                        .foregroundStyle(bg)
                        .frame(maxWidth: .infinity, minHeight: 64)
                        .background(ink)
                }
                .accessibilityLabel("Play or pause")
                Button { skip() } label: {
                    Text("SKIP")
                        .font(.system(size: 18, weight: .heavy)).tracking(3.6)
                        .foregroundStyle(ink)
                        .frame(maxWidth: .infinity, minHeight: 64)
                        .overlay(Rectangle().strokeBorder(ink, lineWidth: 2))
                }
                .accessibilityLabel("Skip to another song at this tempo")
            }
            .buttonStyle(.plain)
            .frame(width: L.bigTypeTransportWidth)

        case .levelMeter:
            HStack(spacing: 12) {
                Button { Task { await mood.togglePlayPause() } } label: {
                    Image(systemName: mood.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(hex(0x07080A))
                        .frame(width: 72, height: 60)
                        .background(hex(0xEEF2F6), in: RoundedRectangle(cornerRadius: 8))
                }
                .accessibilityLabel(mood.isPlaying ? "Pause" : "Play")
                Button { skip() } label: {
                    Image(systemName: "forward.end.fill")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(hex(0xEEF2F6))
                        .frame(width: 60, height: 60)
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(hex(0xEEF2F6, 0.5), lineWidth: 2))
                }
                .accessibilityLabel("Skip to another song at this tempo")
            }
            .buttonStyle(.plain)

        default:
            let fill = style == .elastic ? hex(0x15120F) : ink
            let glyph = style == .elastic ? hex(0xF5F3EC) : (style == .water ? hex(0x052234) : hex(0x0B0A18))
            let ring = style == .visualizer ? ink.opacity(0.8) : ink
            HStack(spacing: 12) {
                Button { Task { await mood.togglePlayPause() } } label: {
                    Image(systemName: mood.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(glyph)
                        .frame(width: 62, height: 62)
                        .background(fill, in: Circle())
                }
                .accessibilityLabel(mood.isPlaying ? "Pause" : "Play")
                Button { skip() } label: {
                    Image(systemName: "forward.end.fill")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(ink)
                        .frame(width: 50, height: 50)
                        .overlay(Circle().strokeBorder(ring, lineWidth: 2))
                }
                .accessibilityLabel("Skip to another song at this tempo")
            }
            .buttonStyle(.plain)
        }
    }
}

#if DEBUG
/// Debug-only frame stats, logged every 3 s with `-perfLog`: how often the
/// display link fires and how late (main-thread hitches), and how many
/// canvas frames were drawn and how long drawing took.
final class PerfLog: NSObject {
    static let shared = PerfLog()
    private let on = ProcessInfo.processInfo.arguments.contains("-perfLog")
    private let lock = NSLock()
    private var style = ""
    private var start = CACurrentMediaTime(), draws = 0, total = 0.0, worst = 0.0
    private var link: CADisplayLink?
    private var ticks = 0, late = 0, lastTick = 0.0, worstGap = 0.0

    private var steps = 0, stepTotal = 0.0, stepWorst = 0.0

    /// Time spent updating the frame's state (Adaptive's point field lives here).
    func recordStep(_ t: Double) {
        guard on else { return }
        lock.lock(); defer { lock.unlock() }
        steps += 1; stepTotal += t; stepWorst = max(stepWorst, t)
    }

    func record(style: PlayerStyle, draw: Double) {
        guard on else { return }
        lock.lock(); defer { lock.unlock() }
        self.style = style.rawValue
        draws += 1; total += draw; worst = max(worst, draw)
        if link == nil {
            DispatchQueue.main.async { self.startLink() }
        }
    }

    private func startLink() {
        guard link == nil else { return }
        let l = CADisplayLink(target: self, selector: #selector(tick(_:)))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 60, preferred: 60)
        l.add(to: .main, forMode: .common)
        link = l
    }

    @objc private func tick(_ l: CADisplayLink) {
        let now = l.timestamp
        if lastTick > 0 {
            let gap = now - lastTick
            worstGap = max(worstGap, gap)
            if gap > 1.5 / 60 { late += Int((gap * 60).rounded()) - 1 }
        }
        lastTick = now
        ticks += 1
        let t = CACurrentMediaTime()
        guard t - start >= 3 else { return }
        lock.lock()
        let span = t - start
        NSLog("%@", String(format: "PERF %@ link=%.1f/s dropped=%d worst_gap=%.0fms canvas=%.1f/s draw_avg=%.2fms draw_max=%.2fms step_avg=%.2fms step_max=%.2fms",
                           style, Double(ticks) / span, late, worstGap * 1000, Double(draws) / span,
                           draws > 0 ? total / Double(draws) * 1000 : 0, worst * 1000,
                           steps > 0 ? stepTotal / Double(steps) * 1000 : 0, stepWorst * 1000))
        steps = 0; stepTotal = 0; stepWorst = 0
        start = t; draws = 0; total = 0; worst = 0; ticks = 0; late = 0; worstGap = 0
        lock.unlock()
    }
}
#endif
