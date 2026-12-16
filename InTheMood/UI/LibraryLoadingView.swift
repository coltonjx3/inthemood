import SwiftUI

/// Shown right after connecting: loads the whole library ("Everything" —
/// liked songs + every playlist, deduped), reads tempos, then hands off to
/// the player once enough songs are ready. The source can still be narrowed
/// later from the ⋯ menu.
struct LibraryLoadingView: View {
    @Environment(ServiceSession.self) private var services
    @Environment(MoodSession.self) private var mood
    @Environment(\.screenShape) private var shape

    @State private var errorMessage: String?
    @State private var showSourcePicker = false
    @State private var attempt = 0

    var body: some View {
        ZStack {
            VibeBackground(value: 0.25, bpm: 80)

            VStack(spacing: shape == .compact ? 14 : 18) {
                if let errorMessage {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 40))
                        .foregroundStyle(.orange)
                    Text("Couldn't load your library")
                        .font(.system(.title3, design: .rounded, weight: .semibold))
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.7))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                    HStack {
                        Button("Try again") { self.errorMessage = nil; attempt += 1 }
                            .buttonStyle(.borderedProminent)
                        Button("Choose music…") { showSourcePicker = true }
                            .buttonStyle(.bordered)
                    }
                    .tint(.white)
                    .foregroundStyle(.black)
                } else {
                    ProgressView().controlSize(.large).tint(.white)
                    Text("Reading your whole library")
                        .font(.system(.title3, design: .rounded, weight: .semibold))
                    Text(services.analysisStatus ?? services.loadStatus
                         ?? (mood.isPreparing ? "Finding every song's tempo…" : "Getting started…"))
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.7))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                        .contentTransition(.opacity)
                    Button("Cancel", action: cancel)
                        .buttonStyle(.bordered)
                        .tint(.white)
                        .padding(.top, 8)
                }
            }
            .frame(maxWidth: shape.isPhone ? .infinity : 420)
            .foregroundStyle(.white)
        }
        .sheet(isPresented: $showSourcePicker) { SourcePickerView() }
        .task(id: attempt) { await loadEverything() }
    }

    /// Backs out to the connect screen. Tempos read so far are kept, so
    /// starting again later picks up where this left off.
    private func cancel() {
        mood.reset()
        services.disconnect()
    }

    private func loadEverything() async {
        do {
            try await services.loadTracks(for: .everything)
            // Open the player as soon as a few dozen songs have a tempo; the
            // rest keep loading behind it (its status line shows progress).
            await mood.prepareUntilPlayable(tracks: services.tracks)
            guard !Task.isCancelled else { return }
            services.source = .everything
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
