import SwiftUI
import UIKit

/// Big vertical tempo slider: slow at the bottom, fast at the top. The thumb
/// pulses at the target BPM, ticks a haptic every 10 BPM while dragging
/// (sharper toward the top), and fires `onCommit` on release.
struct TempoSliderView: View {
    @Binding var value: Double
    @Binding var isDragging: Bool
    /// Bump to play the "drop" shockwave (a new song started).
    let dropTrigger: Int
    let onCommit: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lastTick: Int?

    private let trackWidth: CGFloat = 64
    private let thumbSize: CGFloat = 76

    private var bpm: Double { VibeEngine.bpm(forSlider: value) }

    var body: some View {
        GeometryReader { geo in
            let usable = geo.size.height - thumbSize
            let thumbY = thumbSize / 2 + (1 - value) * usable
            let theme = VibeTheme(value)

            ZStack(alignment: .top) {
                track(theme: theme, height: geo.size.height, thumbY: thumbY)

                thumb(theme: theme)
                    .position(x: geo.size.width / 2, y: thumbY)

                // Release "drop": a ring bursting out of the thumb.
                if !reduceMotion {
                    Circle()
                        .stroke(theme.accent, lineWidth: 6)
                        .frame(width: thumbSize, height: thumbSize)
                        .keyframeAnimator(initialValue: 1.0, trigger: dropTrigger) { content, p in
                            content
                                .scaleEffect(0.9 + 2.6 * p)
                                .opacity(p >= 1 ? 0 : 0.9 * (1 - p))
                        } keyframes: { _ in
                            MoveKeyframe(0.0)
                            CubicKeyframe(1.0, duration: 0.75)
                        }
                        .position(x: geo.size.width / 2, y: thumbY)
                        .allowsHitTesting(false)
                }
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        if !isDragging {
                            isDragging = true
                            lastTick = Int(bpm / 10)
                            Haptics.grab()
                        }
                        let y = g.location.y - thumbSize / 2
                        value = min(max(1 - y / max(usable, 1), 0), 1)
                        let tick = Int(bpm / 10)
                        if tick != lastTick {
                            lastTick = tick
                            Haptics.tick(value: value)
                        }
                    }
                    .onEnded { _ in
                        isDragging = false
                        onCommit()
                    }
            )
        }
        .onChange(of: dropTrigger) {
            Haptics.drop(value: value)
        }
        .accessibilityElement()
        .accessibilityLabel("Tempo")
        .accessibilityValue("\(Int(bpm.rounded())) beats per minute")
        .accessibilityAdjustableAction { direction in
            let step = 5 / (AppConfig.tempoRange.upperBound - AppConfig.tempoRange.lowerBound)
            value = min(max(value + (direction == .increment ? step : -step), 0), 1)
            onCommit()
        }
    }

    private func track(theme: VibeTheme, height: CGFloat, thumbY: CGFloat) -> some View {
        let lowColors = [VibeTheme(0).accent, VibeTheme(0.5).accent, VibeTheme(1).accent]
        return ZStack(alignment: .bottom) {
            Capsule()
                .fill(.white.opacity(0.08))
                .overlay(Capsule().strokeBorder(.white.opacity(0.15), lineWidth: 1))
            // Filled portion from the bottom up to the thumb.
            Capsule()
                .fill(LinearGradient(colors: lowColors, startPoint: .bottom, endPoint: .top))
                .frame(height: max(height - thumbY + thumbSize / 2 - 6, trackWidth))
                .mask(
                    LinearGradient(colors: [.white, .white.opacity(0.85)], startPoint: .bottom, endPoint: .top)
                )
                .shadow(color: theme.accent.opacity(0.3 + 0.5 * theme.intensity),
                        radius: 8 + 16 * theme.intensity)
            // Tick marks every 20 BPM.
            VStack(spacing: 0) {
                ForEach(0..<7) { i in
                    if i > 0 { Spacer(minLength: 0) }
                    Capsule().fill(.white.opacity(0.35)).frame(width: i % 3 == 0 ? 22 : 12, height: 2)
                }
            }
            .padding(.vertical, thumbSize / 2)
        }
        .frame(width: trackWidth)
    }

    private func thumb(theme: VibeTheme) -> some View {
        TimelineView(.animation(paused: reduceMotion)) { timeline in
            let pulse = reduceMotion ? 0 : VibeBackground.beatPulse(date: timeline.date, bpm: bpm)
            ZStack {
                Circle()
                    .fill(theme.accent.opacity(0.35))
                    .scaleEffect(1 + 0.45 * pulse)
                    .opacity(1 - 0.6 * pulse)
                Circle()
                    .fill(.white)
                    .padding(8)
                    .shadow(color: theme.accent, radius: 10 + 14 * pulse)
                Circle()
                    .fill(theme.accent)
                    .padding(26)
                    .scaleEffect(1 + 0.25 * pulse)
            }
            .frame(width: thumbSize, height: thumbSize)
            .scaleEffect(isDragging ? 1.12 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: isDragging)
        }
    }
}

/// Haptic vocabulary for the slider: soft at the chill end, sharp at the top.
@MainActor
enum Haptics {
    private static let soft = UIImpactFeedbackGenerator(style: .soft)
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let medium = UIImpactFeedbackGenerator(style: .medium)
    private static let rigid = UIImpactFeedbackGenerator(style: .rigid)
    private static let heavy = UIImpactFeedbackGenerator(style: .heavy)

    static func grab() {
        light.prepare(); rigid.prepare()
        light.impactOccurred(intensity: 0.6)
    }

    static func tick(value: Double) {
        let generator: UIImpactFeedbackGenerator = switch value {
        case ..<0.3: soft
        case ..<0.6: light
        case ..<0.85: medium
        default: rigid
        }
        generator.impactOccurred(intensity: 0.4 + 0.6 * value)
    }

    static func drop(value: Double) {
        (value < 0.5 ? medium : heavy).impactOccurred(intensity: 0.7 + 0.3 * value)
    }
}
