import SwiftUI

/// The shape of the screen the app is laid out on, from its size alone (never
/// the device model). A tall phone keeps the original layouts; anything
/// stubbier (a foldable's outer screen) or wider than tall (its open inner
/// screen) gets layouts fitted to the real space.
enum ScreenShape: Equatable {
    /// A tall phone screen: the original designs, unchanged.
    case phone
    /// Portrait but short for its width (about 466 × 678 on iPhone Duo closed).
    case compact
    /// Wider than tall (about 951 × 669 on iPhone Duo open).
    case wide

    init(size: CGSize) {
        if size.width <= 0 || size.height / size.width >= 1.75 {
            self = .phone
        } else {
            self = size.width > size.height ? .wide : .compact
        }
    }

    var isPhone: Bool { self == .phone }
}

private struct ScreenShapeKey: EnvironmentKey {
    static let defaultValue = ScreenShape.phone
}

extension EnvironmentValues {
    /// Set once at the root from the full window size.
    var screenShape: ScreenShape {
        get { self[ScreenShapeKey.self] }
        set { self[ScreenShapeKey.self] = newValue }
    }
}

extension View {
    /// Measures the full window (safe area included) and publishes its shape.
    func measuringScreenShape() -> some View {
        modifier(ScreenShapeReader())
    }
}

private struct ScreenShapeReader: ViewModifier {
    func body(content: Content) -> some View {
        GeometryReader { geo in
            let i = geo.safeAreaInsets
            let full = CGSize(width: geo.size.width + i.leading + i.trailing,
                              height: geo.size.height + i.top + i.bottom)
            content
                .frame(width: geo.size.width, height: geo.size.height)
                .environment(\.screenShape, ScreenShape(size: full))
                #if DEBUG
                .onAppear { LayoutLog.log("root", full, i) }
                .onChange(of: full) { LayoutLog.log("root", full, i) }
                #endif
        }
    }
}

#if DEBUG
/// `-layoutLog`: prints window size and safe-area insets as they change.
enum LayoutLog {
    static let on = ProcessInfo.processInfo.arguments.contains("-layoutLog")
    static func log(_ what: String, _ size: CGSize, _ i: EdgeInsets) {
        guard on else { return }
        NSLog("LAYOUT %@ size=%.0fx%.0f insets t=%.0f l=%.0f b=%.0f r=%.0f shape=%@",
              what, size.width, size.height, i.top, i.leading, i.bottom, i.trailing,
              String(describing: ScreenShape(size: size)))
    }
}
#endif

/// Where things go in the design-board styles. On a tall phone this is the
/// boards' own 402 × 874 space, stretched to the screen exactly as before.
/// On other screens the space is the screen itself in points (scale 1), and
/// the chrome is placed against the real safe area.
struct DesignLayout: Equatable {
    private(set) var w = Design.width
    private(set) var h = Design.height
    private(set) var shape = ScreenShape.phone
    /// Safe-area insets in design units (zero on a phone: the boards allow for them).
    private(set) var inset = EdgeInsets()

    init() {}

    init(size: CGSize, safe: EdgeInsets) {
        shape = ScreenShape(size: size)
        guard !shape.isPhone else { return }
        w = size.width; h = size.height; inset = safe
    }

    var legacy: Bool { shape.isPhone }
    var wide: Bool { shape == .wide }
    /// The horizontal centre things are laid out around. A wide screen
    /// centres on the whole screen (the visuals run under the system's side
    /// bar); a compact one centres on its real content area.
    var cx: Double { shape == .compact ? (inset.leading + w - inset.trailing) / 2 : w / 2 }

    /// Vertical scale against the boards' height (1 on a phone).
    var ky: Double { legacy ? 1 : h / Design.height }
    /// Uniform scale for round things (orb, ring, tunnel): never bigger than on a phone.
    var k: Double { min(1, ky) }
    /// Map a board y to this screen (identity on a phone).
    func y(_ boardY: Double) -> Double { boardY * ky }

    // MARK: Chrome slots (design units)

    var left: Double { legacy ? 24 : inset.leading + 24 }
    var right: Double { legacy ? 378 : w - inset.trailing - 24 }
    /// Centre line of the top row: source label, status pill, ⋯ button.
    var topRow: Double { legacy ? 84 : inset.top + 26 }
    var menuX: Double { legacy ? w - 42 : w - inset.trailing - 42 }
    /// The bottom edge of the usable area.
    var bottom: Double { legacy ? h : h - max(inset.bottom, 8) }
    /// Play/pause + skip, centre.
    var transport: CGPoint {
        legacy ? CGPoint(x: w - 24 - 62, y: 758 + 31)
               : CGPoint(x: w - inset.trailing - 24 - 62, y: bottom - 16 - 31)
    }
    var hintY: Double { legacy ? 712 : transport.y - 77 }
    var trackRect: CGRect {
        legacy ? CGRect(x: 24, y: 762, width: 220, height: 100)
               : CGRect(x: left, y: transport.y - 27, width: wide ? 360 : 220, height: 100)
    }
    /// Widest a headline may be.
    var textWidth: Double { legacy ? w - 48 : min(right - left, wide ? 760 : .infinity) }

    /// Off a phone the mood word is centred, at most 96 pt, its centre about 42% down.
    func moodTop(size: Double) -> Double {
        h * 0.42 - (size * 0.95 + 22) / 2
    }

    /// Off a phone, where a style's horizontal line (Neon Trail's bars,
    /// Elastic's band) sits: between the mood readout and the hint, so the
    /// readout stays clear. Its half-height room is `fieldRoom`.
    var fieldLine: Double { legacy ? h / 2 : (h * 0.42 + (96 * 0.95 + 22) / 2 + hintY) / 2 }
    var fieldRoom: Double { legacy ? h / 2 : (hintY - (h * 0.42 + (96 * 0.95 + 22) / 2)) / 2 }

    /// How far a drag moves the intensity across its range, for a board travel.
    func travel(_ board: Double) -> Double { board * ky }

    // MARK: 07 Level meter

    var meterTop: Double { legacy ? 196 : topRow + 112 }
    var meterReadoutY: Double { legacy ? 700 : meterTransport.y - 100 }
    var meterHeight: Double { legacy ? 456 : max(160, meterReadoutY - 48 - meterTop) }
    var meterTransport: CGPoint {
        legacy ? CGPoint(x: w - 24 - 72, y: 770 + 30)
               : CGPoint(x: w - inset.trailing - 24 - 72, y: bottom - 16 - 30)
    }

    // MARK: 06 Big type

    var bigTypeTransport: CGPoint {
        legacy ? CGPoint(x: w / 2, y: 760 + 32) : CGPoint(x: w / 2, y: bottom - 16 - 32)
    }
    var bigTypeTransportWidth: Double { legacy ? w - 48 : min(right - left, 420) }
}
