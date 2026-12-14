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

    /// How far a drag moves the tempo across its whole range, in design points.
    private var travel: Double {
        switch style {
        case .visualizer: 250
        case .bigType: Design.height * 0.5
        default: 430
        }
    }

    var body: some View {
        GeometryReader { geo in
            let sx = geo.size.width / Design.width
            let sy = geo.size.height / Design.height

            ZStack(alignment: .topLeading) {
                TimelineView(.animation(minimumInterval: 1.0 / 60, paused: reduceMotion)) { timeline in
                    let frame = makeFrame(date: timeline.date)
                    Canvas(opaque: true, rendersAsynchronously: true) { context, size in
                        context.scaleBy(x: size.width / Design.width, y: size.height / Design.height)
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

                gestureLayer(sx: sx, sy: sy)

                PlayerMenu(showSourcePicker: $showSourcePicker, ink: ink,
                           background: ink.opacity(0.12))
                    .position(x: (Design.width - 20 - 22) * sx, y: 84 * sy)
                    // 21 shows its tempo readout in this corner while you hold.
                    .opacity(style == .visualizer && (isDragging || state.demoFinger) ? 0 : 1)
                    .animation(.easeOut(duration: 0.15), value: isDragging)

                transport
                    .position(x: transportCenter.x * sx, y: transportCenter.y * sy)

                // Playback problems (no Spotify device, API errors) must stay visible.
                if let message = services.analysisStatus ?? services.loadStatus ?? services.statusMessage ?? mood.prepareError {
                    Label(message, systemImage: (services.analysisStatus ?? services.loadStatus) != nil ? "waveform" : "exclamationmark.circle")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.leading)
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 14))
                        .frame(width: (Design.width - 48) * sx)
                        .position(x: Design.width / 2 * sx, y: 140 * sy)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .coordinateSpace(name: "designSpace")
        }
        .ignoresSafeArea()
        .onAppear {
            #if DEBUG
            state.demoFinger = ProcessInfo.processInfo.arguments.contains("-demoFinger")
            #endif
            state.peak = mood.sliderValue
        }
        .onChange(of: mood.dropCount) { state.drop = state.time }
    }

    // MARK: - Frame

    private func makeFrame(date: Date) -> DesignFrame {
        let v = mood.sliderValue
        let playing = mood.isPlaying || (mood.nowPlaying == nil)
        if reduceMotion {
            state.still()
        } else {
            state.step(date: date, v: v, bpm: mood.beatBPM(isDragging: isDragging),
                       songBeat: mood.beatPosition(at: date), playing: playing, style: style, travel: travel)
        }
        let shownBPM = isDragging || state.demoFinger
            ? mood.targetBPM
            : (mood.tempo(forTrackID: mood.nowPlaying?.id) ?? mood.targetBPM)
        return DesignFrame(s: state, v: v, live: !reduceMotion, bpmText: "\(shownBPM)",
                           source: services.source?.title ?? "In the Mood",
                           title: Self.short(mood.nowPlaying?.name ?? "Press and hold to start"),
                           artist: mood.nowPlaying?.artist ?? (mood.isPreparing ? "Reading your library…" : "Your whole library"),
                           playing: playing)
    }

    /// Canvas text can't line-limit, so keep long titles to about two lines.
    private static func short(_ s: String) -> String {
        s.count > 34 ? String(s.prefix(33)).trimmingCharacters(in: .whitespaces) + "…" : s
    }

    // MARK: - Gesture

    @ViewBuilder
    private func gestureLayer(sx: Double, sy: Double) -> some View {
        let meter = style == .levelMeter
        // 07 drags inside the meter only, absolute; everything else anywhere, relative.
        let rect = meter
            ? CGRect(x: 104 * sx, y: 186 * sy, width: 194 * sx, height: 476 * sy)
            : CGRect(x: 0, y: 0, width: Design.width * sx, height: Design.height * sy)

        Color.clear
            .contentShape(Rectangle())
            .frame(width: rect.width, height: rect.height)
            .offset(x: rect.minX, y: rect.minY)
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named("designSpace"))
                    .onChanged { g in
                        if !state.dragging {
                            state.dragging = true
                            isDragging = true
                            state.t0 = mood.sliderValue
                            state.y0 = g.startLocation.y
                            state.trail.removeAll()
                            state.fx = g.location.x / sx; state.fy = g.location.y / sy
                            state.pfx = state.fx; state.pfy = state.fy
                            state.fvx = 0; state.fvy = 0
                            lastTick = mood.targetBPM / 10
                            Haptics.grab()
                        }
                        let t: Double = meter
                            ? 1 - (g.location.y / sy - 186 - 10) / 456
                            : state.t0 + (state.y0 - g.location.y) / (travel * sy)
                        mood.sliderValue = clamp01(t)
                        state.fx = g.location.x / sx
                        state.fy = g.location.y / sy
                        if reduceMotion { state.peak = mood.sliderValue }
                        let tick = mood.targetBPM / 10
                        if tick != lastTick {
                            lastTick = tick
                            Haptics.tick(value: mood.sliderValue)
                        }
                    }
                    .onEnded { _ in
                        state.dragging = false
                        isDragging = false
                        Task { await mood.playNext() }
                    }
            )
            .accessibilityElement()
            .accessibilityLabel("Tempo")
            .accessibilityValue("\(mood.targetBPM) beats per minute")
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

    private var transportCenter: CGPoint {
        switch style {
        case .bigType: CGPoint(x: Design.width / 2, y: 760 + 32)
        case .levelMeter: CGPoint(x: Design.width - 24 - 72, y: 770 + 30)
        default: CGPoint(x: Design.width - 24 - 62, y: 758 + 31)
        }
    }

    @ViewBuilder
    private var transport: some View {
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
                Button { Task { await mood.playNext() } } label: {
                    Text("SKIP")
                        .font(.system(size: 18, weight: .heavy)).tracking(3.6)
                        .foregroundStyle(ink)
                        .frame(maxWidth: .infinity, minHeight: 64)
                        .overlay(Rectangle().strokeBorder(ink, lineWidth: 2))
                }
                .accessibilityLabel("Skip to another song at this tempo")
            }
            .buttonStyle(.plain)
            .frame(width: Design.width - 48)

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
                Button { Task { await mood.playNext() } } label: {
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
                Button { Task { await mood.playNext() } } label: {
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
/// Debug-only frame stats, printed every 3 s with `-perfLog`.
final class PerfLog {
    static let shared = PerfLog()
    private let on = ProcessInfo.processInfo.arguments.contains("-perfLog")
    private var start = CACurrentMediaTime(), frames = 0, total = 0.0, worst = 0.0

    func record(style: PlayerStyle, draw: Double) {
        guard on else { return }
        frames += 1; total += draw; worst = max(worst, draw)
        let now = CACurrentMediaTime()
        if now - start >= 3 {
            NSLog("%@", String(format: "PERF %@ fps=%.1f draw_avg=%.2fms draw_max=%.2fms",
                         style.rawValue, Double(frames) / (now - start), total / Double(frames) * 1000, worst * 1000))
            start = now; frames = 0; total = 0; worst = 0
        }
    }
}
#endif
