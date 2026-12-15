import SwiftUI

struct ConnectView: View {
    @Environment(ServiceSession.self) private var services
    @Environment(MoodSession.self) private var mood
    @Environment(\.screenShape) private var shape

    @State private var isConnecting = false

    private var compact: Bool { shape == .compact }
    private var wide: Bool { shape == .wide }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                RadialGradient(
                    colors: [Self.hex(0x1A0F2E), Self.hex(0x05040A)],
                    center: .center, startRadius: 0,
                    endRadius: 0.7 * hypot(geo.size.width + geo.safeAreaInsets.leading + geo.safeAreaInsets.trailing,
                                           geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom) / 2
                )
                .ignoresSafeArea()

                VStack(spacing: 0) {
                    title
                        // The design puts the title's top 128 pt below the screen's top.
                        .padding(.top, shape.isPhone ? max(12, 128 - geo.safeAreaInsets.top) : (compact ? 28 : 18))
                        .frame(maxWidth: shape.isPhone ? .infinity : 440)

                    // The waveform fills the band between the tagline and the
                    // buttons, and that whole band takes touches.
                    NeonHorizon()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(.vertical, compact || wide ? 8 : 16)

                    VStack(spacing: compact ? 10 : 12) {
                        warnings
                        buttons
                            .disabled(isConnecting)
                            .opacity(isConnecting ? 0.55 : 1)
                        #if DEBUG
                        // Debug builds only: try every player style without signing in.
                        Button("Preview with demo songs") {
                            mood.loadDemo(sliderValue: 0.5)
                        }
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Self.hex(0xB9A8FF))
                        .frame(height: wide ? 30 : 40)
                        .padding(.top, wide ? -4 : 0)
                        #endif
                    }
                    .padding(.horizontal, 32)
                    .frame(maxWidth: shape.isPhone ? .infinity : (wide ? 620 : 420))
                    .padding(.bottom, shape.isPhone ? 18 : 10)
                }
                .foregroundStyle(.white)
            }
        }
    }

    private var title: some View {
        VStack(spacing: 10) {
            Text("In the Mood")
                .font(.system(size: compact ? 40 : (wide ? 40 : 46), weight: .heavy, design: .rounded))
                .shadow(color: Color(red: 1, green: 95 / 255, blue: 176 / 255).opacity(0.75), radius: 11)
                .shadow(color: Color(red: 120 / 255, green: 90 / 255, blue: 1).opacity(0.6), radius: 30)
            Text("Your music, matched to your vibe.")
                .font(.system(size: 17))
                .foregroundStyle(.white.opacity(0.72))
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 24)
    }

    @ViewBuilder private var warnings: some View {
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
    }

    /// Stacked on a phone; side by side on the open Duo, where height is short.
    @ViewBuilder private var buttons: some View {
        let layout = wide ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 12))
        layout {
            Button {
                connect { await services.chooseSpotify() }
            } label: {
                Label("Connect Spotify", systemImage: "music.note")
            }
            .buttonStyle(NeonCapsuleStyle(text: Self.hex(0x7DF3FF), neon: Self.hex(0x4FE3F5), glowOpacity: 0.45))

            Button {
                connect { await services.chooseAppleMusic() }
            } label: {
                Label("Use Apple Music", systemImage: "applelogo")
            }
            .buttonStyle(NeonCapsuleStyle(text: Self.hex(0xFFB3D9), neon: Self.hex(0xFF5FB0), glowOpacity: 0.4))
        }
    }

    static func hex(_ v: UInt32) -> Color {
        Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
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

/// A glowing neon outline capsule, 50 pt high.
private struct NeonCapsuleStyle: ButtonStyle {
    let text: Color
    let neon: Color
    let glowOpacity: Double

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(text)
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .background(Capsule().fill(neon.opacity(configuration.isPressed ? 0.2 : 0.08)))
            .overlay(Capsule().strokeBorder(neon, lineWidth: 1.5))
            .shadow(color: neon.opacity(glowOpacity * (configuration.isPressed ? 1.4 : 1)), radius: 9)
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
