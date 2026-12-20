// Adapted from NanmiCoder/TodoCue DialKit.swift, MIT. See TodoCue-LICENSE.
import SwiftUI
import AppKit
import CoreText

enum Theme {
    static let panelCorner: CGFloat = 28
    static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    static var reduceTransparency: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }
}

enum Dial {
    static let orange = Color(red: 0.949, green: 0.416, blue: 0.180) // #F26A2E
    /// Controls and wells sitting on a graphite tile.
    static let raised = Color.white.opacity(0.08)
    static let mutedOnGraphite = Color(red: 0.604, green: 0.616, blue: 0.639) // #9A9DA3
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

    // Motion tokens: every interactive spring in the app is one of these.
    static var snap: Animation { Theme.reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.26, dampingFraction: 0.82) }
    static var settle: Animation { Theme.reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.42, dampingFraction: 0.84) }
    static var pop: Animation { Theme.reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.34, dampingFraction: 0.58) }

    static func registerFonts() {
        if let url = Bundle.main.url(forResource: "Michroma-Regular", withExtension: "ttf") {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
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
        // The panel lives on the right edge, so its tiles slide in from that edge, one after another;
        // the window itself only fades, keeping the whole arrival on a single axis.
        content
            .opacity(shown ? 1 : 0)
            .offset(x: shown ? 0 : 18)
            .onChange(of: model.revealTick) { _, _ in
                guard !Theme.reduceMotion else { return }
                var hide = Transaction()
                hide.disablesAnimations = true
                withTransaction(hide) { shown = false }
                DispatchQueue.main.async {
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.9).delay(Double(order) * 0.045)) { shown = true }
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
