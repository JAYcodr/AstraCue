// Adapted from NanmiCoder/TodoCue DialKit.swift, MIT. See TodoCue-LICENSE.
import SwiftUI
import AppKit
import CoreText

enum Theme {
    static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
}

enum Face {
    static let base = Color(red: 0.035, green: 0.039, blue: 0.04)
    static let panel = Color(red: 0.059, green: 0.059, blue: 0.071)
    static let key = Color(red: 0.10, green: 0.105, blue: 0.12)
    static let alert = Color(red: 0.13, green: 0.075, blue: 0.085)
    static let orange = Color(red: 1, green: 0.42, blue: 0.15)
    static let good = Color(red: 0.31, green: 0.92, blue: 0.74)
    static let bad = Color(red: 1, green: 0.29, blue: 0.41)
    static let wait = Color(red: 1, green: 0.77, blue: 0.29)
    static let dim = Color(white: 0.66)
    static let inset: CGFloat = 20
    static let screenHeight: CGFloat = 232
    static let rowHeight: CGFloat = 58
    static let keyHeight: CGFloat = 44
    static let label = Font.system(size: 12, weight: .medium)
}

struct Cut: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        var path = Path()
        let points: [(CGFloat,CGFloat)] = [
            (8,0),(w-8,0),(w-8,4),(w-4,4),(w-4,8),(w,8),
            (w,h-8),(w-4,h-8),(w-4,h-4),(w-8,h-4),(w-8,h),
            (8,h),(8,h-4),(4,h-4),(4,h-8),(0,h-8),(0,8),(4,8),(4,4),(8,4)
        ]
        path.addLines(points.map { CGPoint(x: $0.0+rect.minX, y: $0.1+rect.minY) })
        path.closeSubpath()
        return path
    }
}

struct FacePlate: View {
    var body: some View {
        Canvas { c, size in
            var path = Path()
            for y in stride(from: 4.0, to: size.height, by: 8) {
                for x in stride(from: 4.0, to: size.width, by: 8) {
                    path.addEllipse(in: CGRect(x: x-1, y: y-1, width: 2, height: 2))
                }
            }
            c.fill(path, with: .color(Color(white: 0.135)))
        }.background(Face.base).accessibilityHidden(true)
    }
}

enum FaceSymbol {
    case eye, hidden, pause, more, pin, close, down, refresh, play, stop, copy, photo, grip, tick, empty, plus, lock
    var pixels: [Int] {
        switch self {
        case .eye: [0,28,34,73,34,28,0]
        case .hidden: [64,60,50,73,38,30,1]
        case .pause: [0,54,54,54,54,54,0]
        case .more: [0,0,0,73,0,0,0]
        case .pin: [62,20,20,34,127,8,8]
        case .close: [65,34,20,8,20,34,65]
        case .down: [0,0,127,62,28,8,0]
        case .refresh: [29,35,71,64,65,34,28]
        case .play: [96,120,126,127,126,120,96]
        case .stop: Array(repeating: 127, count: 7)
        case .copy: [120,72,95,81,113,17,31]
        case .photo: [127,65,69,81,105,71,127]
        case .grip: [0,20,0,20,0,20,0]
        case .tick: [0,1,3,70,108,56,16]
        case .empty: [85,0,65,0,65,0,85]
        case .plus: [8,8,8,127,8,8,8]
        case .lock: [28,34,34,127,119,119,127]
        }
    }
}

struct Pixel: View {
    let symbol: FaceSymbol
    init(_ symbol: FaceSymbol) { self.symbol = symbol }
    var body: some View {
        Canvas { c, _ in
            let d: CGFloat = symbol == .empty ? 2.8 : 1.9
            var path = Path()
            for (y,row) in symbol.pixels.enumerated() {
                for x in 0..<7 where row & (64 >> x) != 0 {
                    path.addEllipse(in: CGRect(x: CGFloat(2*x+2)-d/2, y: CGFloat(2*y+2)-d/2, width: d, height: d))
                }
            }
            c.fill(path, with: .foreground)
        }.frame(width: 16, height: 16).accessibilityHidden(true)
    }
}

enum Dial {
    static let orange = Face.orange
    static let match = Face.good
    static let mismatch = Face.bad
    static let pending = Face.wait
    static func resultColor(_ kind: String) -> Color {
        switch kind {
        case "match": match
        case "mismatch": mismatch
        default: pending
        }
    }

    static let key = Cut()
    static let tray = Cut()
    static let accent = Face.orange
    static let raised = Face.key
    static let mutedOnGraphite = Face.dim
    static let gap: CGFloat = 10
    static let face = "Michroma"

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

struct DashboardTitle: View {
    let title: String
    let symbol: MatrixIcon
    let word: String

