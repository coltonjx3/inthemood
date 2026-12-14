import SwiftUI

/// The whole app, really: artwork, title/artist, a big vertical tempo slider,
/// play/pause and skip — all sitting on a background that slows down and
/// cools off as you drag down, and heats up and races as you crank it up.
struct PlayerView: View {
    @Environment(ServiceSession.self) private var services
    @Environment(MoodSession.self) private var mood
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var showSourcePicker = false
    @State private var isDragging = false

    private var nowPlaying: NowPlayingInfo? {
        #if DEBUG
        if let demo = mood.demoNowPlaying { return demo }
        #endif
        return services.nowPlaying
    }

    var body: some View {
        @Bindable var mood = mood
        let theme = VibeTheme(mood.sliderValue)

        ZStack {
            VibeBackground(value: mood.sliderValue, bpm: Double(mood.targetBPM))

            VStack(spacing: 0) {
                topBar
                Spacer(minLength: 8)
                artwork(theme: theme)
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
                .frame(height: 340)
                .padding(.horizontal, 24)

                statusLine
                    .frame(minHeight: 28)
                    .padding(.top, 8)
            }
            .padding(.bottom, 8)
            .foregroundStyle(.white)
        }
        .animation(.easeInOut(duration: 0.4), value: theme.fontDesign == .rounded)
        .sheet(isPresented: $showSourcePicker) {
            SourcePickerView()
        }
        .task {
            services.startMonitoring()
            if mood.pool.isEmpty, let source = services.source {
                try? await services.loadTracks(for: source)
                await mood.prepare(tracks: services.tracks)
            }
        }
    }

    // MARK: - Pieces

    private var topBar: some View {
        HStack {
            Text(services.source?.title ?? "In the Mood")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white.opacity(0.7))
            Spacer()
            Menu {
                Button("Choose music…", systemImage: "music.note.list") {
                    showSourcePicker = true
                }
                Section {
                    if let device = services.deviceName {
                        Label("Playing on \(device)", systemImage: "hifispeaker")
                    } else if services.service == .appleMusic {
                        Label("Playing in-app via Apple Music", systemImage: "iphone")
                    } else {
                        Label("Open Spotify once so a device is available", systemImage: "info.circle")
                    }
                    Label("\(mood.analyzedCount) of \(mood.totalCount) tracks have a tempo",
                          systemImage: "waveform")
                }
                Button("Disconnect \(services.service?.displayName ?? "")", role: .destructive) {
                    mood.reset()
                    services.disconnect()
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.body.weight(.bold))
                    .frame(width: 40, height: 40)
                    .background(.white.opacity(0.12), in: Circle())
            }
            .accessibilityLabel("More")
        }
        .padding(.horizontal, 20)
        .padding(.top, 4)
    }

    private func artwork(theme: VibeTheme) -> some View {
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
            .frame(width: 250, height: 250)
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
            Text(nowPlaying?.name ?? "Drag to set the tempo")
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
        let currentBPM = mood.tempo(forTrackID: nowPlaying?.id)
        let shown = isDragging ? mood.targetBPM : (currentBPM ?? mood.targetBPM)

        return VStack(alignment: .leading, spacing: 0) {
            Text(theme.descriptor.uppercased())
                .font(.system(.caption, design: theme.fontDesign, weight: .bold))
                .tracking(2 + 2 * theme.value)
                .foregroundStyle(theme.accent)
                .contentTransition(.interpolate)
                .animation(.snappy, value: theme.descriptor)

            Text("\(shown)")
                .font(.system(size: isDragging ? 104 : 84, weight: theme.titleWeight, design: theme.fontDesign))
                .monospacedDigit()
                .contentTransition(.numericText(value: Double(shown)))
                .animation(.snappy(duration: 0.2), value: shown)
                .animation(.spring(response: 0.35, dampingFraction: 0.7), value: isDragging)
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .shadow(color: theme.accent.opacity(0.6 * theme.intensity), radius: 12)

            Text(isDragging ? "TARGET BPM" : (currentBPM != nil ? "BPM NOW PLAYING" : "BPM"))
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
                Task { await services.togglePlayPause() }
            } label: {
                Image(systemName: services.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 28, weight: .bold))
                    .frame(width: 72, height: 72)
                    .background(.white.opacity(0.18), in: Circle())
                    .contentTransition(.symbolEffect(.replace))
            }
            .disabled(nowPlaying == nil && mood.pool.isEmpty)
            .accessibilityLabel(services.isPlaying ? "Pause" : "Play")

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
            Label(analysis, systemImage: "waveform")
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.7))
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
    return PlayerView().environment(services).environment(mood).preferredColorScheme(.dark)
}

#Preview("Intense") {
    let services = ServiceSession()
    let mood = MoodSession(services: services)
    mood.loadDemo(sliderValue: 0.97)
    return PlayerView().environment(services).environment(mood).preferredColorScheme(.dark)
}
#endif
