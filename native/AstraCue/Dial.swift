// Adapted from NanmiCoder/TodoCue DialKit.swift, MIT. See TodoCue-LICENSE.
import SwiftUI
import AppKit
import CoreText

enum Theme {
    static let panelCorner: CGFloat = 14
    static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    static var reduceTransparency: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }
}

enum Dial {
    static let orange = Color(red: 0.949, green: 0.416, blue: 0.180) // #F26A2E
    static let match = Color(red: 0.39, green: 0.87, blue: 0.70)
    static let mismatch = Color(red: 1, green: 0.48, blue: 0.42)
    static let pending = Color(red: 1, green: 0.78, blue: 0.35)
    static func resultColor(_ kind: String) -> Color {
        switch kind {
        case "match": match
        case "mismatch": mismatch
        default: pending
        }
    }

    static let key = RoundedRectangle(cornerRadius: 7, style: .continuous)
    static let tray = RoundedRectangle(cornerRadius: Theme.panelCorner, style: .continuous)
    static let accent = LinearGradient(colors: [Color(red: 1, green: 0.53, blue: 0.27), orange],
                                       startPoint: .top, endPoint: .bottom)
    static let raised = Color.white.opacity(0.08)
    static let mutedOnGraphite = Color(red: 0.69, green: 0.71, blue: 0.75) // #9A9DA3
    static let gap: CGFloat = 10
    /// Margin between the shell's edge and the tiles: a little wider than the gaps between tiles,
    /// so the tray reads as a frame around them rather than one more gutter.
    static let shellInset: CGFloat = 14
    /// The shell's corner is concentric with the tiles it holds, one inset further out.
    static var shellRadius: CGFloat { Theme.panelCorner + shellInset }
    static let face = "Michroma"

    static func graphite(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.086, green: 0.090, blue: 0.098) : Color(red: 0.110, green: 0.114, blue: 0.125)
    }

    static func frostTint(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(red: 0.165, green: 0.173, blue: 0.188) : Color(red: 0.933, green: 0.941, blue: 0.949)
    }

    /// The wide face is for numbers and short Latin labels only; CJK falls back to the system face.
    static func numeral(_ size: CGFloat) -> Font { .custom(face, size: size) }

    static var snap: Animation { .easeOut(duration: Theme.reduceMotion ? 0 : 0.14) }
    static var page: Animation { .easeInOut(duration: Theme.reduceMotion ? 0 : 0.18) }
    static var settle: Animation { Theme.reduceMotion ? .linear(duration: 0) : .smooth(duration: 0.26) }
    static var pop: Animation { settle }

    static func registerFonts() {
        if let url = Bundle.main.url(forResource: "Michroma-Regular", withExtension: "ttf") {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }
}

enum MatrixIcon {
    case star, pulse, scope, bars, bot, add, check, cross, pending

    var rows: [Int] {
        switch self {
        case .star:    [16, 16, 56, 108, 455, 108, 56, 16, 16]
        case .pulse:   [0, 32, 32, 80, 403, 20, 8, 8, 0]
        case .scope:   [56, 68, 130, 273, 313, 273, 130, 68, 56]
        case .bars:    [0, 6, 6, 54, 54, 438, 438, 438, 0]
        case .bot:     [16, 16, 254, 130, 427, 386, 186, 130, 254]
        case .add:     [112, 136, 136, 112, 2, 231, 258, 256, 252]
        case .check:   [0, 1, 3, 6, 268, 408, 240, 96, 0]
        case .cross:   [0, 198, 108, 56, 16, 56, 108, 198, 0]
        case .pending: [0, 56, 68, 4, 8, 16, 0, 16, 0]
        }
    }
}

struct MatrixMark: View {
    let icon: MatrixIcon
    var pitch: CGFloat = 2

    var body: some View {
        Canvas { context, _ in
            var path = Path()
            for (row, bits) in icon.rows.enumerated() {
                for col in 0..<9 where bits & (256 >> col) != 0 {
                    path.addEllipse(in: CGRect(x: CGFloat(col)*pitch, y: CGFloat(row)*pitch,
                                               width: pitch*0.88, height: pitch*0.88))
                }
            }
            context.fill(path, with: .foreground)
        }.frame(width: pitch*9, height: pitch*9).accessibilityHidden(true)
    }
}

