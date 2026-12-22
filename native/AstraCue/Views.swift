import SwiftUI
import AppKit

final class CuePanel: NSPanel {
    static func dismissesOnOutsideClick(compact: Bool, pinned: Bool) -> Bool {
        !compact && !pinned
    }

    var dismiss: (() -> Void)?
    override var canBecomeKey: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        if [.leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel].contains(event.type) { HoverHelp.shared.dismiss() }
        if event.type == .leftMouseDown {
            Sonar.shared.click()
            if let view = contentView {
                var hit = view.hitTest(event.locationInWindow)
                while let v = hit {
                    if (v as? NSTextView)?.isEditable == true || (v as? NSTextField)?.isEditable == true {
                        NSApp.activate()
                        makeKey()
                        break
                    }
                    hit = v.superview
                }
            }
        }
        if event.type == .keyDown, event.keyCode == 53 {
            dismiss?()
            return
        }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if flags == .command {
            let actions = ["c": "copy:", "v": "paste:", "x": "cut:", "a": "selectAll:", "z": "undo:"]
            if let action = actions[event.charactersIgnoringModifiers ?? ""] {
                if action == "undo:", let manager = firstResponder?.undoManager, manager.canUndo {
                    manager.undo()
                    return true
                }
                if firstResponder?.tryToPerform(NSSelectorFromString(action), with: self) == true { return true }
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

private let muted = Dial.mutedOnGraphite
private let orange = Dial.orange
private let green = Dial.match
private let red = Dial.mismatch
private let amber = Dial.pending
private let graphite = Face.base

private struct Touch: ButtonStyle {
    @State private var over = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .brightness(over ? 0.09 : 0)
            .animation(Dial.snap, value: over)
            .scaleEffect(configuration.isPressed && !Theme.reduceMotion ? 0.975 : 1)
            .animation(Dial.snap, value: configuration.isPressed)
            .onHover { over = $0 }
    }
}

private extension View {
    func tile(_ index: Int) -> some View {
        dashboardCard().modifier(DialRevealModifier(order: index))
    }
}

// MenuFace supplies the artwork. AppKit owns the entire click area, including the arrow.
struct CuePopup: NSViewRepresentable {
    let titles: [String]
    let selected: Int?
    let choose: (Int) -> Void

    final class Popup: NSPopUpButton {
        var choose: ((Int) -> Void)?
        override func draw(_ dirtyRect: NSRect) {}
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        @objc func changed() {
            if indexOfSelectedItem >= 0 { choose?(indexOfSelectedItem) }
        }
    }

    func makeNSView(context: Context) -> Popup {
        let popup = Popup(frame: .zero, pullsDown: false)
        popup.isBordered = false
        popup.target = popup
        popup.action = #selector(Popup.changed)
        return popup
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Popup, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }

    func updateNSView(_ popup: Popup, context: Context) {
        if popup.itemTitles != titles {
            popup.removeAllItems()
            popup.addItems(withTitles: titles)
        }
        popup.selectItem(at: selected ?? -1)
        popup.isEnabled = context.environment.isEnabled && !titles.isEmpty
        popup.choose = choose
    }
}

// The instrument face belongs to the detection page only.
private struct FaceHeader: View {
    @Environment(\.ribbonInk) private var ribbonInk
    @EnvironmentObject var m: Model
    var hide: () -> Void
    var celebrate: () -> Void
    private func tool<V: View>(_ icon: V, _ title: String, _ detail: String, active: Bool = false,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            icon.frame(width: 28, height: 32).contentShape(Rectangle())
                .foregroundStyle(active ? (ribbonInk ?? Face.orange) : Face.dim)
        }.accessibilityLabel(title).hoverHelp(title, detail)
    }
    var body: some View {
        HStack(spacing: 0) {
            MatrixText(word: "ASTRACUE", pitch: 2.4).contentShape(Rectangle()).onTapGesture(count: 5, perform: celebrate)
            Spacer()
            RibbonKnob()
            tool(Pixel(m.masked ? .hidden : .eye), m.masked ? "显示账号" : "隐藏账号", "隐藏账号名称、ID 和备注。", active: m.masked) { m.masked.toggle() }
            tool(Group { if m.matrixMotion { MatrixMark(icon: .pulse) } else { Pixel(.pause) } }, "点阵动效", "切换点亮和扫描，跟随系统减少动态效果设置。") { m.matrixMotion.toggle() }
            tool(Pixel(.pin), m.pinned ? "取消固定" : "固定面板", "固定后，点击其他应用也会保留这个小窗。", active: m.pinned) { m.pinned.toggle() }
            Rectangle().fill(.white.opacity(0.16)).frame(width: 1, height: 14).padding(.horizontal, 6)
            ForEach(Model.Page.allCases, id: \.self) { page in
                let active = page == m.page
                Button { m.navigate(page) } label: {
                    Text(page.rawValue).font(.system(size: 13, weight: .medium))
                        .foregroundStyle(active ? .white : Face.dim)
                        .frame(height: 32).overlay(alignment: .bottom) {
                            if active {
                                HStack(spacing: 4) {
                                    ForEach(0..<4, id: \.self) { _ in Circle().fill((ribbonInk ?? Face.orange)).frame(width: 4, height: 4) }
                                }
                            }
                        }.padding(.horizontal, 8).contentShape(Rectangle())
                }.keyboardShortcut(page == .accounts ? "1" : page == .timeline ? "2" : "3", modifiers: .command)
                .accessibilityAddTraits(active ? .isSelected : [])
                .hoverHelp(page.rawValue, page == .accounts ? "选择账号和模型，运行指纹检测。" :
                    page == .timeline ? (m.storageWarning ?? "查看检测历史、收藏和备注。") : "复制题目并在本机分析子代理回复。")
            }
            tool(Pixel(.more), "更多", "简报、网关观测、自动预热、快览和提示音。", active: m.orbitOn) { m.toolsMenu?() }
            tool(Pixel(.close), "收起到菜单栏", "正在进行的检测和预热会继续运行。", action: hide)
        }
    }
}

private struct TargetMenu: View {
    @EnvironmentObject var m: Model
    var body: some View {
        let models = m.models
        let titles = models.map { model in
            "\(model) · \(m.accounts.filter { $0.models.contains(model) }.count)"
        }
        HStack(spacing: 4) {
            Text(models.isEmpty ? (m.imported ? "无可用模型" : "请先导入账号") : m.target)
                .lineLimit(1).truncationMode(.middle).font(.system(size: 13, weight: .medium))
            Pixel(.down)
        }.padding(.horizontal, 10).frame(height: 24).background(Face.key, in: Cut())
            .overlay {
                CuePopup(titles: titles, selected: models.firstIndex(of: m.target)) { m.choose(models[$0]) }
            }
            .disabled(m.busy || models.isEmpty)
            .hoverHelp("选择检测模型", "切换手动测试的目标模型和对应的历史结果。自动预热仍使用 Luna 6。")
    }
}

struct MatrixText: View {
    let word: String
    let pitch: CGFloat
    var lit: Int = .max
    fileprivate static let glyphs: [Character: [Int]] = [
        "?":[14,17,1,2,4,0,4], ":": [0,6,6,0,6,6,0], "%":[25,26,2,4,8,11,19],
        "0":[14,17,17,17,17,17,14], "1":[4,12,4,4,4,4,14],
        "2":[14,17,1,2,4,8,31], "3":[30,1,1,14,1,1,30],
        "4":[2,6,10,18,31,2,2], "5":[31,16,16,30,1,1,30],
        "6":[14,16,16,30,17,17,14], "7":[31,1,2,4,8,8,8],
        "8":[14,17,17,14,17,17,14], "9":[14,17,17,15,1,1,14],
        "B":[30,17,17,30,17,17,30], "C":[14,17,16,16,16,17,14],
        "D":[30,17,17,17,17,17,30], "E":[31,16,16,30,16,16,31],
        "F":[31,16,16,30,16,16,16], "H":[17,17,17,31,17,17,17],
        "I":[14,4,4,4,4,4,14], "J":[7,2,2,2,2,18,12],
        "K":[17,18,20,24,20,18,17], "M":[17,27,21,21,17,17,17],
        "Q":[14,17,17,17,21,18,13], "V":[17,17,17,17,17,10,4],
        "W":[17,17,17,21,21,21,10], "X":[17,17,10,4,10,17,17],
        "Y":[17,17,10,4,4,4,4], "Z":[31,1,2,4,8,16,31],
        "-":[0,0,0,31,0,0,0], ".":[0,0,0,0,0,6,6],
        "_":[0,0,0,0,0,0,31], "/":[1,1,2,4,8,16,16],
        "A":[14,17,17,31,17,17,17], "S":[15,16,16,14,1,1,30],
        "T":[31,4,4,4,4,4,4], "R":[30,17,17,30,20,18,17],
        "L":[16,16,16,16,16,16,31], "U":[17,17,17,17,17,17,14],
        "N":[17,25,25,21,19,19,17], "G":[14,17,16,23,17,17,14],
        "P":[30,17,17,30,16,16,16], "O":[14,17,17,17,17,17,14]
    ]

    static func supports(_ word: String) -> Bool {
        word.allSatisfy { glyphs[$0] != nil }
    }

    var body: some View {
        Canvas { context, _ in
            var bright = Path(), dim = Path()
            for (n, letter) in word.enumerated() {
                for (y, bits) in (Self.glyphs[letter] ?? []).enumerated() {
                    for x in 0..<5 where bits & (16 >> x) != 0 {
                        let col = 6*n + x
                        let rect = CGRect(x: CGFloat(col)*pitch, y: CGFloat(y)*pitch, width: pitch*0.84, height: pitch*0.84)
                        if col < lit { bright.addEllipse(in: rect) } else { dim.addEllipse(in: rect) }
                    }
                }
            }
            context.fill(bright, with: .foreground)
            context.opacity = 0.14
            context.fill(dim, with: .foreground)
        }.frame(width: CGFloat(max(0, word.count*6-1))*pitch, height: 7*pitch)
            .accessibilityLabel(word)
    }
}

struct MatrixWord: View {
    @Environment(\.ribbonInk) private var ribbonInk
    let motion: Bool
    let target: String
    private static func pitch(_ word: String) -> CGFloat {
        let cols = word.count * 6 - 1
        return cols <= 36 ? 8.8 : cols <= 52 ? 6 : cols <= 79 ? 4 : 2
    }

    static func title(for target: String) -> String {
        let name = target.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        // Strip only a versioned GPT prefix. Keep the version when there is no codename.
        let suffix = name.replacingOccurrences(of: #"^GPT-[0-9]+(?:\.[0-9]+)*-"#,
                                              with: "", options: .regularExpression)
        return suffix.isEmpty ? name : suffix
    }

    enum Act: Int, CaseIterable {
        case reels, flap, magnet, cat, saucer
        var duration: Double { [1.55, 1.3, 1.65, 3.1, 2.7][rawValue] }
        var label: String { ["机械滚轮","机场翻牌","磁力重组","像素猫","飞碟偷字"][rawValue] }
    }
    struct Show {
        let act: Act
        let from: String
        let reverse: Bool
        var start = Date()
    }
    @State private var show: Show?
    @State private var index = 0
    @State private var pointer: CGPoint?
    @State private var reverse = false
    @State private var switchFlip = false
    let folded: Bool

    private func play(_ act: Act, from: String) {
        guard motion else { return }
        show = Show(act: act, from: from, reverse: reverse)
        if act == .reels { reverse.toggle() }
    }

    var body: some View {
        let word = Self.title(for: target)
        let enabled = motion && !Theme.reduceMotion
        let ink = ribbonInk ?? Face.orange
        Group {
            if !word.isEmpty && word.count <= 26 && MatrixText.supports(word) {
                TimelineView(.animation(minimumInterval: 1/60, paused: show == nil || !enabled)) { tick in
                    let current = enabled ? show : nil
                    let age = current.map { max(0,tick.date.timeIntervalSince($0.start)) } ?? 0
                    Canvas { c, _ in
                        Self.draw(&c, word: word, show: current, age: age, ink: ink,
                                  pointer: enabled ? pointer : nil, folded: folded)
                    }
                }
                .frame(width: 504, height: 96)
                .frame(width: 320, height: 96, alignment: .leading)
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    if case .active(let point) = phase, enabled { pointer = point }
                    else { pointer = nil }
                }
                .onTapGesture {
                    play(Act.allCases[index], from: word)
                    index = (index+1) % Act.allCases.count
                }
                .contextMenu {
                    ForEach(Act.allCases, id: \.rawValue) { act in
                        Button(act.label) { play(act, from: word) }.disabled(!enabled)
                    }
                }
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("点击轮播，右键选择动画")
            } else {
                Text(verbatim: word).font(.system(size: 28, weight: .bold, design: .monospaced))
                    .lineLimit(2).minimumScaleFactor(0.45).truncationMode(.middle)
            }
        }
        .foregroundStyle(ink).frame(width: 320, height: 56, alignment: .leading)
        .accessibilityLabel(target)
        .onChange(of: enabled) { if !enabled { show = nil; pointer = nil } }
        .onChange(of: word) { old, _ in
            show = nil
            if enabled && word.count <= 26 && MatrixText.supports(word) {
                play(switchFlip ? .flap : .reels, from: old)
                switchFlip.toggle()
            }
        }
        .task(id: show?.start) {
            guard let run = show else { return }
            do {
                if run.act == .reels || run.act == .flap {
                    for i in 0..<min(6,word.count) {
                        let lock = (run.act == .reels ? 0.96 : 0.79) + 0.38 * Double(i)/Double(max(1,min(6,word.count)-1))
                        try await Task.sleep(for: .seconds(max(0,lock+run.start.timeIntervalSinceNow)))
                        try Task.checkCancellation()
                        Sonar.shared.play([Double(760+i*82)], duration: 0.015, mechanical: true)
                    }
                }
                try await Task.sleep(for: .seconds(max(0,run.act.duration+run.start.timeIntervalSinceNow)))
                try Task.checkCancellation()
                show = nil
            } catch {}
        }
    }