    var body: some View {
        HStack(spacing: 10) {
            MatrixMark(icon: symbol, pitch: 2.5).foregroundStyle(Face.orange)
            MatrixText(word: word, pitch: 2.2)
            Text(title).font(.system(size: 14, weight: .semibold))
        }.fixedSize()
    }
}

struct FaceButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(Face.label).lineLimit(1)
            .padding(.horizontal, 10).frame(height: 28)
            .background(configuration.isPressed ? Face.orange : Face.key, in: Cut())
            .foregroundStyle(configuration.isPressed ? Face.base : .white)
            .opacity(enabled ? 1 : 0.45)
    }
}

extension View {
    func dashboard() -> some View {
        background(FacePlate()).font(Face.label).foregroundStyle(.white)
            .buttonStyle(FaceButton()).tint(Face.orange).environment(\.colorScheme, .dark)
    }

    func dashboardCard() -> some View {
        background(Face.panel, in: Cut())
    }

    func faceField() -> some View {
        textFieldStyle(.plain).padding(10).background(Face.key, in: Cut())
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
    let ambient = AVAudioPlayerNode()
    let music = AVAudioPlayerNode()
    private init() {
        for node in [player, ambient, music] {
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: format)
        }
    }
    func toggle(_ on: Bool) {
        enabled = on
        if on { play([640]) } else { player.stop(); if !ambient.isPlaying && !music.isPlaying { engine.stop() } }
    }
    private func render(_ node: AVAudioPlayerNode, seconds: Double, sample: (Double) -> Double) {
        if !engine.isRunning { do { try engine.start() } catch { return } }
        let count = AVAudioFrameCount(44100 * seconds)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count) else { return }
        buffer.frameLength = count
        for i in 0..<Int(count) { buffer.floatChannelData![0][i] = Float(sample(Double(i)/44100)) }
        node.scheduleBuffer(buffer, at: nil, options: .interrupts)
        if !node.isPlaying { node.play() }
    }

    func radio(_ cue: UInt8) {
        render(ambient, seconds: cue == 3 ? 0.86 : cue == 2 ? 0.28 : 0.04) { t in
            switch cue {
            case 3:
                let u = t.truncatingRemainder(dividingBy: 0.29)
                return 0.026 * sin(2 * .pi * 680 * u) * min(1,u*300) * exp(-20*u-3*t)
            case 2:
                return 0.018 * sin(2 * .pi * (87*t + 460*t*t)) * sin(.pi*t/0.28)
            default:
                return 0.024 * exp(-170*t) * (sin(5200*t) + 0.45*sin(13320*t))
            }
        }
    }

    func audition(_ profiles: [[Double]]) {
        let tracks = profiles.map { p in
            DotScorer.favorites(p).map { number -> (Double, Double) in
                let step = (number-1)*20/max(1,p.count)
                let semitone = step/5*12 + [0,2,4,7,9][step%5]
                return (110 * pow(2, Double(semitone)/12), sqrt(p[number-1]/max(p.max() ?? 0, 1e-12)))
            }
        }
        render(music, seconds: 1.6) { t in
            let u = t.truncatingRemainder(dividingBy: 0.16)
            var sum = 0.0
            for (index, track) in tracks.enumerated() where !track.isEmpty {
                let (hz, gain) = track[Int(t/0.16) % track.count]
                let phase = 2 * Double.pi * hz * u
                sum += gain * (sin(phase) + 0.24*sin(phase * (index == 0 ? 2 : 3)))
            }
            return 0.037 * sum * min(1,u*260) * exp(-28*u)
        }
    }

    func click() {
        play([1160], duration: 0.018, mechanical: true)
    }
    func play(_ notes: [Double], duration: Double = 0.055, mechanical: Bool = false) {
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
            let tone = sin(2 * .pi * notes[i/n] * t)
            let sample = mechanical ? tone * 0.52 + 0.3 * sin(2 * .pi * 2460 * t) + Double.random(in: -0.22...0.22) : tone
            buffer.floatChannelData![0][i] = Float(0.045 * envelope * sample)
        }
        player.scheduleBuffer(buffer, at:nil, options:.interrupts)
        if !player.isPlaying { player.play() }
    }
}

struct MatrixMeter: ProgressViewStyle {
    let tint: Color

    func makeBody(configuration: Configuration) -> some View {
        let fraction = configuration.fractionCompleted ?? 0
        Canvas { context, size in
            let count = max(1, Int(size.width / 7))
            let pitch = size.width / CGFloat(count)
            var segments = Path()
            for index in 0..<count {
                segments.addEllipse(in: CGRect(x: CGFloat(index)*pitch, y: 0,
                                        width: max(0, pitch-2), height: size.height))
            }
            context.fill(segments, with: .color(.white.opacity(0.13)))
            context.clip(to: Path(CGRect(x: 0, y: 0, width: size.width*fraction, height: size.height)))
            context.fill(segments, with: .color(tint))
        }.frame(height: 5)
    }
}