struct MatrixGrid: View {
    var body: some View {
        Canvas { context, size in
            var dots = Path()
            for y in stride(from: 2.0, to: size.height, by: 6) {
                for x in stride(from: 2.0, to: size.width, by: 6) {
                    dots.addEllipse(in: CGRect(x: x, y: y, width: 1.6, height: 1.6))
                }
            }
            context.fill(dots, with: .color(.white.opacity(0.075)))
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct DashboardTitle: View {
    let title: String
    let symbol: MatrixIcon

    var body: some View {
        HStack(spacing: 10) {
            MatrixMark(icon: symbol, pitch: 2.5)
                .foregroundStyle(Dial.orange).frame(width: 32, height: 32)
                .background(Dial.orange.opacity(0.13), in: Dial.key)
            Text(title).font(.system(size: 17, weight: .semibold))
        }
    }
}

extension View {
    func dashboard() -> some View {
        background(Dial.graphite(.dark)).tint(Dial.orange).environment(\.colorScheme, .dark)
    }

    func dashboardCard() -> some View {
        background(MatrixGrid().opacity(0.52).background(Color.black.opacity(0.27)).clipShape(Dial.tray))
            .overlay(Dial.tray.strokeBorder(.white.opacity(0.09)).allowsHitTesting(false))
    }
}

struct DialShell: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Dial.shellRadius, style: .continuous)
        let opaque = Theme.reduceTransparency
        Group {
            if #available(macOS 26.0, *), !opaque {
                ZStack {
                    LiquidGlass(radius: Dial.shellRadius)
                    shape.fill(sweep(opaque: false))
                }
            } else {
                ZStack {
                    if !opaque { BehindWindowBlur(radius: Dial.shellRadius) }
                    shape.fill(sweep(opaque: opaque))
                }
            }
        }
        // Outer hairline in the graphite hue (white on a dark page), then the white lip inside it,
        // brightest along the top edge where the light falls.
        .overlay(shape.strokeBorder(scheme == .dark ? Color.white.opacity(0.22) : Dial.graphite(.light).opacity(0.24), lineWidth: 1))
        .overlay(shape.inset(by: 1).strokeBorder(
            LinearGradient(colors: [Color.white.opacity(scheme == .dark ? 0.2 : 0.95), Color.white.opacity(scheme == .dark ? 0.05 : 0.75)],
                           startPoint: .top, endPoint: .bottom),
            lineWidth: 1.5))
        .allowsHitTesting(false)
    }

    /// Top-left to bottom-right, a little steeper than the diagonal, as on the design board.
    private func sweep(opaque: Bool) -> LinearGradient {
        let stops: [Gradient.Stop]
        if scheme == .dark {
            stops = opaque
                ? [.init(color: Color(red: 0.16, green: 0.17, blue: 0.19), location: 0),
                   .init(color: Color(red: 0.07, green: 0.075, blue: 0.085), location: 1)]
                : [.init(color: Color(red: 0.47, green: 0.50, blue: 0.55).opacity(0.18), location: 0),
                   .init(color: Color(red: 0.03, green: 0.035, blue: 0.045).opacity(0.4), location: 1)]
        } else if opaque {
            stops = [.init(color: .white, location: 0),
                     .init(color: Color(red: 0.937, green: 0.945, blue: 0.953), location: 0.45), // #EFF1F3
                     .init(color: Color(red: 0.969, green: 0.973, blue: 0.976), location: 1)]
        } else {
            stops = [.init(color: Color.white.opacity(0.72), location: 0),
                     .init(color: Color.white.opacity(0.36), location: 0.45),
                     .init(color: Color.white.opacity(0.56), location: 1)]
        }
        return LinearGradient(stops: stops, startPoint: UnitPoint(x: 0.25, y: 0), endPoint: UnitPoint(x: 0.75, y: 1))
    }
}

/// `NSGlassEffectView` clipped to the tray; it follows the system's appearance and accessibility
/// settings (reduced transparency, increased contrast) on its own.
@available(macOS 26.0, *)
private struct LiquidGlass: NSViewRepresentable {
    var radius: CGFloat

    func makeNSView(context: Context) -> NSGlassEffectView {
        let glass = NSGlassEffectView()
        glass.style = .regular
        glass.cornerRadius = radius
        return glass
    }

    func updateNSView(_ glass: NSGlassEffectView, context: Context) {
        glass.cornerRadius = radius
    }
}

struct BehindWindowBlur: NSViewRepresentable {
    var radius: CGFloat

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.material = .popover
        view.state = .active
        view.wantsLayer = true
        view.layer?.cornerCurve = .continuous
        view.layer?.masksToBounds = true
        view.layer?.cornerRadius = radius
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.layer?.cornerRadius = radius
    }
}

struct DialRevealModifier: ViewModifier {
    @EnvironmentObject private var model: Model
    let order: Int
    @State private var shown = true

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : -5)
            .onChange(of: model.revealTick) { _, _ in
                guard !Theme.reduceMotion else { return }
                var hide = Transaction()
                hide.disablesAnimations = true
                withTransaction(hide) { shown = false }
                DispatchQueue.main.async {
                    withAnimation(Dial.settle.delay(Double(order) * 0.018)) { shown = true }
                }
            }
    }
}

/// A big wide numeral that rolls when its value changes.
struct DialNumeral: View {
    let value: Int
    var size: CGFloat = 64

    var body: some View {
        Text("\(value)")
            .font(Dial.numeral(size))
            .tracking(-size * 0.03)
            .monospacedDigit()
            .contentTransition(.numericText(value: Double(value)))
            .animation(Dial.settle, value: value)
    }
}

import AVFoundation

@MainActor func feedback(_ pattern: NSHapticFeedbackManager.FeedbackPattern = .alignment) {
    NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
}

@MainActor final class Sonar {
    static let shared = Sonar()
    private var enabled = UserDefaults.standard.bool(forKey: "sonar")
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
    private init() {
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
    }
    func toggle(_ on: Bool) {
        enabled = on
        if on { play([640]) } else { player.stop(); engine.stop() }
    }
    func play(_ notes: [Double], duration: Double = 0.055) {
        guard enabled else { return }
        if !engine.isRunning {
            do { try engine.start() } catch { return }
        }
        let n = Int(duration * 44100)
        let count = AVAudioFrameCount(n * notes.count)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format,frameCapacity: count) else { return }
        buffer.frameLength = count
        for i in 0..<Int(count) {
            let t = Double(i % n) / 44100
            let envelope = min(1,t * 900) * exp(-6*t/duration)
            buffer.floatChannelData![0][i] = Float(0.045 * envelope * sin(2 * .pi * notes[i/n] * t))
        }
        player.scheduleBuffer(buffer, at:nil, options:.interrupts)
        if !player.isPlaying { player.play() }
    }
}