    static func draw(_ c: inout GraphicsContext, word: String, show: Show?, age: Double,
                     ink: Color, pointer: CGPoint?, folded: Bool) {
        let act = show?.act
        let letters = Array(word), old = Array(show?.from ?? word)
        let p = pitch(word), top = 48 - 3.5*p
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        let victim = letters.count/2
        let center = (Double(victim)*6+2.5)*p
        func unit(_ v: Double) -> Double { min(1,max(0,v)) }
        func ease(_ v: Double) -> Double { let a = unit(v); return a*a*(3-2*a) }
        let lift = ease((age-0.72)/0.53) - ease((age-1.65)/0.37)
        let catX = -28 + (Double(letters.count)*6*p+56)*age/3.1
        let jump = sin(Double.pi*unit((age-1.15)/0.68))
        let shipX = center + (361-center)*(1-ease(age/0.65)+ease((age-2.12)/0.58))
        func stamp(_ rows: [Int], x: Double, y: Double, color: Color) {
            var pixels = Path()
            for (j,row) in rows.enumerated() {
                for i in 0..<16 where row & (1<<i) != 0 {
                    pixels.addRect(CGRect(x:x.rounded()+Double(i*2), y:y.rounded()+Double(j*2), width:2,height:2))
                }
            }
            c.fill(pixels, with: .color(color))
        }
        if act == .saucer {
            var cone = Path()
            cone.move(to: CGPoint(x:shipX,y:15))
            cone.addLine(to:CGPoint(x:center-3*p,y:48+3.5*p))
            cone.addLine(to:CGPoint(x:center+3*p,y:48+3.5*p))
            cone.closeSubpath()
            c.fill(cone, with:.color(ink.opacity(0.16*(ease((age-0.6)*6)-ease((age-1.96)*7)))))
        }
        if act == .reels {
            c.clip(to: Path(CGRect(x:0,y:top-0.5,width:320,height:p*7+1)))
        }
        for (n,letter) in letters.enumerated() {
            let left = Double(n*6)*p
            let rank = Double(show?.reverse == true ? letters.count-1-n : n)/Double(max(1,letters.count-1))
            let start = rank*0.19
            let t = max(0,age-start)
            let first = n < old.count ? old[n] : " "
            func symbol(_ k: Int, _ end: Int) -> Character {
                if k <= 0 { return first }
                if k >= end { return letter }
                return alphabet[(k*11+n*7)%alphabet.count]
            }
            func glyph(_ ch: Character, offset: Double = 0, half: Int = 0, scale: Double = 1, alpha: Double = 1) {
                guard let rows = MatrixText.glyphs[ch] else { return }
                var path = Path()
                for (j,bits) in rows.enumerated() {
                    for i in 0..<5 where bits & (16>>i) != 0 {
                        var x = left+(Double(i)+0.42)*p
                        var y = top+(Double(j)+0.42)*p+offset
                        var r = p*0.42, ry = r
                        if half != 0 {
                            if (y < 48) != (half < 0) { continue }
                            y = 48+(y-48)*scale; ry *= scale
                        } else if act == .magnet {
                            let seed = Double((n*29+j*5+i)%23)/23
                            let a = ease((age-seed*0.16)/0.60)-ease((age-0.8-seed*0.15)/0.65)
                            let angle = seed*19+age*8
                            x += ((folded ? 310 : 424)-x+cos(angle)*28)*a
                            y += (sin(angle)*31+48-y)*a + sin(a*Double.pi)*12*cos(angle)
                            r *= 1-0.46*a; ry = r
                        } else if act == .saucer && n == victim {
                            x += (center-x)*lift*0.93
                            y += (14-y)*lift
                            y += 4*sin(Double.pi*unit((age-2.02)/0.16))
                            r *= 1-lift; ry = r
                        } else if act == .cat {
                            y += 3*ease(1-abs(x-catX)/22)*(1-jump)
                        } else if act == nil, let pointer {
                            let dx = x-pointer.x, dy = y-pointer.y
                            let distance = hypot(dx,dy)
                            let force = ease(1-distance/44)
                            x += dx*force*0.36
                            y += dy*force*0.36-4*force
                        }
                        path.addEllipse(in:CGRect(x:x-r,y:y-ry,width:r*2,height:ry*2))
                    }
                }
                c.fill(path,with:.color(ink.opacity(alpha)))
            }
            if act == .reels {
                let u = unit(t/(0.96+rank*0.19))
                let end = 10+n%4
                let position = Double(end)*(1-pow(1-u,2.2))
                let k = Int(position)
                let bounce = 0.075*sin(Double.pi*unit((u-0.84)/0.16))
                for h in k...min(end,k+1) {
                    let d = Double(h)-position-bounce
                    glyph(symbol(h,end),offset:d*p*8,alpha:1-0.85*abs(d))
                }
            } else if act == .flap {
                let u = unit(t/(0.79+rank*0.19))
                let pos = 5*(1-pow(1-u,1.5))
                let k = Int(pos), f = pos-Double(k)
                let s = abs(cos(f*Double.pi))
                if f > 0 && f < 0.5 { glyph(symbol(k+1,5),half:-1,alpha:1-s) }
                if f >= 0.5 { glyph(symbol(k,5),half:1,alpha:1-s) }
                glyph(symbol(f < 0.5 ? k : k+1,5),half:-1,scale:f < 0.5 ? s : 1,alpha:f < 0.5 ? 0.45+0.55*s : 1)
                glyph(symbol(f < 0.5 ? k : k+1,5),half:1,scale:f < 0.5 ? 1 : s,alpha:f < 0.5 ? 1 : 0.45+0.55*s)
            } else { glyph(letter) }
        }
        if act == .cat {
            let step = Int(age*9)%2 == 0
            let y = top-15+4*(1-jump)-jump*min(12,top-16)
            stamp([0x110,0x1f0,0x1f1,0x0b3,0x1fe,0x0fc,step ? 0x84 : 0x48,step ? 0x84 : 0x48],
                  x:catX-9,y:y,color:ink)
            stamp([1],x:catX+5,y:y+6,color:.white)
        } else if act == .saucer {
            c.opacity = ease(age/0.2)-ease((age-2.5)/0.2)
            stamp([0x70,0xf8,0x1fc,0x7ff,0x1fff,0xeee,0x3f8],x:shipX-13,y:2+sin(age*8),color:ink)
            stamp([0x111],x:shipX-9,y:12+sin(age*8),color:.white)
        }
    }

}

private struct MatrixPrint: View {
    @Environment(\.ribbonInk) private var ribbonInk
    let scanning: Bool
    let testing: Bool
    let folded: Bool
    let progress: Double
    let motion: Bool
    let mismatches: Int
    let allMatched: Bool
    @State private var scanStart = Date.now
    @State private var hit = Date.distantPast
    @State private var success = false
    @State private var glitch: CGFloat = 0
    @State private var gaze: CGPoint?
    @State private var blink = false
    private var watching: Bool {
        gaze != nil && motion && !testing && !folded && hit == .distantPast
    }
    // Sample positions transcribed from the supplied 28 × 31 display.
    private static let rows = [
        0b0000000011111111110000000000,
        0b0000000111000000011100000000,
        0b0000011000011111000110000000,
        0b0000110011111111110011010000,
        0b0000100110000000011001100000,
        0b0001101100111111001100101000,
        0b0101011011100001110110110100,
        0b0011010010001100011010010100,
        0b0010110100111111001001010100,
        0b1010101101100000100101010100,
        0b1010101011011110010101010100,
        0b1010101010110011010101010100,
        0b1010101010100001010101010100,
        0b1010101010101101110101010100,
        0b1010101010111111010101010101,
        0b1010101010101001010101010100,
        0b1010101010101111010101010100,
        0b0010101010100110110101011010,
        0b0101001011010001101010101010,
        0b0101010101001111011010101010,
        0b0101010100100000110101010100,
        0b0010101010111001101101010100,
        0b0010101011001111001010111000,
        0b0001010101100000110110101000,
        0b0001010110011111100101010000,
        0b0000101011000100011011010000,
        0b0000101101110001110010100000,
        0b0000010110011111001101000000,
        0b0000000011000000011000000000,
        0b0000000000111111110000000000,
        0b0000000000000100000000000000,
    ]
    // Keep the idle fingerprint static. Core Animation moves a single ring
    // behind a fixed dot mask without scheduling SwiftUI layout every frame.
    private struct IdleRipple: NSViewRepresentable {
        func makeNSView(context: Context) -> NSView {
            let view = NSView(frame: CGRect(x: 0, y: 0, width: 168, height: 188))
            let dots = CGMutablePath()
            for (y, row) in MatrixPrint.rows.enumerated() {
                for x in 0..<28 where row & (1 << (27-x)) != 0 {
                    dots.addEllipse(in: CGRect(x: x*6, y: y*6, width: 5, height: 5))
                }
            }
            let mask = CAShapeLayer()
            mask.frame = view.bounds
            mask.path = dots
            let ring = CAShapeLayer()
            ring.frame = view.bounds
            ring.isGeometryFlipped = true
            ring.mask = mask
            ring.fillColor = nil
            ring.strokeColor = NSColor.yellow.withAlphaComponent(0.13).cgColor
            ring.lineWidth = 19.2
            view.layer = ring
            view.wantsLayer = true
            let ripple = CABasicAnimation(keyPath: "path")
            func circle(_ r: CGFloat) -> CGPath {
                CGPath(ellipseIn: CGRect(x: 83.5-r, y: 92.5-r, width: 2*r, height: 2*r), transform: nil)
            }
            ripple.fromValue = circle(0.01)
            ripple.toValue = circle(120)
            ripple.duration = 4
            ripple.repeatCount = .infinity
            ring.add(ripple, forKey: "ripple")
            return view
        }

        func updateNSView(_ view: NSView, context: Context) {}
    }

