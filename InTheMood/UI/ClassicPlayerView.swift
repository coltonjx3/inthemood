import SwiftUI

/// The whole app, really: artwork, title/artist, a big vertical tempo slider,
/// play/pause and skip — all sitting on a background that slows down and
/// cools off as you drag down, and heats up and races as you crank it up.
struct ClassicPlayerView: View {
    @Environment(ServiceSession.self) private var services
    @Environment(MoodSession.self) private var mood
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.screenShape) private var shape

    @Binding var showSourcePicker: Bool
    @State private var isDragging = false

    private var nowPlaying: NowPlayingInfo? { mood.nowPlaying }

    var body: some View {
        let theme = VibeTheme(mood.sliderValue)

        ZStack {
            VibeBackground(value: mood.sliderValue, bpm: mood.beatBPM(isDragging: isDragging))

            if shape.isPhone {
                column(theme: theme, artSize: 250, sliderHeight: 340)
            } else {
                // Off a phone: the same column, at most 420 wide and centred,
                // with the artwork and slider sized to the height there is.
                GeometryReader { geo in
                    let h = geo.size.height
                    VStack(spacing: 0) {
                        topBar
                        column(theme: theme, artSize: min(250, max(110, h * 0.25)),
                               sliderHeight: min(340, max(200, h * 0.42)), topBar: false)
                            .frame(maxWidth: 420)
                    }
                    .frame(width: geo.size.width)
                }
            }
        }
        .animation(.easeInOut(duration: 0.4), value: theme.fontDesign == .rounded)
    }

    // MARK: - Pieces

    private func column(theme: VibeTheme, artSize: CGFloat, sliderHeight: CGFloat,
                        topBar showTopBar: Bool = true) -> some View {
        @Bindable var mood = mood
        return VStack(spacing: 0) {
            if showTopBar { topBar }
            Spacer(minLength: 8)
            artwork(theme: theme, size: artSize)
            trackInfo(theme: theme)
                .padding(.top, 20)
            Spacer(minLength: 12)

            HStack(alignment: .bottom, spacing: 12) {
                tempoReadout(theme: theme)
                TempoSliderView(value: $mood.sliderValue, isDragging: $isDragging,
                                dropTrigger: mood.dropCount) {
                    Task { await mood.playNext() }
                }
                .frame(width: 104)
            }
            .frame(height: sliderHeight)
            .padding(.horizontal, 24)

            statusLine
                .frame(minHeight: 28)
                .padding(.top, 8)
        }
        .padding(.bottom, 8)
        .foregroundStyle(.white)
    }

    private var topBar: some View {
        HStack {
            Text(services.source?.title ?? "In the Mood")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white.opacity(0.7))
            Spacer()
            PlayerMenu(showSourcePicker: $showSourcePicker)
        }
        .padding(.horizontal, 20)
        .padding(.top, 4)
    }

    private func artwork(theme: VibeTheme, size: CGFloat) -> some View {
        let reduceMotion = reduceMotion
        return TimelineView(.animation(paused: reduceMotion || theme.shake == 0)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let jitter = reduceMotion ? 0 : theme.shake * 2.5
            AsyncImage(url: nowPlaying?.artworkURL) { image in
                image.resizable().aspectRatio(contentMode: .fill)
            } placeholder: {
                ZStack {
                    LinearGradient(colors: theme.blobs, startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "waveform")
                        .font(.system(size: 64, weight: theme.titleWeight))
                        .foregroundStyle(.white.opacity(0.85))
                }
            }
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: 24 - 10 * theme.value, style: .continuous))
            .shadow(color: theme.accent.opacity(0.35 + 0.4 * theme.intensity),
                    radius: 18 + 22 * theme.intensity, y: 8)
            .offset(x: jitter * sin(t * 71), y: jitter * cos(t * 53))
        }
        .keyframeAnimator(initialValue: 1.0, trigger: mood.dropCount) { content, scale in
            content.scaleEffect(reduceMotion ? 1 : scale)
        } keyframes: { _ in
            CubicKeyframe(0.9, duration: 0.12)
            SpringKeyframe(1.05, duration: 0.25, spring: .bouncy)
            SpringKeyframe(1.0, duration: 0.4, spring: .smooth)
        }
        .id(nowPlaying?.id)
        .transition(.opacity.combined(with: .scale(scale: 0.95)))
        .animation(.smooth, value: nowPlaying?.id)
    }

    private func trackInfo(theme: VibeTheme) -> some View {
        VStack(spacing: 4) {
            Text(nowPlaying?.name ?? "Drag to set the mood")
                .font(.system(.title2, design: theme.fontDesign, weight: theme.titleWeight))
                .lineLimit(2)
                .multilineTextAlignment(.center)
            Text(nowPlaying?.artist ?? (mood.isPreparing ? "Reading your library…" : "Let go to play a song"))
                .font(.system(.callout, design: theme.fontDesign))
                .foregroundStyle(.white.opacity(0.7))
                .lineLimit(1)
        }
        .padding(.horizontal, 28)
    }

    private func tempoReadout(theme: VibeTheme) -> some View {
        let level = max(1, min(5, Int((theme.value * 5).rounded(.up))))
        let pips = String(repeating: "●", count: level) + String(repeating: "○", count: 5 - level)

        return VStack(alignment: .leading, spacing: 0) {
            Text("INTENSITY  \(pips)")
                .font(.system(.caption, design: theme.fontDesign, weight: .bold))
                .tracking(2)
                .foregroundStyle(theme.accent)

            // The mood word is the headline (no BPM number).
            Text(theme.descriptor)
                .font(.system(size: isDragging ? 64 : 52, weight: theme.titleWeight, design: theme.fontDesign))
                .contentTransition(.interpolate)
                .animation(.snappy, value: theme.descriptor)
                .animation(.spring(response: 0.35, dampingFraction: 0.7), value: isDragging)
                .minimumScaleFactor(0.4)
                .lineLimit(1)
                .shadow(color: theme.accent.opacity(0.6 * theme.intensity), radius: 12)

            Text(isDragging ? "LET GO TO PLAY" : "NOW")
                .font(.system(.caption2, design: theme.fontDesign, weight: .semibold))
                .tracking(1.5)
                .foregroundStyle(.white.opacity(0.6))

            Spacer(minLength: 0)

            transportControls
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var transportControls: some View {
        HStack(spacing: 18) {
            Button {
                Task { await mood.togglePlayPause() }
            } label: {
                Image(systemName: mood.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 28, weight: .bold))
                    .frame(width: 72, height: 72)
                    .background(.white.opacity(0.18), in: Circle())
                    .contentTransition(.symbolEffect(.replace))
            }
            .disabled(nowPlaying == nil && mood.pool.isEmpty)
            .accessibilityLabel(mood.isPlaying ? "Pause" : "Play")

            Button {
                Task { await mood.playNext() }
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 22, weight: .bold))
                    .frame(width: 56, height: 56)
                    .background(.white.opacity(0.12), in: Circle())
            }
            .disabled(mood.pool.isEmpty)
            .accessibilityLabel("Skip")

            if mood.isPreparing {
                ProgressView().tint(.white)
            }
        }
        .buttonStyle(.plain)
    }

    /// Only shown when something needs attention.
    @ViewBuilder
    private var statusLine: some View {
        if let analysis = services.analysisStatus {
            HStack(spacing: 10) {
                Label(analysis, systemImage: "waveform")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.7))
                Button("Stop") { mood.stopPreparing() }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .accessibilityLabel("Stop reading your library")
            }
        } else if let message = services.statusMessage ?? mood.prepareError {
            Label(message, systemImage: "exclamationmark.circle")
                .font(.footnote)
                .foregroundStyle(.orange)
                .multilineTextAlignment(.center)
                .padding(.horizontal)
        }
    }
}

#if DEBUG
#Preview("Chill") {
    let services = ServiceSession()
    let mood = MoodSession(services: services)
    mood.loadDemo(sliderValue: 0.08)
    return PlayerView().environment(services).environment(mood)
}
#endif
