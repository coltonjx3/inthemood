import SwiftUI

struct ConnectView: View {
    @Environment(ServiceSession.self) private var services

    @State private var isConnecting = false

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.05, green: 0.07, blue: 0.12), Color(red: 0.10, green: 0.03, blue: 0.18)],
                startPoint: .top, endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: 16) {
                Spacer()

                Image(systemName: "slider.horizontal.below.sun.max")
                    .font(.system(size: 56))
                    .foregroundStyle(.tint)
                Text("In the Mood")
                    .font(.system(size: 40, weight: .bold, design: .rounded))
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
                .padding(.bottom, 40)
            }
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