    var body: some View {
        ZStack {
            let idle = !scanning && hit == .distantPast
            TimelineView(.animation(minimumInterval: 1/40, paused: idle || !motion || folded)) { tick in
                Canvas { c, _ in
                    let time = tick.date.timeIntervalSince(scanStart)
                    let line = Int(max(0, time) * 24) % 38
                    let age = tick.date.timeIntervalSince(hit)
                    let burst = motion && age >= 0 && age < 0.62
                    let radius = age * 38
                    var lit = Path(), dark = Path(), beam = Path(), halo = Path(), trail = Path()
                    for (y,row) in Self.rows.enumerated() {
                        for x in 0..<28 {
                            var rect = CGRect(x: x*6, y: y*6, width: 5, height: 5)
                            if motion && scanning && y == line { beam.addEllipse(in: rect); continue }
                            guard row & (1 << (27-x)) != 0 else {
                                dark.addEllipse(in: rect.insetBy(dx: 1.5, dy: 1.5))
                                continue
                            }
                            if watching && hypot(Double(x)-13.5, Double(y)-15) < 8.6 { continue }
                            if burst && !success && ((8...11).contains(y) || (18...20).contains(y)) {
                                rect.origin.x += glitch
                                if Int(age*9) % 2 == 0 && (x+y)%3 != 0 { halo.addEllipse(in: rect); continue }
                            }
                            lit.addEllipse(in: rect)
                            if motion && scanning && !burst && (1...5).contains(line-y) {
                                if line-y <= 2 { halo.addEllipse(in: rect) } else { trail.addEllipse(in: rect) }
                            } else if burst && success && abs(hypot(Double(x)-13.5, Double(y)-15)-radius) < 1.6 {
                                halo.addEllipse(in: rect)
                            }
                        }
                    }
                    if watching, let gaze {
                        let dx = ((gaze.x-84)/42).rounded()*3
                        let dy = ((gaze.y-94)/47).rounded()*3
                        for eye in [60.0,102.0] {
                            for i in -1...1 {
                                for j in -2...2 where !blink || j == 0 {
                                    if abs(i*j) == 2 { continue }
                                    let dot = CGRect(x:eye+dx+Double(i*6),y:78+dy+Double(j*6),width:5,height:5)
                                    if i == 0 && j == -1 { halo.addEllipse(in:dot) }
                                    else { lit.addEllipse(in:dot) }
                                }
                            }
                        }
                        for i in -3...3 {
                            lit.addEllipse(in:CGRect(x:81+i*6,y:110-i*i,width:5,height:5))
                        }
                    }
                    c.fill(dark, with: .color(Color(white: 0.13)))
                    c.fill(lit, with: .color((ribbonInk ?? Face.orange)))
                    c.fill(trail, with: .color(.yellow.opacity(0.14)))
                    let glow = burst ? (success ? Face.good : Face.bad) : Color.yellow.opacity(0.45)
                    c.fill(halo, with: .color(glow))
                    c.fill(beam, with: .color(Color(red: 1, green: 0.72, blue: 0.32)))
                }
            }
            .overlay {
                if idle && motion && !folded && !watching { IdleRipple().allowsHitTesting(false) }
            }
            .scaleEffect(x: folded ? 0.8 : 1, y: folded ? 0.025 : 1)
            .opacity(folded ? 0 : 1)
            HStack(spacing: 3) {
                ForEach(0..<17, id: \.self) { i in
                    Circle().fill(Double(i)/17 < progress ? Face.good : (ribbonInk ?? Face.orange).opacity(0.58))
                        .frame(width: 5, height: 5)
                }
            }.opacity(folded ? 1 : 0)
        }.frame(width: 168, height: 188).accessibilityHidden(true)
            .animation(motion ? .easeInOut(duration: 0.23) : nil, value: folded)
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if case .active(let point) = phase, motion { gaze = point }
                else { gaze = nil }
            }
            .onChange(of: motion) { if !motion { gaze = nil } }
            .task(id: watching) {
                blink = false
                guard watching else { return }
                do {
                    while !Task.isCancelled {
                        try await Task.sleep(for: .seconds(2.4))
                        blink = true
                        try await Task.sleep(for: .milliseconds(125))
                        blink = false
                    }
                } catch {}
            }
            .onChange(of: testing) { _, active in
                if active { scanStart = .now; hit = .distantPast }
                else if allMatched { success = true; hit = .now }
            }
            .task(id: hit) {
                glitch = 0
                guard hit != .distantPast else { return }
                let end = hit.addingTimeInterval(0.62)
                for shift: CGFloat in motion && !success ? [3, -3] : [] {
                    guard !Task.isCancelled else { return }
                    glitch = shift
                    try? await Task.sleep(for: .milliseconds(17))
                }
                guard !Task.isCancelled else { return }
                glitch = 0
                try? await Task.sleep(for: .seconds(max(0, end.timeIntervalSinceNow)))
                if !Task.isCancelled { hit = .distantPast }
            }
            .onChange(of: scanning) { if scanning { scanStart = .now } }
            .onChange(of: mismatches) { old, new in
                if new > old { success = false; hit = .now }
            }
    }
}

private struct RollingCount: View {
    let count: Int
    let motion: Bool
    private struct Roll {
        let from: Int
        let start = Date()
    }
    @State private var roll: Roll?
    var body: some View {
        let pitch: CGFloat = count < 100 ? 4 : 2
        let digits = Array(String(format: "%02d", count))
        TimelineView(.animation(minimumInterval: 1/60, paused: roll == nil || !motion)) { tick in
            let age = roll.map { tick.date.timeIntervalSince($0.start) } ?? 1
            let old = motion ? roll?.from ?? count : count
            HStack(spacing: pitch) {
                ForEach(digits.indices, id: \.self) { i in
                    let order = digits.count-1-i
                    let divisor = Int(pow(10.0,Double(order)))
                    let delta = count/divisor-old/divisor
                    let steps = delta == 0 ? 0 : (abs(delta)-1)%10+1
                    let direction = delta < 0 ? -1 : 1
                    let u = min(1,max(0,(age-Double(order)*0.075)/0.34))
                    let pos = Double(steps)*(1-pow(1-u,2.4))
                    let start = old/divisor%10
                    ZStack {
                        ForEach(0..<2,id: \.self) { extra in
                            let slot = Int(pos)+extra
                            let digit = (start+direction*slot+20)%10
                            MatrixText(word: String(digit), pitch: pitch)
                                .offset(y: (Double(slot)-pos)*Double(direction)*7*pitch)
                        }
                    }.clipped()
                }
            }
        }
        .onChange(of: count) { before, _ in roll = motion ? Roll(from:before) : nil }
        .onChange(of: motion) { if !motion { roll = nil } }
        .task(id: roll?.start) {
            guard roll != nil else { return }
            try? await Task.sleep(for: .milliseconds(350+75*digits.count))
            if !Task.isCancelled { roll = nil }
        }
    }
}

private struct Summary<Banner: View>: View {
    @EnvironmentObject var m: Model
    @ViewBuilder var banner: () -> Banner
    private func stat(_ tint: Color, _ title: String, _ kind: String) -> some View {
        let count = m.count(kind)
        return VStack(alignment: .leading, spacing: 8) {
            RollingCount(count: count, motion: m.panelMotion)
                .frame(height: 28).foregroundStyle(tint)
            Text(title).font(Face.label).foregroundStyle(Face.dim)
        }.frame(minWidth: 52, alignment: .leading)
        .accessibilityElement(children: .ignore).accessibilityLabel("\(title) \(count)")
    }
    var body: some View {
        ZStack(alignment: .leading) {
            MatrixPrint(scanning: m.testing && m.count("progress") > 0, testing: m.testing,
                        folded: m.foldedPrint, progress: m.progressFraction, motion: m.panelMotion,
                        mismatches: m.count("mismatch"), allMatched: !m.batch.isEmpty && m.count("match") == m.batch.count)
                .frame(maxWidth: .infinity, alignment: .trailing)
            VStack(alignment: .leading, spacing: 0) {
                TargetMenu().frame(maxWidth: 316, alignment: .leading)
                MatrixWord(motion: m.panelMotion && !m.busy && !m.testing, target: m.target, folded: m.foldedPrint)
                    .frame(height: 96)
                HStack(spacing: 20) {
                    stat(Face.good, "匹配", "match")
                    stat(Face.bad, "不匹配", "mismatch")
                    stat(Face.wait, "待确认", "unknown")
                    if !m.batch.isEmpty {
                        SummaryBar().frame(width: 92)
                            .help("本轮已测 \(m.completed) 个 · 匹配 \(m.count("match"))/\(m.completed)，点击定位账号")
                    }
                }
                Spacer(minLength: 0)
                banner().frame(width: 320, height: 28, alignment: .leading)
            }.padding(.vertical, 8)
        }.padding(.horizontal, 24).frame(height: Face.screenHeight)
        .background(Face.panel, in: Cut())
    }
}

private struct ImportView: View {
    @EnvironmentObject var m: Model
    var body: some View {
        VStack(spacing: 11) {
            MatrixMark(icon: .add, pitch: 4)
                .foregroundStyle(orange).padding(.bottom, 6)
            Text(m.error == nil ? "添加 Codex 账号" : "未能导入账号").font(.system(size: 17, weight: .bold))
            Text(m.error ?? "只读取账号列表，导入后可自由勾选。").lineLimit(3).multilineTextAlignment(.center).foregroundStyle(muted).font(.system(size: 12))
            Button { m.refresh() } label: {
                HStack(spacing: 6) {
                    Pixel(.plus).foregroundStyle(.white).frame(width: 24, height: 24).background(orange, in: Dial.key)
                    Text(m.busy ? "正在导入…" : m.error == nil ? "从 magpie 导入" : "重试导入").foregroundStyle(.black)
                }.font(.system(size: 12, weight: .semibold)).padding(5).padding(.trailing, 9).background(.white, in: Dial.key)
            }.padding(.top, 6)
        }.disabled(m.busy).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct MatrixQuota: View {
    @EnvironmentObject var m: Model
    let disabled: Bool
    let quota: PanelQuota?
    let date: Date
    var body: some View {
        let end = quota?.next(at: date)
        let old = quota.map { $0.stale || date.timeIntervalSince($0.synced) > 600 } ?? false
        let estimate = old || quota?.estimated == true
        let remaining = quota?.remaining
        let tomorrow = end.map { !Calendar.current.isDate($0, inSameDayAs: date) } ?? false
        let color = (remaining ?? 0) < 25 ? Face.wait : Face.good
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 8) {
                if let end {
                    let minutes = Int(ceil(end.timeIntervalSince(date) / 60))
                    MatrixText(word: m.countdown ? String(format: "%02d:%02d", minutes / 60, minutes % 60) : end.formatted(.dateTime.locale(Locale(identifier: "en_GB")).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)), pitch: 2)
                        .foregroundStyle(estimate ? Face.wait : Color(white: 0.9))
                } else { Text("—") }
                Text(end == nil ? (disabled ? "已停用" : quota?.missing ?? "未同步") :
                     (m.countdown ? "剩余" : tomorrow ? "明日" : "5h") + (estimate ? " · 估算" : m.countdown ? " · 时分" : " 刷新"))
            }.frame(width: 64, alignment: .leading)
            VStack(alignment: .leading, spacing: 4) {
                if let remaining {
                    MatrixText(word: String(format: remaining.rounded() == remaining ? "%.0f%%" : "%.1f%%", remaining), pitch: 2)
                        .foregroundStyle(.white)
                } else { Text("—") }
                HStack(spacing: 2) {
                    ForEach(0..<10, id: \.self) { n in
                        Circle().fill(Double(n)*10 < (remaining ?? 0) ? color : Color(white: 0.17))
                            .frame(width: 5, height: 5)
                    }
                }.accessibilityHidden(true)
                Text(remaining == nil ? "周余缺失" : old ? "周余 · 旧" : "周剩余")
            }.frame(width: 72, alignment: .leading)
        }.font(.system(size: 10)).foregroundStyle(Face.dim)
        .help(quota.map { "Orbit · 上次同步 " + $0.synced.formatted(date: .abbreviated, time: .shortened) } ?? "暂无 Orbit 额度数据")
    }
}

private struct FaceSample: View {
    let kind: String

    static func pattern(_ kind: String) -> [Int] {
        switch kind {
        case "match": [7,7,7]
        case "mismatch": [5,2,5]
        case "unknown", "waiting": [2,5,2]
        case "progress": [4,2,1]
        default: [0,2,0]
        }
    }

    static func path(_ kind: String, offset: CGFloat = 0) -> Path {
        var dots = Path()
        for (y,row) in pattern(kind).enumerated() {
            for x in 0..<3 where row & (4 >> x) != 0 {
                dots.addEllipse(in: CGRect(x: offset + CGFloat(x*3), y: CGFloat(y*3), width: 2.6, height: 2.6))
            }
        }
        return dots
    }

    var body: some View {
        Self.path(kind).fill(.foreground).frame(width: 10, height: 10)
    }
}

private struct ChargeCells: View {
    let question: Int
    let waiting: Bool
    let motion: Bool
    var body: some View {
        TimelineView(.animation(minimumInterval: 1/18, paused: !motion)) { tick in
            let phase = tick.date.timeIntervalSinceReferenceDate * (waiting ? 3.5 : 7)
            let glow = motion ? 0.68 + 0.3 * sin(phase) : 1
            HStack(spacing: 9) {
                ForEach(1...3, id: \.self) { n in
                    FaceSample(kind: "match").scaleEffect(1.35)
                        .foregroundStyle(waiting ? Face.wait : Face.orange)
                        .opacity(n < question ? 1 : n == question ? glow : 0.17)
                }
            }
        }.frame(height: 20).accessibilityHidden(true)
    }
}

struct HistoryTrail: View {
    let rows: [Observation]
    var home = false
    let select: (Observation) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach((0..<(home ? 8 : 12)).reversed(), id: \.self) { i in
                if i < rows.count {
                    let row = rows[i]
                    let hint = row.date.formatted(date: .numeric, time: .standard) + " · " + row.source + " · " + row.target + " · " + row.title
                    Button { select(row) } label: {
                        Canvas { ctx, _ in
                            let tint = Dial.resultColor(row.event.kind)
                            if home {
                                ctx.translateBy(x: 1, y: 6)
                                ctx.fill(FaceSample.path(row.event.kind), with: .color(tint))
                            } else {
                                for y in 0..<3 {
                                    ctx.fill(Path(ellipseIn: CGRect(x: 1, y: y*6+4, width: 3, height: 3)), with: .color(tint))
                                }
                            }
                        }.frame(width: home ? 12 : 6, height: 24).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(hint).accessibilityLabel(hint).accessibilityHint("定位时间线记录")
                } else {
                    Color.clear.frame(width: home ? 12 : 6, height: 24)
                }
            }
        }
    }
}

