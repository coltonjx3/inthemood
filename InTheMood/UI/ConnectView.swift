import SwiftUI

struct ConnectView: View {
    @Environment(ServiceSession.self) private var services
    @Environment(MoodSession.self) private var mood
    @Environment(\.screenShape) private var shape

    @State private var isConnecting = false

    /// Off a phone: one centred column; on a short screen, a tighter stack.
    private var compact: Bool { shape == .compact }

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.05, green: 0.07, blue: 0.12), Color(red: 0.10, green: 0.03, blue: 0.18)],
                startPoint: .top, endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: compact ? 12 : 16) {
                Spacer()

                Image(systemName: "slider.horizontal.below.sun.max")
                    .font(.system(size: compact ? 46 : 56))
                    .foregroundStyle(.tint)
                Text("In the Mood")
                    .font(.system(size: compact ? 36 : 40, weight: .bold, design: .rounded))
                Text("Your music, matched to your vibe.")
                    .foregroundStyle(.secondary)

                Spacer()

                if !AppConfig.isClientIDConfigured {
                    warning("Add your Spotify Client ID in AppConfig.swift — see README.md", color: .yellow)
                }
                if let error = services.spotifyAuth.lastError {
                    warning(error, color: .red)
                }
                if let error = services.amAuth.lastError {
                    warning(error, color: .red)
                }
                if let subscriptionWarning = services.amAuth.subscriptionWarning {
                    warning(subscriptionWarning, color: .yellow)
                }

                VStack(spacing: 12) {
                    Button {
                        connect { await services.chooseSpotify() }
                    } label: {
                        Label("Connect Spotify", systemImage: "music.note")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .tint(Color(red: 0.11, green: 0.73, blue: 0.33))

                    Button {
                        connect { await services.chooseAppleMusic() }
                    } label: {
                        Label("Use Apple Music", systemImage: "applelogo")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .tint(Color(red: 0.98, green: 0.22, blue: 0.35))
                }
                .disabled(isConnecting)

                .padding(.horizontal, 32)
                .padding(.bottom, 12)
                #if DEBUG
                // Debug builds only: try every player style without signing in.
                Button("Preview with demo songs") {
                    mood.loadDemo(sliderValue: 0.5)
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white.opacity(0.7))
                #endif
                Spacer().frame(height: compact ? 16 : 28)
            }
            .frame(maxWidth: shape.isPhone ? .infinity : 400)
            .foregroundStyle(.white)
        }
    }

    private func warning(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(color)
            .multilineTextAlignment(.center)
            .padding(.horizontal)
    }

    private func connect(_ action: @escaping () async -> Void) {
        isConnecting = true
        Task {
            await action()
            isConnecting = false
        }
    }
}
