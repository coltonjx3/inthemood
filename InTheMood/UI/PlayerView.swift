import SwiftUI

struct PlayerView: View {
    @Environment(ServiceSession.self) private var services
    @Environment(MoodSession.self) private var mood

    @State private var showSourcePicker = false

    var body: some View {
        @Bindable var mood = mood

        NavigationStack {
            VStack(spacing: 24) {
                Spacer(minLength: 0)

                artwork
                trackInfo

                Spacer(minLength: 0)

                VibeSliderView(value: $mood.sliderValue) {
                    Task { await mood.playNext() }
                }
                .padding(.horizontal, 24)

                transportControls

                statusBanner
            }
            .padding(.bottom, 24)
            .navigationTitle(services.source?.title ?? "In the Mood")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Source", systemImage: "music.note.list") {
                        showSourcePicker = true
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Disconnect \(services.service?.displayName ?? "")", role: .destructive) {
                            mood.reset()
                            services.disconnect()
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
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
    }

    private var artwork: some View {
        AsyncImage(url: services.nowPlaying?.artworkURL) { image in
            image.resizable().aspectRatio(contentMode: .fit)
        } placeholder: {
            ZStack {
                RoundedRectangle(cornerRadius: 16).fill(.quaternary)
                Image(systemName: "music.note")
                    .font(.system(size: 60))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 280, height: 280)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .shadow(radius: 12, y: 6)
    }

    private var trackInfo: some View {
        VStack(spacing: 4) {
            Text(services.nowPlaying?.name ?? "Set the vibe to start")
                .font(.title3.bold())
                .lineLimit(2)
                .multilineTextAlignment(.center)
            Text(services.nowPlaying?.artist
                 ?? mood.analyzedCountLabel)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 24)
    }

    private var transportControls: some View {
        HStack(spacing: 48) {
            Button {
                Task { await services.togglePlayPause() }
            } label: {
                Image(systemName: services.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: 64))
            }
            .disabled(services.nowPlaying == nil && mood.pool.isEmpty)

            Button {
                Task { await mood.playNext() }
            } label: {
                Image(systemName: "forward.end.circle.fill")
                    .font(.system(size: 44))
            }
            .disabled(mood.pool.isEmpty)
        }
        .tint(.primary)
        .overlay(alignment: .trailing) {
            if mood.isPreparing {
                ProgressView().padding(.trailing, 8)
            }
        }
    }

    @ViewBuilder
    private var statusBanner: some View {
        if let analysis = services.analysisStatus {
            Label(analysis, systemImage: "waveform")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } else if let message = services.statusMessage ?? mood.prepareError {
            Label(message, systemImage: "exclamationmark.circle")
                .font(.footnote)
                .foregroundStyle(.orange)
                .multilineTextAlignment(.center)
                .padding(.horizontal)
        } else if let device = services.deviceName {
            Label("Playing on \(device)", systemImage: "hifispeaker")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } else if services.service == .appleMusic {
            Label("Playing in-app via Apple Music", systemImage: "iphone")
                .font(.footnote)
                .foregroundStyle(.tertiary)
        } else {
            Label("Tip: open Spotify once so a device is available", systemImage: "info.circle")
                .font(.footnote)
                .foregroundStyle(.tertiary)
        }
    }
}

private extension MoodSession {
    var analyzedCountLabel: String {
        "\(analyzedCount) of \(totalCount) tracks analyzed"
    }
}