private struct RowCenters: PreferenceKey {
    static let defaultValue: [String: CGFloat] = [:]
    static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private struct AccountRow: View {
    @State private var groupDraft = ""
    @State private var editGroup = false
    @EnvironmentObject var m: Model
    let account: Account
    let date: Date
    @State private var over = false
    @State private var flash = false
    @State private var editingName = false
    @State private var draft = ""
    @FocusState private var nameFocused: Bool
    var result: Event? { m.results[account.id] }
    var picked: Bool { m.selected.contains(account.id) }
    var hasDetail: Bool { ["match", "mismatch", "unknown"].contains(result?.kind) }
    var expanded: Bool { m.expanded.contains(account.id) }
    var isActive: Bool { result?.kind == "progress" }
    var name: String { m.displayName(for: account) }
    var state: (String, Color) {
        if !m.supports(account) { return ("不支持", muted) }
        switch result?.kind {
        case "match": return ("匹配", Face.good)
        case "mismatch": return ("不匹配", Face.bad)
        case "unknown": return ("待确认", Face.wait)
        case "waiting": return ("等待重试", amber)
        case "progress": return ((result?.retried == true ? "重试 " : "") + "第 \(result?.question ?? 1)/3 题", orange)
        case "cancelled": return ("已停止", muted)
        case "queue": return ("排队中", muted)
        default: return (account.off ? "已停用" : picked ? "待测" : "—", muted)
        }
    }
    var subtitle: String {
        if let reason = result?.reason { return (result?.retried == true ? "重试后 · " : "") + explanation(reason) }
        if let prediction = result?.prediction { return prediction }
        if m.masked { return account.plan.capitalized }
        return (account.plan.isEmpty ? "Codex" : account.plan.capitalized) + "  ·  " + account.id.suffix(5)
    }
    var rowTint: Color {
        if isActive { return orange.opacity(0.08) }
        if over { return .white.opacity(0.075) }
        return .clear
    }
    var body: some View {
        VStack(spacing: 0) {
            row
            if let risk = m.orbitRisks[account.id] {
                Text("预热暂停 · " + risk)
                    .font(.caption).foregroundStyle(amber).lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal,12).padding(.bottom,7)
            }
            if result?.kind == "waiting", let deadline = result?.deadline {
                HStack {
                    Text((result?.reason == "HTTP 529" ? "529 · 服务繁忙  " : "") + "第 \(result?.question ?? 1) 题")
                    TimelineView(.periodic(from: .now, by: 1)) { tick in
                        let left = max(0, Int(ceil(deadline.timeIntervalSince(tick.date))))
                        MatrixText(word: String(format: "%02d:%02d", left / 60, left % 60), pitch: 1.85)
                    }
                    Text("后重试 · 保留进度，可能额外消耗额度")
                    Spacer()
                    Button("立即重试") { m.retryNow(account.id) }
                }.font(.caption).foregroundStyle(amber).padding(.horizontal, 12).padding(.bottom, 6)
            }
            if editingName && !m.masked {
                HStack {
                    TextField("本机昵称 · 留空恢复原名", text: $draft)
                        .textFieldStyle(.plain).focused($nameFocused)
                        .onAppear { nameFocused = true }
                        .onSubmit { saveName() }
                    Button("取消") { editingName = false }
                    Button("保存") { saveName() }.foregroundStyle(Face.orange)
                }.padding(10).background(Face.key, in: Cut())
            }
            if expanded {
                HStack {
                    Text(verbatim: m.masked ? name : account.label).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    if !m.masked {
                        Button(m.groups[account.id] ?? "分组") {
                            groupDraft = m.groups[account.id] ?? ""
                            editGroup = true
                        }.popover(isPresented: $editGroup) {
                            VStack {
                                TextField("本机分组 · 清空移出", text: $groupDraft)
                                Button("保存分组") {
                                    m.assignGroup(account.id, groupDraft)
                                    editGroup = false
                                }.keyboardShortcut(.defaultAction)
                            }.padding().frame(width: 215)
                        }
                        Button("昵称") { editName() }
                    }
                    Button("时间线与备注") { m.navigate(.timeline, account: account.id) }
                }.font(Face.label).padding(10).foregroundStyle(Face.dim)
            }
            if expanded, hasDetail, let result {
                VStack(alignment: .leading, spacing: 6) {
                    if let bank = m.scorer, let target = bank.profiles[m.target] {
                        Spectrum("目标 · " + m.target, target)
                        if let id = result.prediction ?? result.topCandidates?.first?.model, let p = bank.profiles[id] {
                            Spectrum("预测 · " + id, p, tint: orange)
                        }
                    }
                    Text(result.scoreText).foregroundStyle(muted)
                    if let reason = result.reason { Text(explanation(reason)).foregroundStyle(amber) }
                    ForEach(Array((result.topCandidates ?? []).prefix(3).enumerated()), id: \.offset) { index, candidate in
                        HStack {
                            Text("\(index + 1)").foregroundStyle(index == 0 ? orange : muted)
                            Text(verbatim: candidate.model)
                            Spacer()
                            Text(candidate.display).monospacedDigit()
                        }
                    }
                }.font(.system(size: 11)).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10).background(.white.opacity(0.04), in: Cut())
                    .padding(.bottom, 5)
            }
        }
    }

    private func editName() {
        draft = m.nicknames[account.id] ?? ""
        editingName = true
    }

    private func saveName() {
        guard !m.masked else { return }
        m.rename(account.id, to: draft)
        editingName = false
    }

    private var row: some View {
        HStack(spacing: 0) {
            Button { m.toggle(account) } label: {
                Pixel(picked ? .tick : .empty)
                    .foregroundStyle(picked ? Face.base : Color(white: 0.42))
                    .frame(width: 17, height: 17)
                    .background(picked ? Face.orange : Color.clear, in: RoundedRectangle(cornerRadius: 3))
                    .frame(width: 28, height: 52).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(m.busy || !m.supports(account)).accessibilityLabel("勾选账号 " + name).accessibilityValue(picked ? "已勾选" : "未勾选")
            Button {
                withAnimation(Dial.snap) {
                    if expanded { m.expanded.remove(account.id) } else { m.expanded.insert(account.id) }
                }
            } label: {
                HStack(spacing: 5) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            if m.favorites.contains(account.id) { MatrixMark(icon: .star).foregroundStyle(orange) }
                            if account.off && result != nil {
                                Pixel(.pause)
                                    .font(.system(size: 11))
                                    .foregroundStyle(amber.opacity(0.92))
                                    .help("magpie 已停用，仍可勾选测试").accessibilityLabel("已停用")
                            }
                            Text(verbatim: name).truncationMode(.tail).fontWeight(.semibold)
                                .foregroundStyle(account.off ? .white.opacity(0.88) : .white)
                        }.font(.system(size: 13))
                        HStack(spacing: 4) {
                            Text(verbatim: subtitle).truncationMode(.middle)
                                .foregroundStyle(result?.kind == "mismatch" && result?.prediction != nil ? Face.bad : Face.dim)
                        }.font(.system(size: 11))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }.frame(height: Face.rowHeight).contentShape(Rectangle())
            }.buttonStyle(.plain).help((m.masked ? name : account.label) + " · " + subtitle)
            if hasDetail && m.supports(account) {
                PrintAccountButton(account: account)
            }
            Button { m.countdown.toggle() } label: {
                MatrixQuota(disabled: account.off, quota: account.off ? nil : m.quotas[account.id], date: date)
                    .frame(height: Face.rowHeight).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityHint("切换刷新时间与剩余时长")
            Group {
                if isActive || result?.kind == "waiting" {
                    ChargeCells(question: result?.question ?? 1, waiting: result?.kind == "waiting", motion: m.panelMotion)
                } else {
                    HistoryTrail(rows: m.trails[account.id] ?? [], home: true) { row in
                        m.navigate(.timeline, account: account.id, event: row.id)
                    }
                }
            }.frame(width: 94).padding(.leading, 4)
            Button {
                if expanded { m.expanded.remove(account.id) } else { m.expanded.insert(account.id) }
            } label: {
                VStack(alignment: .trailing, spacing: 4) {
                    Text(state.0).font(Face.label).foregroundStyle(state.1)
                        .minimumScaleFactor(0.85)
                    if let when = m.checkedAt[account.id] {
                        Text(Calendar.current.isDate(when, inSameDayAs: date)
                            ? when.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
                            : when.formatted(.dateTime.month(.twoDigits).day(.twoDigits).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)))
                            .font(.system(size: 10, design: .monospaced)).foregroundStyle(Face.dim)
                            .help("上次检测 " + when.formatted())
                            .accessibilityLabel("上次检测 " + when.formatted())
                    }
                }.frame(width: 68, alignment: .trailing)
                .lineLimit(1)
                .padding(.trailing, 12)
                .frame(height: Face.rowHeight)
                .contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityHint(expanded ? "收起详情" : "展开详情")
                .help((m.masked ? name : account.label) + " · " + subtitle + " · 历史含全部模型，右侧最新")
            Button { m.testOnly(account) } label: {
                Pixel(.play).scaleEffect(0.78)
                    .foregroundStyle(over ? Face.orange : Face.dim)
                    .frame(width: 28, height: 36).contentShape(Rectangle())
            }.buttonStyle(.plain).padding(.trailing, 5)
                .accessibilityLabel("单测 " + name).help(account.off ? "单独测试停用账号 · 预计 3 次请求" : "单独测试 · 预计 3 次请求")
                .disabled(m.busy || !m.supports(account))
        }
            .lineLimit(1)
            .background(state.1.opacity(flash ? 0.16 : 0))
            .background(rowTint)
            .contentShape(Rectangle())
            .onChange(of: m.masked) { if m.masked { editingName = false; draft = "" } }
            .onHover { over = $0 }
            .onChange(of: m.checkedAt[account.id]) { _, value in
                guard let value, abs(value.timeIntervalSinceNow) < 2, m.matrixMotion, !Theme.reduceMotion else { return }
                flash = true
                withAnimation(.easeOut(duration: 0.46)) { flash = false }
            }
            .contextMenu {
                Button("时间线与备注") { m.navigate(.timeline, account: account.id) }
                Button(m.favorites.contains(account.id) ? "取消收藏" : "收藏到时间线顶部") { m.favorite(account.id) }
                Button("单独测试") { m.testOnly(account) }.disabled(m.busy || !m.supports(account))
                Divider()
                if !m.masked {
                    Button("设置本机昵称…") { editName() }
                    Button("复制账号名") { m.copy(account.label) }
                    Button("复制账号 ID") { m.copy(account.id) }
                }
                if hasDetail && m.supports(account) {
                    Button("打印匿名小票…") { m.previewReceipt(.account(account.id)) }
                }
                Button("复制该行结果") { m.copy(m.rowText(account)) }.disabled(result == nil)
            }
    }
}

private struct Accounts: View {
    @Environment(\.ribbonInk) private var ribbonInk
    @EnvironmentObject var m: Model
    @State private var centers: [String: CGFloat] = [:]
    @GestureState private var dragging: String?
    @GestureState private var dragValue: DragGesture.Value?
    private var translation: CGFloat { dragValue?.translation.height ?? 0 }

    private func destination(_ id: String, drag: DragGesture.Value) -> String? {
        // The moving row's measured center can already include its visual offset.
        // Use the stationary pointer origin for that row and measured centers for its neighbors.
        let y = drag.location.y
        var distance = abs(drag.translation.height)
        var target: String?
        for (other, center) in centers where other != id && abs(center - y) < distance {
            distance = abs(center - y)
            target = other
        }
        return target
    }

    private func handle(_ account: Account, date: Date) -> some View {
        let id = account.id
        return Pixel(.grip)
            .font(.system(size: 10)).foregroundStyle(muted)
            .frame(width: 12, height: Face.rowHeight).contentShape(Rectangle())
            .opacity(account.off || m.busy ? 0 : 0.35)
            .allowsHitTesting(!account.off && !m.busy)
            .help("上下拖动固定账号顺序")
            .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .named("matrixList"))
                .updating($dragging) { _, value, _ in value = id }
                .updating($dragValue) { drag, value, _ in value = drag }
                .onEnded { drag in
                    if let target = destination(id, drag: drag) {
                        withAnimation(Dial.settle) { m.moveAccount(id, to: target, at: date) }
                    }
                })
    }

    private func chip(_ title: String, active: Bool, help: String? = nil, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(Face.label).foregroundStyle(active ? (ribbonInk ?? Face.orange) : Face.dim)
                .padding(.horizontal, 4).frame(height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help ?? title)
    }
    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 4) {
                if !m.masked && !m.groups.isEmpty {
                    Menu {
                        ForEach(Set(m.groups.values).sorted(), id: \.self) { group in
                            Button("仅选 " + group) {
                                m.selected = Set(m.available.filter { m.groups[$0.id] == group }.map(\.id))
                            }
                        }
                    } label: { Image(systemName: "folder") }.fixedSize().accessibilityLabel("按分组选择")
                }
                Text("已选 \(m.picked.count)/\(m.available.count)")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
                chip(m.ranch ? "列表" : "牧场", active: m.ranch) { m.ranch.toggle() }
                Text(m.manualIDs.isEmpty ? "5h 刷新 ↑" : "手动排序").foregroundStyle(Face.dim).font(Face.label).frame(height: 28).overlay {
                    CuePopup(titles: ["按 5h 刷新时间", "手动排序"], selected: m.manualIDs.isEmpty ? 0 : 1) { n in
                        let ids = m.displayAccounts(at: Date()).filter { !$0.off }.map(\.id)
                        withAnimation(Dial.settle) { m.setOrder(n == 0 ? [] : ids) }
                    }
                }.help("启用账号按下次刷新时间排列，拖动左侧手柄可固定顺序")
                if m.hasRecent {
                    chip("异常 \(m.anomalies.count)", active: !m.anomalies.isEmpty && m.selected == m.anomalies) {
                        m.selected = m.anomalies
                    }.disabled(m.anomalies.isEmpty).opacity(m.anomalies.isEmpty ? 0.45 : 1).help("仅选不匹配或待确认的账号")
                }
                chip(m.hasAll ? "取消全选" : "全选", active: m.hasAll) {
                    if m.hasAll { m.selected.removeAll() } else { m.select() }
                }
                chip("仅选启用", active: m.hasOnlyEnabled, help: "只勾选已启用的账号") {
                    m.select(false)
                }
                chip("仅选停用", active: m.hasOnlyOff, help: "只勾选已停用的账号") {
                    m.select(true)
                }
            }.lineLimit(1).minimumScaleFactor(0.8).frame(height: 32)
                .disabled(m.busy)
            ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                TimelineView(.everyMinute) { tick in
                    let ordered = m.displayAccounts(at: tick.date)
                    if m.ranch {
                        Ranch(accounts: ordered)
                    } else {
                    let target = dragging.flatMap { id in dragValue.flatMap { destination(id, drag: $0) } }
                    LazyVStack(spacing: 4) {
                        ForEach(ordered) { a in
                            HStack(alignment: .top, spacing: 0) {
                                handle(a, date: tick.date)
                                AccountRow(account: a, date: tick.date)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background {
                                if !a.off {
                                    GeometryReader { g in
                                        Color.clear.preference(key: RowCenters.self,
                                            value: [a.id: g.frame(in: .named("matrixList")).minY + Face.rowHeight/2])
                                    }
                                }
                            }
                            .background(dragging == a.id ? Face.key : m.results[a.id]?.kind == "mismatch" ? Face.alert : Face.panel)
                            .opacity(a.off && !m.selected.contains(a.id) && m.results[a.id] == nil ? 0.68 : 1)
                            .overlay(alignment: translation > 0 ? .bottom : .top) {
                                if target == a.id && dragging != a.id { Rectangle().fill(orange).frame(height: 2) }
                            }
                            .offset(y: dragging == a.id ? translation : 0)
                            .zIndex(dragging == a.id ? 1 : 0).id(a.id)
                        }
                    }.frame(maxWidth: .infinity).coordinateSpace(name: "matrixList")
                    .onPreferenceChange(RowCenters.self) { centers = $0 }
                    }
                }
            }.onChange(of: m.locate) { _, id in
                if let id { withAnimation(Dial.settle) { proxy.scrollTo(id,anchor: .top) }; m.locate = nil }
            }
            }
        }
    }
}

private struct FaceActions: View {
    var round: Bool
    @Environment(\.ribbonInk) private var ribbonInk
    @EnvironmentObject var m: Model
    var body: some View {
        HStack(spacing: 8) {
            if m.imported {
                Button { m.refresh() } label: {
                    Pixel(.refresh).frame(width: 48, height: Face.keyHeight).background(Face.key, in: Cut())
                }.accessibilityLabel("刷新账号").hoverHelp("刷新账号", "重新读取 Magpie 的账号、开关和模型列表，不发送检测题。").disabled(m.busy)
                Button { m.smart.toggle() } label: {
                    Text(m.smart ? "智能" : "手动").foregroundStyle(m.smart ? (ribbonInk ?? Face.orange) : .white)
                        .frame(width: 52, height: Face.keyHeight).background(Face.key, in: Cut())
                }.disabled(m.busy).hoverHelp("切换检测范围", "手动模式按勾选发送。智能跳过停用、6 小时内手动匹配和 5 分钟内过载的账号。预计次数不含重试。")
                VStack(spacing: 4) {
                    Text("并发")
                    MatrixText(word: String(m.concurrency), pitch: 2)
                }.frame(width: 52, height: Face.keyHeight).background(Face.key, in: Cut())
                .overlay {
                    CuePopup(titles: (1...8).map { "\($0) 个账号并发" }, selected: m.concurrency - 1) {
                        m.concurrency = $0 + 1
                    }
                }.disabled(m.busy).hoverHelp("账号并发数", "最多同时检测 \(m.concurrency) 个账号。每个账号仍依次完成三道题。")
                Button { m.previewReceipt(round ? .round : .recent) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "receipt")
                        Text("赛博验身")
                    }.font(.system(size: 13, weight: .bold)).foregroundStyle(.black)
                        .frame(width: 102,height: Face.keyHeight).background(.white,in:Cut())
                }.disabled(!m.hasResults).opacity(m.hasResults ? 1 : 0.4)
                    .hoverHelp("赛博验身", "检测完成后，预览、复制或保存匿名小票。可切换到单个账号。")
                TimelineView(.periodic(from: .now, by: 10)) { tick in
                    let plan = m.plan(at: tick.date)
                    let count = plan.count
                    let disabled = !m.testing && (m.busy || count == 0)
                    Button { if m.testing { m.stop() } else { m.start(at: tick.date) } } label: {
                        HStack(spacing: 12) {
                            Pixel(m.testing ? .stop : .play)
                            Text(m.testing ? "停止测试  ·  \(m.completed)/\(m.batch.count)" :
                                m.busy ? "正在刷新…" :
                                m.actionTitle(plan))
                        }.foregroundStyle(.black).frame(maxWidth: .infinity).frame(height: Face.keyHeight)
                        .background((ribbonInk ?? Face.orange)).overlay(alignment: .bottomLeading) {
                            if m.testing {
                                GeometryReader { geo in
                                    Color.black.opacity(0.5).frame(width: geo.size.width * m.progressFraction)
                                }.frame(height: 4)
                            }
                        }.clipShape(Cut())
                    }.disabled(disabled).opacity(disabled ? 0.45 : 1)
                }
            } else {
                Pixel(.lock)
                Text("本地评分  ·  不更改账号开关").foregroundStyle(Face.dim)
            }
        }.font(.system(size: 14, weight: .semibold)).frame(height: Face.keyHeight)
    }
}

private struct ActionBar: View {
    @EnvironmentObject var m: Model
    var compact: Bool = false
    var body: some View {
        HStack(spacing: 10) {
            if m.imported {
                Button { m.refresh() } label: {
                    Group {
                        if m.busy && !m.testing {
                            ProgressView().controlSize(.small).tint(.white)
                        } else {
                            Pixel(.refresh)
                        }
                    }
                    .frame(width: compact ? 38 : 44, height: compact ? 38 : 44)
                    .background(Dial.raised, in: Dial.key)
                }.hoverHelp("刷新账号", "重新读取 Magpie 的账号、开关和模型列表，不发送检测题。").disabled(m.busy)
                if !compact && !m.testing {
                    Button { m.smart.toggle() } label: {
                        Text(m.smart ? "智能" : "手动").font(.callout.bold())
                            .foregroundStyle(m.smart ? orange : muted).frame(width: 44, height: 44)
                            .background(Dial.raised, in: Dial.key)
                    }.disabled(m.busy).hoverHelp("切换检测范围", "手动模式按勾选发送。智能跳过停用、6 小时内手动匹配和 5 分钟内过载的账号。预计次数不含重试。")
                }
                SwiftUI.TimelineView(.periodic(from: .now, by: 10)) { tick in
                    let plan = m.plan(at: tick.date)
                    let count = plan.count
                    Button { if m.testing { m.stop() } else { m.start(at: tick.date) } } label: {
                        ZStack(alignment: .leading) {
                            if m.testing {
                                GeometryReader { geo in
                                    Dial.key.fill(orange.opacity(0.28))
                                        .frame(width: max(12, geo.size.width * CGFloat(m.progressFraction)))
                                        .animation(Dial.settle, value: m.progressFraction)
                                }
                            }
                            HStack(spacing: 7) {
                                Pixel(m.testing ? .stop : .play)
                                Text(m.testing ? "停止测试  ·  \(m.completed)/\(m.batch.count)" :
                                     m.busy ? "正在刷新…" :
                                     compact ? (m.smart ? "智能 " : "测试 ") + String(count) :
                                     "测试 \(count) 个 · 预计 \(count * 3) 次请求")
                                    .font(.system(size: compact ? 13 : 14, weight: .bold))
                            }.foregroundStyle(m.testing ? Color.white : graphite).frame(maxWidth: .infinity)
                        }
                        .frame(height: compact ? 38 : 44)
                        .background { if m.testing { Dial.key.fill(Dial.raised) } else { Dial.key.fill(Dial.accent) } }
                        .clipShape(Dial.key)
                    }.disabled(!m.testing && (m.busy || count == 0))
                        .opacity(!m.testing && (m.busy || count == 0) ? 0.45 : 1)
                }
            } else {
                Image(systemName: "lock").font(.system(size: 11.5)).foregroundStyle(muted)
                Text("本地评分  ·  不更改账号开关").foregroundStyle(muted).font(.system(size: 12))
            }
        }
        .padding(compact ? 4 : 7)
        .frame(maxWidth: .infinity)
        .frame(height: compact ? 46 : 58)
        .background(compact ? .clear : graphite.opacity(0.84), in: Dial.tray)
        .clipShape(Dial.tray)
    }
}

private struct DotMascot: View {
    @EnvironmentObject var m: Model
    var dancing = false
    @State private var read = Date.distantPast
    @State private var parse = Date.distantPast
    var body: some View {
        let motion = m.panelMotion
        let uncertain = m.dotError != nil || m.dotResults.contains { $0.statusKind != "match" }
        let happy = !uncertain && !m.dotResults.isEmpty
        TimelineView(.animation(minimumInterval: 1/18, paused: !motion)) { tick in
            let t = motion ? tick.date.timeIntervalSinceReferenceDate : 0
            let reading = motion && tick.date.timeIntervalSince(read) < 0.35
            let busy = !reading && (m.dotParsing || (motion && tick.date.timeIntervalSince(parse) < 0.65))
            let question = uncertain && !busy && !reading && !dancing
            let tilt = dancing ? sin(t*14)*15 : question ? -10 : busy || reading || !motion ? 0 : max(0, cos(t*1.1)-0.78)*sin(t*0.55+1.5)*32
            Canvas { ctx, _ in
                var rows = MatrixIcon.bot.rows
                if busy {
                    rows[0] = Int(t*10).isMultiple(of: 2) ? 56 : 16
                    rows[6] = [146,186,254,186][Int(t*12)%4]
                } else if reading {
                    rows[4] = 387 | (64 >> (Int(t*18)%6))
                } else if dancing || happy && !question {
                    rows[4] = 427
                    rows[5] = 470
                    rows[6] = 146
                    rows[7] = 186
                } else if motion && t.truncatingRemainder(dividingBy: 4.7) < 0.15 {
                    rows[4] = 387
                }
                for (y,row) in rows.enumerated() {
                    for x in 0..<9 where row & (256 >> x) != 0 {
                        let rect = CGRect(x: Double(x)*4.5, y: Double(y)*4.5, width: 3.9, height: 3.9)
                        ctx.fill(Path(ellipseIn: rect), with: .color(reading && y == 4 ? .white : Face.orange))
                    }
                }
            }.frame(width: 41, height: 41).rotationEffect(.degrees(tilt))
                .offset(y: dancing ? -abs(sin(t*10))*12 : 0)
                .overlay(alignment: .topTrailing) {
                    if question { MatrixText(word: "?", pitch: 2.2).foregroundStyle(Face.wait).offset(x: 16, y: -3) }
                }
        }.frame(width: 42, height: 42).accessibilityHidden(true)
            .onChange(of: m.dotInput) { if !m.dotInput.isEmpty { read = .now } }
            .onChange(of: m.dotParsing) { if m.dotParsing { parse = .now } }
            .onChange(of: m.dotResults) { if !m.dotResults.isEmpty { parse = .now } }
    }
}

private struct DotView: View {
    @FocusState private var editing: Bool
    @EnvironmentObject var m: Model
    var body: some View {
        VStack(spacing: Dial.gap) {
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 12) {
                    MatrixText(word: "DOT", pitch: 5.4).foregroundStyle(orange)
                    DotMascot()
                    Spacer()
                    Rail(left: "2 题初筛", right: "3 题正式", second: Binding(get: { m.dotQuestions == 3 }, set: { m.dotQuestions = $0 ? 3 : 2 }))
                }
                HStack(spacing: 6) {
                    ForEach(DotPreset.allCases) { p in
                        let active = m.dotPreset == p
                        Button { m.dotPreset = p } label: {
                            Text(p.rawValue)
                                .font(.system(size: 11, weight: active ? .semibold : .medium))
                                .foregroundStyle(active ? orange : muted)
                                .padding(.horizontal, 9).padding(.vertical, 5)
                                .background(active ? orange.opacity(0.15) : Dial.raised, in: Dial.key)
                        }.buttonStyle(.plain)
                    }
                    Spacer()
                    Button { m.copyDotPrompt() } label: {
                        HStack(spacing: 4) {
                            Pixel(m.dotPromptCopied ? .tick : .copy)
                            Text(m.dotPromptCopied ? "已复制" : "复制题")
                        }
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(m.dotPromptCopied ? green : graphite)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(m.dotPromptCopied ? green.opacity(0.16) : orange, in: Dial.key)
                    }
                }
            }.padding(.horizontal, 16).padding(.vertical, 12).tile(0)

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Rail(left: "全库 \(m.scorer?.profiles.count ?? 83)",right: "仅 GPT",second: $m.gptOnly)
                        .onChange(of: m.gptOnly) { if m.dotParsing || !m.dotResults.isEmpty { m.parseDot() } }
                    Spacer()
                    Button("指纹图鉴") { m.lab = 1 }
                    Button("数字实验") { m.lab = 2 }
                }.font(.system(size: 11,weight: .medium)).foregroundStyle(orange)
                HStack {
                    if m.dotCollapsed {
                        let count = m.dotResults.reduce(0) { $0 + $1.questionCount + $1.errors.count }
                        Button("⌄  \(count) 段 · \(m.dotInput.count) 字 · 编辑") { m.dotCollapsed = false; editing = true }
                            .hoverHelp("编辑回复", "展开原始回复，修改后可重新解析。")
                    } else {
                        Text("Dot 回复").fontWeight(.semibold)
                    }
                    Spacer()
                    if !m.dotInput.isEmpty {
                        Button("追加粘贴") { m.pasteAndParseDot(append: true) }
                            .foregroundStyle(orange).help("合并并解析，同题同模型以新回复为准")
                        Button("清空") { m.dotInput = ""; m.dotResults = []; m.dotError = nil }
                            .font(.system(size: 11)).foregroundStyle(muted).buttonStyle(.plain)
                    }
                }.font(.system(size: 12))
                if !m.dotCollapsed {
                    TextEditor(text: $m.dotInput)
                        .focused($editing)
                        .onChange(of: editing) { _, focused in if focused { NSApp.activate() } }
                        .font(.system(size: 11, design: .monospaced))
                        .scrollContentBackground(.hidden)
                        .padding(8)
                        .frame(minHeight: 110, maxHeight: m.dotResults.isEmpty ? .infinity : 130)
                        .background(Face.key, in: Cut())
                        .overlay(alignment: .topLeading) {
                            if m.dotInput.isEmpty {
                                Text("粘贴子代理的完整回复，或在这里输入…")
                                    .padding(12).foregroundStyle(muted).allowsHitTesting(false)
                            }
                        }
                }
                if m.dotLoading || m.dotParsing {
                    Text(m.dotLoading ? "正在加载本地指纹库…" : "正在解析…").foregroundStyle(muted).font(.caption)
                }
                if let err = m.dotError {
                    Text(err).font(.system(size: 11)).foregroundStyle(amber).lineLimit(2)
                }
                if !m.dotResults.isEmpty {
                    Divider().opacity(0.4)
                    ScrollView {
                        VStack(spacing: 6) {
                            ForEach(m.dotResults) { r in
                                DotRow(result: r)
                            }
                        }
                    }.frame(maxHeight: .infinity)
                } else {
                    Text("支持 `=== Q03 | gpt-6.2-astra ===` 格式，自动识别报错与 1–355 有效整数。")
                        .font(.system(size: 11)).foregroundStyle(muted)
                        .padding(.top, 2)
                }
            }.padding(15).frame(maxWidth: .infinity, maxHeight: .infinity).tile(2)

            HStack(spacing: 8) {
                Button { m.pasteAndParseDot() } label: {
                    HStack(spacing: 6) {
                        Pixel(m.dotInput.isEmpty ? .copy : .play)
                        Text(m.dotInput.isEmpty ? "粘贴并解析" : "解析当前内容").font(.system(size: 13.5, weight: .bold))
                    }
                    .frame(maxWidth: .infinity).frame(height: 44)
                    .foregroundStyle(graphite).background(Dial.accent, in: Dial.key)
                }
                if !m.dotResults.isEmpty {
                    Button { m.exportTicket() } label: { Image(systemName: "receipt").frame(width: 32, height: 44) }.help("复制匿名验身小票")
                    Button { m.exportCard() } label: { Pixel(.photo).frame(width:44,height:44).background(Dial.raised,in:Dial.key) }.accessibilityLabel("复制结果图片").help("复制结果图片")
                    Button { m.copyDotReport() } label: {
                        Pixel(m.dotReportCopied ? .tick : .copy)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(m.dotReportCopied ? green : .white)
                            .frame(width: 44, height: 44)
                            .background(m.dotReportCopied ? green.opacity(0.16) : Dial.raised, in: Dial.key)
                    }.accessibilityLabel("复制解析报告").help("复制解析报告")
                }
            }
            .buttonStyle(.plain)
        }
    }
}

private struct DotRow: View {
    let result: DotModelResult
    @EnvironmentObject var m: Model
    @State private var reference = ""
    @State private var expanded = false

    var body: some View {
        let r = result
        let color = Dial.resultColor(r.statusKind)
        VStack {
            Button { withAnimation(Dial.snap) { expanded.toggle() } } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    MatrixMark(icon: r.statusKind == "match" ? .check : r.statusKind == "mismatch" ? .cross : .pending).foregroundStyle(color)
                    Text(verbatim: r.id).font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Text(r.label).foregroundStyle(color)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down").foregroundStyle(muted)
                }
                Text(r.summary).foregroundStyle(muted)
                if let first = r.topCandidates.first {
                    Text("首选 \(first.model) · " + String(format: "cos %.3f · margin %.4f", first.cosine, r.margin))
                        .monospacedDigit()
                }
                if let reason = r.uncertainty { Text(reason).foregroundStyle(amber) }
            }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
            }
            VStack(alignment:.leading,spacing:5) {
                if expanded {
                    Divider()
                    let selected = r.topCandidates.first { $0.model == reference } ?? r.topCandidates.first
                    if let selected, let profile = m.scorer?.profiles[selected.model] {
                        Spectrum("OBS   /   当前样本",r.observed,tint:orange)
                        Spectrum("REF   /   " + selected.model,profile)
                        Text("相对强度 exp(−20 × ΔLL) · 点击切换参考").foregroundStyle(muted)
                    }
                    ForEach(r.topCandidates, id: \.model) { c in
                        Button { reference = c.model } label: {
                            VStack(alignment:.leading,spacing:3) {
                                HStack { Text(c.model); Spacer(); Text(String(format:"ΔLL %.4f",c.delta)).monospacedDigit() }
                                ProgressView(value: min(1, exp(-20*c.delta)))
                                    .progressViewStyle(MatrixMeter(tint: c.model == selected?.model ? orange : muted))
                            }
                        }
                    }
                    ForEach(r.errors.indices, id: \.self) { i in
                        Text(verbatim: r.errors[i]).foregroundStyle(amber)
                    }
                }
            }
        }
            .font(.system(size: 11)).multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading).padding(10)
            .background(r.statusKind == "mismatch" ? Face.alert : Face.key, in: Cut())
            .contentShape(Rectangle())
        .buttonStyle(.plain)
    }
}

struct PanelContent: View {
    @AppStorage("ribbon") private var position = 0
    @State private var shift = false
    @State private var latest = false
    @State private var showSkipped = false
    @State private var party: Date?
    @EnvironmentObject var m: Model
    var compact: Bool
    var switchMode: () -> Void
    var hide: () -> Void
    @ViewBuilder
    private var statusBanner: some View {
        HStack(spacing: 8) {
            if let error = m.error {
                Text(error).help(error).foregroundStyle(Face.wait)
            } else if m.testing {
                if m.count("waiting") > 0 {
                    Text("\(m.count("waiting")) 个等待重试 · \(m.count("progress")) 个运行中").foregroundStyle(Face.wait)
                } else if let a = m.activeAccount {
                    Text("并发 \(m.count("progress")) · \(m.displayName(for: a))").truncationMode(.middle).help(m.displayName(for: a))
                    Text("第 \(m.results[a.id]?.question ?? 1)/3 题").fixedSize()
                }
            } else if m.smart && m.imported {
                TimelineView(.periodic(from: .now, by: 10)) { tick in
                    let skipped = m.picked.compactMap { a in
                        m.skipReason(a, at: tick.date).map { m.displayName(for: a) + " · " + $0 }
                    }
                    Button("跳过 \(skipped.count) 个 · 将检测 \(m.picked.count - skipped.count) 个 ›") { showSkipped = true }
                        .popover(isPresented: $showSkipped) {
                            VStack(alignment: .leading) {
                                Text("智能跳过明细").font(.headline)
                                if skipped.isEmpty { Text("全部已选账号均可检测") }
                                ScrollView {
                                    VStack(alignment: .leading) {
                                        ForEach(skipped.indices, id: \.self) { i in Text(verbatim: skipped[i]) }
                                    }.frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }.lineLimit(nil).padding().frame(width: 330, height: 235)
                        }
                        .help(skipped.isEmpty ? "全部已选账号均可检测" : skipped.joined(separator: "\n"))
                }
            } else if m.pickedOff > 0 {
                Text("复测提醒 · 已选 \(m.pickedOff) 个停用账号").foregroundStyle(Face.wait)
            } else if let a = m.accounts.first(where: { m.batch.contains($0.id) && m.results[$0.id]?.kind == "mismatch" }) {
                Text(m.displayName(for: a)).truncationMode(.middle).foregroundStyle(Face.bad)
                Text(m.count("mismatch") > 1 ? "等 \(m.count("mismatch")) 个指纹不匹配，建议复测" : "指纹不匹配，建议复测")
                    .fixedSize().foregroundStyle(Face.bad)
            } else {
                Text(!m.imported ? "每个账号 3 道题 · 账号间并发" : m.batch.isEmpty ? "勾选账号后开始检测" :
                    "本轮已测 \(m.completed) 个 · 匹配 \(m.count("match"))/\(m.completed)").foregroundStyle(Face.dim)
            }
            Spacer(minLength: 0)
            if m.hasResults {
                let canRound = m.completed > 0
                let round = canRound && !latest
                Button(round ? "本轮" : "最近") { latest.toggle() }
                    .disabled(!canRound).foregroundStyle(Face.orange)
                    .help("切换复制范围 · 本轮已完成 / 当前模型各账号最近结果")
                Button { m.copySummary(round: round) } label: { copyIcon(.copy, m.copied) }
                    .accessibilityLabel("复制已测结果").hoverHelp("复制已测结果", round ? "仅复制本轮已完成账号。" : "复制当前模型各账号最近结果。")
                Button { m.exportTicket(round: round) } label: { Image(systemName: "receipt").frame(width: 25, height: 28) }
                    .accessibilityLabel("复制匿名验身小票").help("复制匿名验身小票 · 随机判词")
                Button { m.exportCard(round: round) } label: { copyIcon(.photo, m.imageCopied) }
                    .accessibilityLabel("复制结果图片").hoverHelp("复制结果图片", round ? "生成本轮已完成账号的图片。" : "生成当前模型各账号最近结果图片。")
            }
        }.lineLimit(1).font(Face.label).foregroundStyle(Face.dim)
    }

    private func copyIcon(_ icon: FaceSymbol, _ done: Bool) -> some View {
        Pixel(done ? .tick : icon).foregroundStyle(done ? Face.good : .white)
            .scaleEffect(done && m.matrixMotion && !Theme.reduceMotion ? 1.18 : 1)
            .animation(m.matrixMotion && !Theme.reduceMotion ? .spring(duration: 0.22) : nil, value: done)
            .frame(width: 25, height: 28).contentShape(Rectangle())
    }

    @ViewBuilder private var page: some View {
        switch m.page {
        case .timeline:
            AccountTimelineView()
        case .dot:
            DotView()
        case .accounts:
            VStack(spacing: 8) {
                Summary { statusBanner }
                if m.imported { Accounts() } else { ImportView().dashboardCard() }
                FaceActions(round: m.completed > 0 && !latest)
            }
        }
    }
    var body: some View {
        Group {
            if compact {
                Mini(open: switchMode,hide: hide)
            } else {
                VStack(spacing: 8) {
                    FaceHeader(hide: hide) { if m.matrixMotion && !Theme.reduceMotion { party = .now } }
                    if m.lab != 0 { Lab() }
                    else { page.transition(.opacity) }
                }
                .animation(Dial.page, value: m.page)
                .animation(Dial.page, value: m.lab)
                .padding(.horizontal, Face.inset).padding(.vertical, 12)
                .background(FacePlate())
                .overlay {
                    if let party, m.panelMotion {
                        TimelineView(.animation(minimumInterval: 1/30)) { tick in
                            let t = tick.date.timeIntervalSince(party)
                            Canvas { ctx, size in
                                var ring = Path()
                                for y in stride(from: 4.0, to: size.height, by: 8) {
                                    for x in stride(from: 4.0, to: size.width, by: 8)
                                        where abs(hypot(x-74,y-28)-t*810) < 24 {
                                        ring.addEllipse(in: CGRect(x: x-1.5,y: y-1.5,width: 3,height: 3))
                                    }
                                }
                                ctx.fill(ring, with: .color(Face.orange.opacity(0.55)))
                            }
                        }.overlay(alignment: .topLeading) {
                            DotMascot(dancing: true).padding(.leading, 151).padding(.top, 14)
                        }.allowsHitTesting(false).task(id: party) {
                            try? await Task.sleep(for: .seconds(1.6))
                            if !Task.isCancelled { self.party = nil }
                        }
                    }
                }
                .allowsHitTesting(m.ticketPreview == nil)
                .accessibilityHidden(m.ticketPreview != nil)
                .overlay {
                    if let receipt = m.ticketPreview {
                        ReceiptDesk(receipt: receipt).id(receipt.id)
                    }
                }.clipShape(Cut())
            }
        }
        .environment(\.ribbonInk, position == 0 ? nil : Ribbon(rawValue: position)?.ink)
        .brightness(shift ? 0.13 : 0).offset(x: shift ? 2 : 0)
        .onChange(of: position) { shift = m.matrixMotion && !Theme.reduceMotion }
        .task(id: position) {
            try? await Task.sleep(for: .milliseconds(85))
            if !Task.isCancelled { shift = false }
        }
        .onAppear { m.prepareDot() }
        .onChange(of: m.testing) { if m.testing { latest = false } }
        .onChange(of: m.target) { latest = false }
        .onChange(of: m.panelMotion) { if !m.panelMotion { party = nil } }
        .overlay(alignment:.top) {
            if m.imageCopied { Text("已复制图片").padding(9).background(graphite,in:Dial.key).foregroundStyle(green).padding(.top,12).allowsHitTesting(false) }
        }.tint(orange).foregroundStyle(.white).buttonStyle(Touch()).environment(\.colorScheme, .dark)
    }
}

struct MenuFace: View {
    let title: String
    var body: some View {
        HStack(spacing:6) {
            Text(title).lineLimit(1).truncationMode(.middle)
            Pixel(.down).foregroundStyle(Face.dim)
        }.font(.system(size:12,weight:.semibold)).padding(.horizontal,10).frame(height:24).background(Dial.raised,in:Dial.key)
    }
}

private struct Rail: View {
    let left, right: String
    @Binding var second: Bool
    @Namespace private var rail
    var body: some View {
        HStack(spacing:0) {
            ForEach([false,true],id:\.self) { side in
                Button { withAnimation(Dial.snap) { second = side }; feedback() } label: {
                    Text(side ? right : left).font(.system(size:11,weight:.semibold))
                        .foregroundStyle(second == side ? graphite : muted).frame(width:72,height:22)
                        .background { if second == side { Dial.key.fill(orange).matchedGeometryEffect(id:"thumb",in:rail) } }
                        .contentShape(Dial.key)
                }.buttonStyle(.plain)
            }
        }.padding(2).background(.black.opacity(0.55),in:Dial.key)
    }
}

private struct Scope: View {
    @EnvironmentObject var m: Model
    var input: Int = 0
    let channels: Int
    let pulse: Date
    var body: some View {
        TimelineView(.animation(minimumInterval:1/24,paused:!m.panelMotion || channels == 0)) { tick in
            Canvas { ctx,size in
                let w = size.width, h = size.height
                let t = !m.panelMotion ? 0 : tick.date.timeIntervalSinceReferenceDate
                let kick = t == 0 ? 0 : max(0,1-tick.date.timeIntervalSince(pulse)*2)
                for x in stride(from:4.0,to:w,by:8) {
                    for y in stride(from:4.0,to:h,by:8) {
                        ctx.fill(Path(CGRect(x:x,y:y,width:1,height:1)),with:.color(.white.opacity(0.19)))
                    }
                }
                let n = max(1,channels)
                let lane = h / Double(n)
                for i in 0..<n {
                    var trace = Path()
                    for x in stride(from: 1, to: Int(w), by: 3) {
                        let phase = Double(x)*(input.isMultiple(of: 2) ? 0.19 : 0.235) + Double(i)*4 - t*5
                        let a = channels == 0 ? 0.8 : lane*(0.20 + kick*(0.07 + Double(min(355,max(0,input)))/1800))
                        let y = lane*(Double(i)+0.5) + a*sin(phase)*(0.7+0.3*sin(phase*2.3))
                        trace.addEllipse(in: CGRect(x: Double(x)-1, y: y-1, width: 2, height: 2))
                    }
                    ctx.fill(trace,with:.color(orange.opacity(channels == 0 ? 0.55+0.18*sin(t*2) : 1)))
                }
                let light = Theme.reduceMotion ? 1.0 : 0.68 + 0.3*sin(t*2)
                ctx.fill(Path(ellipseIn:CGRect(x:w-7,y:4,width:3,height:3)),with:.color(orange.opacity(light)))
            }
        }.background(Face.panel,in:Cut()).clipped()
        .accessibilityHidden(true)
    }
}

private struct SummaryBar: View {
    @EnvironmentObject var m: Model
    var mini = false
    var body: some View {
        let rows = m.accounts.filter { m.batch.isEmpty ? m.selected.contains($0.id) : m.batch.contains($0.id) }
        ScrollView(.horizontal,showsIndicators:false) {
            HStack(spacing:3) {
                ForEach(rows) { a in
                    let kind = m.results[a.id]?.kind ?? "queue"
                    let state = lamp(kind)
                    Button {
                        m.expanded.insert(a.id)
                        m.locate = a.id
                    } label: {
                        TimelineView(.animation(minimumInterval:0.08,paused:!m.panelMotion || kind != "progress")) { tick in
                            Group {
                                if mini { Circle().fill(state.1) }
                                else { FaceSample(kind: kind).foregroundStyle(state.1) }
                            }
                                .opacity(kind == "progress" && m.panelMotion ? 0.7 + 0.3*sin(tick.date.timeIntervalSinceReferenceDate*5) : 1)
                                .frame(width:mini ? 6 : 10,height:mini ? 6 : 10)
                        }
                    }.buttonStyle(.plain).help(m.displayName(for:a)+" · "+state.0).accessibilityLabel(m.displayName(for:a)+" · "+state.0)
                }
            }
        }.frame(height:mini ? 8 : 12)
    }
    func lamp(_ kind:String) -> (String,Color) {
        switch kind {
        case "waiting": ("等待重试",amber)
        case "progress": ("运行中",orange)
        case "match": ("匹配",green)
        case "mismatch": ("不匹配",red)
        case "unknown": ("待确认",amber)
        case "cancelled": ("已停止",.white.opacity(0.13))
        default: ("待测",.gray)
        }
    }
}

private struct Mini: View {
    @EnvironmentObject var m: Model
    let open,hide: () -> Void
    @State private var hover = false
    var body: some View {
        let rows = m.accounts.filter { m.batch.isEmpty ? m.selected.contains($0.id) : m.batch.contains($0.id) }
        let pet = m.activeAccount ?? rows.first ?? m.accounts.first
        let slot = pet.flatMap { m.petSlots[$0.id] } ?? 0
        let state = pet.map { PetState($0.off, m.lastResult($0.id), risk: m.orbitRisks[$0.id]) } ?? .idle
        HStack(spacing: 10) {
            PetSprite(slot: slot, state: state, feeding: pet != nil && m.feeding == pet?.id,
                      motion: m.panelMotion, selected: false, seed: slot % 32)
                .frame(width: 62, height: 48)
                .background(Dial.raised, in: Dial.key)
                .allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 6) {
                Text(m.error ?? m.target)
                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                    .foregroundStyle(m.error == nil ? .white : Face.bad)
                    .lineLimit(1).truncationMode(.middle)
                HStack(spacing: 7) {
                    Text(m.batch.isEmpty ? "已选 \(rows.count)" : (m.testing ? "检测 " : "进度 ") + "\(m.completed)/\(m.batch.count)")
                        .font(.system(size: 10, weight: .bold)).monospacedDigit()
                        .foregroundStyle(m.testing ? Face.orange : muted).fixedSize()
                    if !hover { SummaryBar(mini: true).allowsHitTesting(false) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle()).onTapGesture(perform: open)
            if hover {
                if m.imported { ActionBar(compact: true).frame(width: 158) }
                Button(action: hide) { Pixel(.close).frame(width: 22, height: 34) }
                    .accessibilityLabel("收起到菜单栏").hoverHelp("收起到菜单栏", "隐藏快览小窗，后台任务继续运行。")
            }
            Button(action: open) {
                Image(systemName: "arrow.down.right.and.arrow.up.left")
                    .font(.system(size: 14, weight: .bold)).foregroundStyle(.black)
                    .frame(width: 36, height: 36).background(Face.orange, in: Dial.key)
            }.keyboardShortcut("1").accessibilityLabel("展开账号面板")
                .hoverHelp("展开账号面板", "返回完整面板，查看账号列表与检测详情。也可按 ⌘1。")
        }
        .padding(.horizontal, 12).frame(width: hover ? 422 : 336, height: 68)
        .background(FacePlate()).clipShape(Cut())
        .onHover { value in
            withAnimation(m.panelMotion ? Dial.settle : nil) { hover = value }
        }
    }
}

struct FingerprintBarcode {
    static func bins(_ values:[Double], count:Int) -> [Double] {
        guard count > 0 else { return [] }
        var out = Array(repeating:0.0,count:count)
        for i in values.indices { out[i*count/values.count] += values[i] }
        return out
    }
}

struct FingerprintBarcodeView: View {
    @Environment(\.ribbonInk) private var ribbonInk
    let values:[Double]
    var tint:Color = .white
    var rise = 1.0
    var body: some View {
        Canvas { ctx,size in
            let bins = FingerprintBarcode.bins(values,count:min(355,max(1,Int(size.width/1.6))))
            // Normalize bin density so a wider bin does not create a false peak.
            let density = bins.indices.map { i in
                let start = (i*values.count + bins.count-1)/bins.count
                let end = ((i+1)*values.count + bins.count-1)/bins.count
                return bins[i]/Double(max(1,end-start))
            }
            let floor = (density.min() ?? 0)*0.98
            let peak = max(0.000001,(density.max() ?? 0)-floor)
            let step = size.width/Double(bins.count)
            if size.height >= 32 {
                var rows = Path()
                for y in stride(from: 0.0, to: size.height, by: 4) {
                    rows.addRect(CGRect(x: 0, y: y, width: size.width, height: 3))
                }
                ctx.clip(to: rows)
            }
            for (i,value) in density.enumerated() where value > 0 {
                let f = (value-floor)/peak
                let progress = min(1, max(0, rise*1.65 - 0.65*Double(i)/Double(bins.count)))
                let spring = progress == 1 ? 1 : 1 - exp(-5*progress)*cos(progress*8)
                let h = min(size.height, size.height*(0.14+0.86*f)*spring)
                let bar = CGRect(x:Double(i)*step,y:(size.height-h)/2,width:step*0.71,height:h)
                ctx.fill(Path(bar),with:.color((ribbonInk ?? tint).opacity(0.18+0.82*f)))
            }
        }
    }
}

private struct Spectrum: View {
    @EnvironmentObject var m: Model
    @State private var current: [Double] = []
    @State private var rise = 1.0
    let label:String
    let values:[Double]
    let tint:Color
    init(_ label:String,_ values:[Double],tint:Color = .white) {
        self.label = label; self.values = values; self.tint = tint
    }
    var body: some View {
        VStack(alignment:.leading,spacing:3) {
            Text(label).font(.system(size:10,weight:.medium,design:.monospaced)).foregroundStyle(tint)
            let motion = m.matrixMotion && !Theme.reduceMotion
            FingerprintBarcodeView(values: motion && !current.isEmpty ? current : values, tint: tint, rise: motion ? rise : 1)
                .frame(height:28)
                .task(id: motion ? values : []) {
                    guard motion, !values.isEmpty else { rise = 1; current = values; return }
                    let from = current
                    let morph = label.hasPrefix("REF") && from.count == values.count
                    let bounce = label.hasPrefix("OBS") && !label.contains("HUMAN")
                    guard morph || bounce else { current = values; rise = 1; return }
                    let start = ProcessInfo.processInfo.systemUptime
                    while !Task.isCancelled {
                        let t = min(1, (ProcessInfo.processInfo.systemUptime-start)/(bounce ? 0.38 : 0.26))
                        let f = t*t*(3-2*t)
                        if morph { current = zip(from,values).map { $0 + ($1-$0)*f } }
                        if bounce { rise = t; current = values }
                        if t >= 1 { return }
                        try? await Task.sleep(for: .milliseconds(16))
                    }
                }
        }
    }
}

private struct Lab: View {
    @Environment(\.ribbonInk) private var ribbonInk
    @EnvironmentObject var m: Model
    @State private var query = ""
    @State private var selection = "gpt-6.3-astra"
    @State private var rival = ""
    @FocusState private var inputFocused: Bool
    @State private var beat = Date.distantPast
    @State private var reel: String?
    var body: some View {
        VStack(spacing:10) {
            HStack {
                MatrixText(word: "LAB", pitch: 4).foregroundStyle(ribbonInk ?? orange)
                Text("实验室").font(.headline)
                Spacer()
                ForEach(1...4, id: \.self) { n in
                    Button(["指纹图鉴","数字实验","今日签","调酒台"][n-1]) { m.lab = n }
                        .font(.system(size: 12)).foregroundStyle(m.lab == n ? (ribbonInk ?? Face.orange) : Face.dim)
                        .padding(.horizontal, 4)
                }
                Button { m.lab = 0 } label: { Pixel(.close).padding(8).background(Dial.raised,in:Dial.key) }
                    .accessibilityLabel("关闭实验室")
            }.padding(.horizontal, 16).padding(.vertical, 12).tile(0)
            VStack(alignment:.leading,spacing:12) {
                if let bank = m.scorer {
                    switch m.lab {
                    case 1: museum(bank)
                    case 2: human(bank)
                    case 3: Fortune(bank: bank)
                    default:
                        ScrollView {
                            VStack(alignment: .leading, spacing: 8) { MixingDesk(bank: bank) }
                                .padding(.vertical, 2)
                        }
                    }
                } else {
                    Text(m.dotError ?? "正在加载指纹库…")
                    Button("重试") { m.prepareDot() }
                }
            }.onChange(of:inputFocused) { if inputFocused { NSApp.activate() } }.font(.system(size:12)).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading).padding(18).tile(1)
        }
    }

    @ViewBuilder func museum(_ bank:DotScorer) -> some View {
        let ids = bank.profiles.keys.sorted().filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }
        HStack {
            TextField("搜索 \(bank.profiles.count) 个模型",text:$query).textFieldStyle(.plain).focused($inputFocused)
            MatrixText(word: String(format:"%02d/%02d",ids.count,bank.profiles.count), pitch: 1.7).foregroundStyle(ribbonInk ?? orange)
        }.padding(10).background(Dial.raised,in:Dial.key)
        ScrollView {
            LazyVStack(spacing:2) {
                ForEach(ids,id:\.self) { id in
                    Button { selection = id; rival = ""; feedback() } label: {
                        HStack {
                            Text(id).lineLimit(1)
                            Spacer()
                            FingerprintBarcodeView(values:bank.profiles[id]!,tint:id == selection ? orange : muted).frame(width:64,height:18)
                        }.padding(6).background(id == selection ? orange.opacity(0.14) : Dial.raised,in:Cut())
                    }
                }
            }
        }.frame(minHeight:85)
        if let p = bank.profiles[selection] {
            Divider()
            Spectrum("01   /   " + selection,p,tint:orange)
            let near = bank.relatives(selection)
            if let other = rival.isEmpty ? near.first?.0 : rival, let q = bank.profiles[other] {
                Spectrum("PK   /   " + other,q)
                HStack {
                    Button("▶ 播放声纹") { Sonar.shared.audition([p]) }
                    Button("▶ PK 声纹") { Sonar.shared.audition([q]) }
                    Button("双轨混音") { Sonar.shared.audition([p,q]) }
                    Spacer()
                    Text("峰值前五 · 五声音阶").foregroundStyle(Face.dim)
                }.buttonStyle(FaceButton())
            }
            HStack {
                Text("幸运数字").foregroundStyle(muted)
                Text(DotScorer.favorites(p).map(String.init).joined(separator:"  ")).font(Dial.numeral(11)).foregroundStyle(ribbonInk ?? orange)
                Spacer()
                Text("最冷 \((p.indices.min { p[$0] < p[$1] } ?? 0)+1)")
            }
            Text("撞脸雷达   /   COSINE     ·     点击切换 PK").font(.caption).foregroundStyle(muted)
            ForEach(near,id:\.0) { name,value in
                Button { rival = name; feedback() } label: {
                    HStack {
                        Text(name).lineLimit(1)
                        Spacer()
                        MatrixText(word: String(format:"%.4f",value), pitch: 1.6).foregroundStyle(ribbonInk ?? orange)
                        Image(systemName:"chevron.right")
                    }.padding(8).background(Dial.raised,in:Dial.key)
                }
            }
        }
    }

    @ViewBuilder func human(_ bank:DotScorer) -> some View {
        let sample = HumanSample(m.human,bank:bank)
        HStack {
            Text("数字偏好对比").font(.headline)
            Spacer()
            MatrixText(word: "\(sample.numbers.count)/40", pitch: 2.2).foregroundStyle(ribbonInk ?? orange)
        }
        Text("直觉输入 20–40 个 1–355 整数，空格分隔。仅供娱乐。").font(.caption).foregroundStyle(muted)
        HStack(spacing:15) {
            Scope(input: sample.numbers.last ?? 0, channels:sample.numbers.isEmpty ? 0 : 1 + sample.numbers.count/14,pulse:beat).frame(height:72)
            Button {
                m.human += " " + String(Int.random(in:1...355))
                feedback()
            } label: {
                MatrixMark(icon: .pulse, pitch: 5).foregroundStyle(graphite)
                    .frame(width: 72, height: 72).background(orange, in: Cut())
            }.disabled(sample.numbers.count >= 40).help("随机脉冲 · 加一个数字")
        }
        HStack {
            TextField("数字序列",text:$m.human).textFieldStyle(.plain).focused($inputFocused).padding(10).background(Dial.raised,in:Dial.key)
                .onChange(of:m.human) { beat = Date() }
            Button("清空") { m.human = "" }.foregroundStyle(muted)
        }
        Spectrum("OBS   /   HUMAN",sample.histogram,tint:orange)
        if let best = sample.top.first, let ref = bank.profiles[best.model] {
            Spectrum("REF   /   " + (reel == nil ? best.model : "…"),ref)
            HStack(spacing: 4) {
                if sample.invalid { Text("请检查数字范围和总数") }
                else if sample.ready {
                    Text("你的大脑最像")
                    if let reel {
                        ZStack(alignment: .leading) {
                            Text(verbatim: reel).id(reel)
                                .transition(.asymmetric(insertion: .move(edge: .bottom), removal: .move(edge: .top)))
                        }.frame(maxWidth: .infinity, alignment: .leading).frame(height: 18)
                            .clipped().animation(.linear(duration: 0.055), value: reel)
                    } else {
                        Text(verbatim: best.model).lineLimit(1)
                    }
                } else { Text("实时预览 · 再输入 \(20-sample.numbers.count) 个") }
            }.frame(height: 18).fontWeight(.bold).foregroundStyle(ribbonInk ?? orange)
            ForEach(sample.lines,id:\.self) { line in Text(line).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).opacity(reel == nil ? 1 : 0) }
        } else { Text("点击橙色脉冲键，或输入你的第一个数字。").foregroundStyle(muted) }
        Spacer(minLength:0)
        HStack {
            Button("复制结论") { m.copy((["数字实验 · 仅供娱乐"] + sample.lines).joined(separator:"\n")) }
            Spacer()
            Button("复制结果图片") { m.exportCard() }.foregroundStyle(graphite).padding(12).background(orange,in:Dial.key)
        }.disabled(!sample.ready || reel != nil).opacity(sample.ready ? 1 : 0.4)
        .task(id: sample.ready && m.matrixMotion && !Theme.reduceMotion) {
            guard sample.ready && m.matrixMotion && !Theme.reduceMotion else { reel = nil; return }
            let candidates = bank.profiles.keys.sorted()
            let start = ContinuousClock.now
            for step in 1...10 {
                guard !Task.isCancelled else { return }
                reel = candidates.randomElement()
                try? await Task.sleep(until: start.advanced(by: .milliseconds(60 * step)), clock: .continuous)
            }
            if !Task.isCancelled { reel = nil; Sonar.shared.play([620], duration: 0.025) }
        }
    }
}

struct TicketRow {
    let name, status, model: String
}

struct ReportCard: View {
    var ticketRows: [TicketRow]? = nil
    let title:String
    let lines:[String]
    let values:[Double]
    let stamp:String
    var ink:Color { stamp == "VERIFIED" ? green : stamp == "MISMATCH" ? red : amber }
    var body: some View {
        VStack(alignment:.leading,spacing:22) {
            HStack {
                MatrixMark(icon: .star, pitch: 4)
                MatrixText(word: "ASTRACUE", pitch: 3.8)
                Spacer()
                MatrixText(word: "LAB", pitch: 2.8)
            }.foregroundStyle(orange)
            Divider().overlay(muted)
            Text(title).font(.system(size:28,weight:.bold))
            FingerprintBarcodeView(values:values,tint:orange).frame(height:100)
                .padding(12).dashboardCard()
            ForEach(lines.indices,id:\.self) { i in
                HStack(alignment: .firstTextBaseline) {
                    MatrixText(word: String(format:"%02d", i+1), pitch: 2).foregroundStyle(muted)
                    Text(lines[i]).font(.system(size:17,weight:.medium,design:.monospaced)).lineSpacing(4)
                }
            }
            Divider().overlay(muted)
            HStack {
                Text(Date.now.formatted(date:.numeric,time:.standard)).monospacedDigit().foregroundStyle(muted)
                Spacer()
                MatrixText(word: stamp, pitch: 2.8).padding(12).background(ink.opacity(0.12), in: Cut()).foregroundStyle(ink)
            }
        }.padding(44).frame(width:720,alignment:.leading).foregroundStyle(.white).background(FacePlate())
    }
    @MainActor func png() -> Data? {
        let renderer = ImageRenderer(content:self)
        renderer.scale = 2
        guard let image = renderer.cgImage else { return nil }
        return NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:])
    }
}

extension Model {
    func reportCard(round: Bool = false, anonymous: Bool = false, accountID: String? = nil) -> ReportCard? {
        guard let scorer else { return nil }
        if lab == 2 {
            let s = HumanSample(human,bank:scorer)
            guard s.ready else { return nil }
            return ReportCard(title:"数字实验 · 仅供娱乐",lines:s.lines,values:s.histogram,stamp:"HUMAN")
        }
        let finished = reportRows(round: round).filter { accountID == nil || $0.id == accountID }
        let kinds = showDot ? dotResults.map(\.statusKind) : finished.compactMap { lastResult($0.id)?.kind }
        guard !kinds.isEmpty else { return nil }
        let stamp = kinds.contains("mismatch") ? "MISMATCH" : kinds.allSatisfy { $0 == "match" } ? "VERIFIED" : "REVIEW"
        if showDot {
            let rows = dotResults.enumerated().map { i,r in
                TicketRow(name: anonymous || masked ? "样本 \(i+1)" : r.id, status: r.label, model: r.topCandidates.first?.model ?? "—")
            }
            let lines = rows.map { $0.name + " · " + $0.status + " / " + $0.model }
            return ReportCard(ticketRows:rows,title:gptOnly ? "Dot   /   GPT" : "Dot   /   全库",lines:lines,values:dotResults.first { !$0.observed.isEmpty }?.observed ?? [],stamp:stamp)
        }
        let rows = finished.map { a in
            let result = lastResult(a.id)
            let status = result?.kind == "match" ? "匹配" : result?.kind == "mismatch" ? "不匹配" : "待确认"
            return TicketRow(name: anonymous ? alias(a.id) : displayName(for:a), status:status, model:result?.prediction ?? "—")
        }
        let lines = rows.map { $0.name + "\n" + $0.status + "  /  " + $0.model }
        return ReportCard(ticketRows:rows,title:target,lines:[(accountID != nil ? "单账号 · " : round ? "本轮 · " : "最近 · ") + totals(finished)]+lines,values:scorer.profiles[target] ?? [],stamp:stamp)
    }
    func exportCard(round: Bool = false) {
        guard let card = reportCard(round: round) else { return }
        copyImage(card)
    }
    func exportTicket(round: Bool = false) {
        guard let card = reportCard(round: round, anonymous: true) else { return }
        copyImage(Ticket(card))
    }
    func copyImage<V: View>(_ content: V) {
        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        guard let image = renderer.cgImage,
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return }
        let board = NSPasteboard.general
        board.clearContents()
        if board.setData(data,forType:.png) { flash(\.imageCopied) }
    }
}
