import SwiftUI
import AppKit

final class CuePanel: NSPanel {
    var dismiss: (() -> Void)?
    override var canBecomeKey: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        if [.leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel].contains(event.type) { HoverHelp.shared.dismiss() }
        if event.type == .leftMouseDown {
            Sonar.shared.play([420], duration: 0.022)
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
private let graphite = Dial.graphite(.dark)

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
        background(graphite, in: RoundedRectangle(cornerRadius: Theme.panelCorner, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.panelCorner, style: .continuous)
                    .strokeBorder(.white.opacity(0.065), lineWidth: 1)
                    .allowsHitTesting(false)
            )
            .modifier(DialRevealModifier(order: index))
    }
}

struct Controls: View {
    @EnvironmentObject var m: Model
    @Namespace private var selection
    var hide: () -> Void
    func tool(_ icon: String, _ help: String, _ detail: String, lit: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 12, weight: .medium))
                .foregroundStyle(lit ? orange : .white.opacity(0.9))
                .frame(width: 26, height: 30)
                .background(lit ? orange.opacity(0.16) : Dial.raised, in: Dial.key)
                .overlay(Dial.key.strokeBorder(lit ? orange.opacity(0.35) : .white.opacity(0.06), lineWidth: 0.75))
        }.accessibilityLabel(help).hoverHelp(help, detail)
    }
    var body: some View {
        HStack(spacing: 5) {
            MatrixMark(icon: .star, pitch: 2.5).foregroundStyle(orange)
                .accessibilityHidden(true)
            Text("AstraCue").font(Dial.numeral(14)).padding(.trailing, 10)
            HStack(spacing: 0) {
                ForEach(Model.Page.allCases, id: \.self) { page in
                    let active = m.page == page
                    Button { m.navigate(page) } label: {
                        Text(page.rawValue).font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(active ? orange : muted)
                            .padding(.horizontal, 9).frame(height: 28)
                            .background {
                                if active {
                                    Dial.key.fill(orange.opacity(0.19)).matchedGeometryEffect(id: "page", in: selection)
                                }
                            }.contentShape(Dial.key)
                    }.accessibilityAddTraits(active ? .isSelected : [])
                    .hoverHelp(page.rawValue, page == .accounts ? "选择账号和模型，运行指纹检测。" :
                        page == .timeline ? (m.storageWarning ?? "查看检测历史、收藏和备注。") : "复制题目并在本机分析子代理回复。")
                }
            }.padding(2).background(.black.opacity(0.38), in: Dial.key)
                .animation(Dial.snap, value: m.page)
            Spacer(minLength: 0)
            tool(m.masked ? "eye.slash" : "eye", m.masked ? "显示账号" : "隐藏账号", "用固定代号替代账号名称，隐藏 ID 尾号和备注。", lit: m.masked) { m.masked.toggle() }
            tool(m.matrixMotion ? "waveform" : "pause", "点阵动效", "切换模型点亮、指纹扫描和检测反馈。跟随系统减少动态效果设置。", lit: m.matrixMotion && !Theme.reduceMotion) { m.matrixMotion.toggle() }
            tool("ellipsis", "更多", "简报、网关观测、自动预热、快览和提示音。", lit: m.orbitOn) { m.toolsMenu?() }
            tool(m.pinned ? "pin.fill" : "pin", m.pinned ? "取消固定" : "固定面板", m.pinned ? "取消后，点击其他应用会自动收起面板。" : "固定后，点击其他应用也会保留这个小窗。", lit: m.pinned) { m.pinned.toggle() }
            tool("xmark", "收起到菜单栏", "只隐藏小窗，正在进行的检测和已开启的预热会继续运行。", hide)
        }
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

private struct TargetMenu: View {
    @EnvironmentObject var m: Model
    var body: some View {
        let models = m.models
        let titles = models.map { model in
            "\(model) · \(m.accounts.filter { $0.models.contains(model) }.count)"
        }
        MenuFace(title: models.isEmpty ? (m.imported ? "无可用模型" : "请先导入账号") : m.target)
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
    private static let glyphs: [Character: [Int]] = [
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
    let motion: Bool
    let target: String
    @State private var lit = 0

    static func title(for target: String) -> String {
        let name = target.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        // Strip only a versioned GPT prefix. Keep the version when there is no codename.
        let suffix = name.replacingOccurrences(of: #"^GPT-[0-9]+(?:\.[0-9]+)*-"#,
                                              with: "", options: .regularExpression)
        return suffix.isEmpty ? name : suffix
    }

    var body: some View {
        let word = Self.title(for: target)
        let columns = max(1, word.count * 6 - 1)
        let pitch = min(7.4, 218 / CGFloat(columns))
        Group {
            if pitch >= 2.5 && MatrixText.supports(word) {
                MatrixText(word: word, pitch: pitch, lit: lit)
                    .task(id: target + String(motion)) {
                        guard motion && !Theme.reduceMotion else { lit = columns; return }
                        for step in 0...15 {
                            if Task.isCancelled { return }
                            lit = columns * step / 15
                            if step < 15 { try? await Task.sleep(for: .milliseconds(28)) }
                        }
                    }
            } else {
                Text(verbatim: word).font(.system(size: 28, weight: .bold, design: .monospaced))
                    .lineLimit(2).minimumScaleFactor(0.45).truncationMode(.middle)
            }
        }
        .foregroundStyle(orange).frame(width: 218, height: 52, alignment: .leading)
        .shadow(color: orange.opacity(0.24), radius: 4)
        .accessibilityLabel(target)
    }
}

private struct MatrixPrint: View {
    let scanning: Bool
    private static let ridges: Path = {
        var p = Path()
        for j in 0..<9 {
            let i = CGFloat(j), r = 10 + i*8.5, y = 99 - i*1.1, h = 13 + i*9
            p.move(to: CGPoint(x: 90-r, y: y+32-i*2))
            p.addQuadCurve(to: CGPoint(x: 100-r, y: y), control: CGPoint(x: 100-r, y: y+18))
            p.addCurve(to: CGPoint(x: 100+r, y: y), control1: CGPoint(x: 100-r, y: y-h*1.35),
                       control2: CGPoint(x: 100+r, y: y-h*1.35))
            p.addQuadCurve(to: CGPoint(x: 72+i*12, y: 166-abs(i-3)*5), control: CGPoint(x: 100+r, y: y+42))
        }
        p.move(to: CGPoint(x:100,y:93))
        p.addQuadCurve(to: CGPoint(x:66,y:151), control: CGPoint(x:100,y:134))
        return p.strokedPath(StrokeStyle(lineWidth: 3.9, lineCap: .round, dash: [0.1,5.45]))
    }()
    var body: some View {
        let animate = scanning && !Theme.reduceMotion
        TimelineView(.animation(minimumInterval: 1/30, paused: !animate)) { tick in
            Canvas { ctx, size in
                let phase = (1 + sin(tick.date.timeIntervalSinceReferenceDate * .pi / 1.2)) / 2
                ctx.scaleBy(x: size.width/200, y: size.height/185)
                ctx.drawLayer { layer in
                    layer.translateBy(x: 100, y: 94)
                    layer.rotate(by: .degrees(18))
                    layer.translateBy(x: -100, y: -94)
                    layer.fill(Self.ridges, with: .color(orange.opacity(animate ? 0.52 + phase*0.48 : 0.93)))
                }
                // Keep the registration marks still while the scan passes over the ridges.
                var corners = Path()
                for x in [6.0, 194.0] {
                    for y in [8.0, 177.0] {
                        corners.move(to: CGPoint(x: x, y: y + (y < 90 ? 12 : -12)))
                        corners.addLine(to: CGPoint(x: x, y: y))
                        corners.addLine(to: CGPoint(x: x + (x < 100 ? 12 : -12), y: y))
                    }
                }
                ctx.stroke(corners, with: .color(orange.opacity(animate ? 0.9 : 0.46)), lineWidth: 2)
                if animate {
                    let y = 12 + phase*161
                    ctx.fill(Path(CGRect(x: 0,y: y,width: 200,height: 2)),
                             with: .linearGradient(Gradient(colors: [.clear, .white, .clear]),
                                                   startPoint: .zero, endPoint: CGPoint(x:200,y:0)))
                }
            }
        }.frame(width: 159, height: 147).accessibilityHidden(true)
    }
}

private struct Summary: View {
    @EnvironmentObject var m: Model
    private func stat(_ tint: Color, _ title: String, _ kind: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            MatrixText(word: String(format: "%02d", m.count(kind)), pitch: 2.6)
                .foregroundStyle(tint)
            Text(title).font(.system(size: 11)).foregroundStyle(muted)
        }
    }
    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    TargetMenu()
                    MenuFace(title: "并发 \(m.concurrency)").overlay {
                        CuePopup(titles: (1...8).map { "\($0) 个账号并发" }, selected: m.concurrency - 1) {
                            m.concurrency = $0 + 1
                        }
                    }.disabled(m.busy).hoverHelp("账号并发数", "最多同时检测 \(m.concurrency) 个账号。每个账号仍依次完成三道题。")
                }
                MatrixWord(motion: m.matrixMotion, target: m.target)
                HStack(spacing: 17) {
                    stat(green, "匹配", "match")
                    Divider().frame(height: 32)
                    stat(red, "不匹配", "mismatch")
                    Divider().frame(height: 32)
                    stat(amber, "待确认", "unknown")
                }
            }
            Spacer(minLength: 0)
            MatrixPrint(scanning: m.testing && m.matrixMotion).padding(.trailing, 8)
        }
        .padding(.horizontal, 20).frame(maxWidth: .infinity).frame(height: 164)
        .background(MatrixGrid().background(Color(white: 0.05)))
        .clipShape(Dial.tray).tile(0)
    }
}

private struct ImportView: View {
    @EnvironmentObject var m: Model
    var body: some View {
        VStack(spacing: 11) {
            MatrixMark(icon: .add, pitch: 5)
                .foregroundStyle(orange).padding(.bottom, 6)
            Text(m.error == nil ? "添加 Codex 账号" : "未能导入账号").font(.system(size: 17, weight: .bold))
            Text(m.error ?? "只读取账号列表，导入后可自由勾选。").lineLimit(3).multilineTextAlignment(.center).foregroundStyle(muted).font(.system(size: 12))
            Button { m.refresh() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus").foregroundStyle(.white).frame(width: 24, height: 24).background(orange, in: Dial.key)
                    Text(m.busy ? "正在导入…" : m.error == nil ? "从 magpie 导入" : "重试导入").foregroundStyle(.black)
                }.font(.system(size: 12, weight: .semibold)).padding(5).padding(.trailing, 9).background(.white, in: Dial.key)
            }.padding(.top, 6)
        }.disabled(m.busy).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct MatrixQuota: View {
    let quota: PanelQuota?
    let date: Date
    let manual: Bool
    let first: Bool
    let last: Bool
    var body: some View {
        let end = quota?.next(at: date)
        let old = quota.map { $0.stale || date.timeIntervalSince($0.synced) > 600 } ?? false
        let estimate = old || quota?.estimated == true
        let remaining = quota?.remaining
        let color = remaining.map { $0 < 25 ? amber : green } ?? muted
        let tomorrow = end.map { !Calendar.current.isDate($0, inSameDayAs: date) } ?? false
        HStack(spacing: 10) {
            ZStack {
                if !manual && end != nil {
                    Rectangle().fill(orange.opacity(0.42)).frame(width: 1, height: first || last ? 32 : 64)
                        .offset(y: first ? 16 : last ? -16 : 0).opacity(first && last ? 0 : 1)
                }
                Circle().fill(end == nil ? muted.opacity(0.4) : manual ? muted : orange)
                    .frame(width: 7,height: 7).shadow(color: orange.opacity(end == nil ? 0 : 0.4), radius: 3)
            }.frame(width: 8, height: 60)
            VStack(alignment: .leading, spacing: 4) {
                Text(end.map { $0.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)) } ?? "—")
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundStyle(end == nil ? muted : estimate ? amber : Color(red: 1,green: 0.82,blue: 0.7))
                Text((tomorrow ? "明日 " : "") + (estimate && end != nil ? "5h 估算" : "5h 刷新"))
                    .font(.system(size: 10)).foregroundStyle(muted)
            }.frame(width: 68, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) {
                Text(remaining.map { $0.formatted(.number.precision(.fractionLength(0...1))) + "%" } ?? "—")
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                HStack(spacing: 2) {
                    ForEach(0..<10, id: \.self) { n in
                        Rectangle().fill(Double(n)*10 < (remaining ?? 0) ? color : Color.white.opacity(0.12))
                            .frame(width: 4,height: 4)
                    }
                }
                Text(old && remaining != nil ? "周余 · 旧" : "周剩余").foregroundStyle(muted).font(.system(size:10))
            }.frame(width: 62,alignment: .leading)
        }
        .help(quota.map { "Orbit · 上次同步 " + $0.synced.formatted(date: .abbreviated, time: .shortened) } ?? "暂无 Orbit 额度数据")
    }
}

struct MatrixTrail: View {
    let kinds: [String]
    var allModels = true
    var body: some View {
        Canvas { ctx, _ in
            for col in 0..<12 {
                let i = 11-col
                let kind = i < kinds.count ? kinds[i] : ""
                let color = kind.isEmpty ? Color.white.opacity(0.12) : Dial.resultColor(kind)
                for y in 0..<3 {
                    ctx.fill(Path(ellipseIn: CGRect(x: col*6,y: y*6,width: 3,height: 3)),
                             with: .color(color.opacity(1 - Double(i)*0.045)))
                }
            }
        }.frame(width: 70,height: 16)
        .help(allModels ? "最近 12 次检测，右侧最新，含全部模型" : "当前模型最近 12 次检测，右侧最新")
        .accessibilityLabel("最近检测，从新到旧")
        .accessibilityValue(kinds.prefix(12).map { $0 == "match" ? "匹配" : $0 == "mismatch" ? "不匹配" : "待确认" }.joined(separator: "，"))
    }
}

private struct RowCenters: PreferenceKey {
    static let defaultValue: [String: CGFloat] = [:]
    static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private struct AccountRow: View {
    @EnvironmentObject var m: Model
    let account: Account
    let date: Date
    let first, last: Bool
    @State private var over = false
    @State private var flash = false
    var result: Event? { m.results[account.id] }
    var picked: Bool { m.selected.contains(account.id) }
    var hasDetail: Bool { ["match", "mismatch", "unknown"].contains(result?.kind) }
    var expanded: Bool { m.expanded.contains(account.id) }
    var isActive: Bool { result?.kind == "progress" }
    var name: String { m.displayName(for: account) }
    var state: (String, Color, Bool) {
        if !m.supports(account) { return ("不支持", muted, false) }
        switch result?.kind {
        case "match": return ("匹配", green, true)
        case "mismatch": return ("不匹配", red, true)
        case "unknown": return ("待确认", amber, true)
        case "waiting": return ("等待重试", amber, true)
        case "progress": return ((result?.retried == true ? "重试 " : "") + "第 \(result?.question ?? 1)/3 题", orange, true)
        case "cancelled": return ("已停止", muted, true)
        case "queue": return ("排队中", muted, true)
        default: return (picked ? "待测" : "", muted, false)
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
        if result?.kind == "mismatch" { return red.opacity(0.045) }
        return .clear
    }
    var body: some View {
        VStack(spacing: 0) {
            row
            if let risk = m.orbitRisks[account.id] {
                Label("预热暂停 · " + risk, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(amber).lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal,12).padding(.bottom,7)
            }
            if result?.kind == "waiting", let deadline = result?.deadline {
                HStack {
                    Text("第 \(result?.question ?? 1) 题")
                    Text(deadline, style: .timer).monospacedDigit().fixedSize()
                    Text("后重试 · 保留进度，可能额外消耗额度")
                    Spacer()
                    Button("立即重试") { m.retryNow(account.id) }
                }.font(.caption).foregroundStyle(amber).padding(.horizontal, 12).padding(.bottom, 6)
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
                    .padding(10).background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
                    .padding(.bottom, 5)
            }
        }
    }

    private var row: some View {
        HStack(spacing: 0) {
            Button { m.toggle(account) } label: {
                Image(systemName: picked ? "checkmark.square.fill" : "square")
                    .font(.system(size: 17)).foregroundStyle(picked ? orange : muted)
                    .frame(width: 36, height: 50).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(m.busy || !m.supports(account)).accessibilityLabel("勾选账号")
            Button {
                withAnimation(Dial.snap) {
                    if hasDetail {
                        if expanded { m.expanded.remove(account.id) } else { m.expanded.insert(account.id) }
                    } else { m.toggle(account) }
                }
            } label: {
                HStack(spacing: 5) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            if m.favorites.contains(account.id) { Image(systemName: "star.fill").foregroundStyle(orange) }
                            if account.off {
                                Image(systemName: "pause.circle.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(amber.opacity(0.92))
                                    .help("magpie 已停用，仍可勾选测试").accessibilityLabel("已停用")
                            }
                            Text(verbatim: name).truncationMode(.middle).fontWeight(.medium)
                                .foregroundStyle(account.off ? .white.opacity(0.88) : .white)
                        }.font(.system(size: 13))
                        HStack(spacing: 4) {
                            Text(verbatim: subtitle)
                                .foregroundStyle(result?.kind == "mismatch" ? red.opacity(0.9) : muted)
                        }.font(.system(size: 11))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    MatrixQuota(quota: account.off ? nil : m.quotas[account.id], date: date,
                                manual: !m.manualIDs.isEmpty, first: first, last: last)
                    MatrixTrail(kinds: m.trails[account.id] ?? [])
                    HStack(spacing: 3) {
                        if !state.0.isEmpty {
                            Text(state.0)
                                .foregroundStyle(state.1)
                                .font(.system(size: 11, weight: .semibold))
                                .padding(.horizontal, state.2 ? 8 : 2)
                                .padding(.vertical, state.2 ? 3 : 0)
                                .background(state.2 ? state.1.opacity(0.13) : .clear, in: Dial.key)
                                .overlay(
                                    Dial.key
                                        .strokeBorder(state.2 ? state.1.opacity(0.24) : .clear, lineWidth: 0.75)
                                )
                                .fixedSize()
                            if hasDetail {
                                Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption2).foregroundStyle(muted)
                            }
                        }
                    }.frame(width: 76, alignment: .trailing)
                }
                .lineLimit(1)
                .padding(.trailing, 5)
                .frame(height: 62)
                .background(state.1.opacity(flash ? 0.16 : 0), in: RoundedRectangle(cornerRadius: 14))
                .background(rowTint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(isActive ? orange.opacity(0.32) : .clear, lineWidth: 0.8)
                )
                .contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(!hasDetail && (m.busy || !m.supports(account)))
        }
            .accessibilityValue(picked ? "已勾选" : "未勾选")
            .help(name + (account.off ? " · 已停用，勾选可单独测试" : "") + " · " + subtitle)
            .padding(.trailing, 46)
            .overlay(alignment: .trailing) {
                if let when = m.checkedAt[account.id], !over || m.busy || !m.supports(account) {
                    VStack(spacing: 4) {
                        Text(when, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
                            .font(.system(size: 11, design: .monospaced))
                        Text(Calendar.current.isDate(when, inSameDayAs: date) ? "上次检测" :
                             when.formatted(.dateTime.month(.twoDigits).day(.twoDigits)))
                            .font(.system(size: 10))
                    }.foregroundStyle(muted).frame(width: 45).help(when.formatted())
                }
            }
            .overlay(alignment: .trailing) {
                if !m.busy && m.supports(account) {
                    Button("单测") { m.testOnly(account) }
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(orange)
                        .padding(6).background(orange.opacity(0.14), in: Dial.key)
                        .opacity(over ? 1 : 0).offset(x: over || Theme.reduceMotion ? 0 : 4)
                        .allowsHitTesting(over).animation(Dial.snap,value: over)
                }
            }
            .contentShape(Rectangle())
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
                Button("复制账号名") { m.copy(account.label) }
                Button("复制账号 ID") { m.copy(account.id) }
                Button("复制该行结果") { m.copy(m.rowText(account)) }.disabled(result == nil)
            }
    }
}

private struct Accounts: View {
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
        return Image(systemName: "circle.grid.2x2.fill")
            .font(.system(size: 10)).foregroundStyle(muted)
            .frame(width: 18, height: 60).contentShape(Rectangle())
            .opacity(account.off || m.busy ? 0 : 0.8)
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
                .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? orange : muted)
                .padding(.horizontal, m.hasRecent ? 5 : 8)
                .padding(.vertical, 3)
                .background(active ? orange.opacity(0.14) : .clear, in: Dial.key)
                .overlay(Dial.key.strokeBorder(active ? orange.opacity(0.3) : .clear, lineWidth: 0.75))
        }
        .buttonStyle(.plain)
        .help(help ?? title)
    }
    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 4) {
                Text("已选 \(m.picked.count)/\(m.available.count)")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
                MenuFace(title: m.manualIDs.isEmpty ? "5h 刷新 ↑" : "手动排序").overlay {
                    CuePopup(titles: ["按 5h 刷新时间", "手动排序"], selected: m.manualIDs.isEmpty ? 0 : 1) { n in
                        let ids = m.displayAccounts(at: Date()).filter { !$0.off }.map(\.id)
                        withAnimation(Dial.settle) { m.setOrder(n == 0 ? [] : ids) }
                    }
                }.help("启用账号按下次刷新时间排列，拖动左侧手柄可固定顺序")
                if m.hasRecent {
                    chip("仅选异常", active: !m.anomalies.isEmpty && m.selected == m.anomalies) {
                        m.selected = m.anomalies
                    }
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
            }.lineLimit(1).minimumScaleFactor(0.8).padding(.horizontal, 10).padding(.vertical, 6)
                .disabled(m.busy)
            ScrollViewReader { proxy in
            ScrollView {
                TimelineView(.everyMinute) { tick in
                    let ordered = m.displayAccounts(at: tick.date)
                    let lastWindow = ordered.last { !$0.off && m.quotas[$0.id]?.next(at: tick.date) != nil }?.id
                    let target = dragging.flatMap { id in dragValue.flatMap { destination(id, drag: $0) } }
                    LazyVStack(spacing: 1) {
                        ForEach(ordered) { a in
                            HStack(alignment: .top, spacing: 0) {
                                handle(a, date: tick.date)
                                AccountRow(account: a, date: tick.date, first: a.id == ordered.first?.id, last: a.id == lastWindow)
                            }
                            .background {
                                if !a.off {
                                    GeometryReader { g in
                                        Color.clear.preference(key: RowCenters.self,
                                            value: [a.id: g.frame(in: .named("matrixList")).minY + 31])
                                    }
                                }
                            }
                            .background(dragging == a.id ? Color(white: 0.22) : .clear, in: RoundedRectangle(cornerRadius: 12))
                            .overlay(alignment: translation > 0 ? .bottom : .top) {
                                if target == a.id && dragging != a.id { Rectangle().fill(orange).frame(height: 2) }
                            }
                            .offset(y: dragging == a.id ? translation : 0)
                            .zIndex(dragging == a.id ? 1 : 0).id(a.id)
                            if a.id != ordered.last?.id { Divider().padding(.leading, 38).opacity(0.38) }
                        }
                    }.coordinateSpace(name: "matrixList")
                    .onPreferenceChange(RowCenters.self) { centers = $0 }
                }
            }.onChange(of: m.locate) { _, id in
                if let id { withAnimation(Dial.settle) { proxy.scrollTo(id,anchor: .top) }; m.locate = nil }
            }
            }
        }.padding(10)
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
                            Image(systemName: "arrow.clockwise").font(.system(size: 15, weight: .medium))
                        }
                    }
                    .frame(width: compact ? 38 : 44, height: compact ? 38 : 44)
                    .background(Dial.raised, in: Dial.key)
                    .overlay(Dial.key.strokeBorder(.white.opacity(0.08), lineWidth: 0.75))
                }.hoverHelp("刷新账号", "重新读取 Magpie 的账号、开关和模型列表，不发送检测题。").disabled(m.busy)
                if !compact && !m.testing {
                    Button { m.smart.toggle() } label: {
                        Text(m.smart ? "智能" : "手动").font(.callout.bold())
                            .foregroundStyle(m.smart ? orange : muted).frame(width: 44, height: 44)
                            .background(Dial.raised, in: Dial.key)
                    }.disabled(m.busy).hoverHelp("切换检测范围", "手动模式按勾选发送。智能跳过停用、6 小时内手动匹配和 5 分钟内过载的账号。预计次数不含重试。")
                }
                SwiftUI.TimelineView(.periodic(from: .now, by: 10)) { tick in
                    let count = m.plan(at: tick.date).count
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
                                Image(systemName: m.testing ? "stop.fill" : "play.fill").font(.system(size: 11.5))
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
                        .overlay(Dial.key.strokeBorder(m.testing ? orange.opacity(0.32) : .white.opacity(0.14), lineWidth: 0.75))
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

private struct DotView: View {
    @FocusState private var editing: Bool
    @EnvironmentObject var m: Model
    var body: some View {
        VStack(spacing: Dial.gap) {
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 6) {
                    MatrixMark(icon: .bot).foregroundStyle(orange)
                    MatrixText(word: "DOT", pitch: 2.5).foregroundStyle(orange)
                    Text("子代理测试").fontWeight(.semibold)
                    Spacer()
                    Rail(left: "2 题初筛", right: "3 题正式", second: Binding(get: { m.dotQuestions == 3 }, set: { m.dotQuestions = $0 ? 3 : 2 }))
                }.font(.system(size: 12))
                HStack(spacing: 6) {
                    ForEach(DotPreset.allCases) { p in
                        let active = m.dotPreset == p
                        Button { m.dotPreset = p } label: {
                            Text(p.rawValue)
                                .font(.system(size: 11, weight: active ? .semibold : .medium))
                                .foregroundStyle(active ? orange : muted)
                                .padding(.horizontal, 9).padding(.vertical, 5)
                                .background(active ? orange.opacity(0.15) : Dial.raised, in: Dial.key)
                                .overlay(Dial.key.strokeBorder(active ? orange.opacity(0.35) : .white.opacity(0.06), lineWidth: 0.75))
                        }.buttonStyle(.plain)
                    }
                    Spacer()
                    Button { m.copyDotPrompt() } label: {
                        HStack(spacing: 4) {
                            Image(systemName: m.dotPromptCopied ? "checkmark" : "doc.on.doc")
                            Text(m.dotPromptCopied ? "已复制" : "复制题")
                        }
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(m.dotPromptCopied ? green : graphite)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(m.dotPromptCopied ? green.opacity(0.16) : orange, in: Dial.key)
                    }
                }
            }.padding(.horizontal, 16).padding(.vertical, 10).tile(0)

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
                        .frame(height: 110)
                        .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.08), lineWidth: 0.75))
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
                    Spacer(minLength: 0)
                }
            }.padding(15).frame(maxWidth: .infinity, maxHeight: .infinity).tile(2)

            HStack(spacing: 8) {
                Button { m.pasteAndParseDot() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "doc.on.clipboard")
                        Text(m.dotInput.isEmpty ? "粘贴并解析" : "解析当前内容").font(.system(size: 13.5, weight: .bold))
                    }
                    .frame(maxWidth: .infinity).frame(height: 44)
                    .foregroundStyle(graphite).background(Dial.accent, in: Dial.key)
                }
                if !m.dotResults.isEmpty {
                    Button { m.exportCard() } label: { Image(systemName:"photo").frame(width:44,height:44).background(Dial.raised,in:Dial.key) }.help("复制结果图片")
                    Button { m.copyDotReport() } label: {
                        Image(systemName: m.dotReportCopied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(m.dotReportCopied ? green : .white)
                            .frame(width: 44, height: 44)
                            .background(m.dotReportCopied ? green.opacity(0.16) : Dial.raised, in: Dial.key)
                            .overlay(Dial.key.strokeBorder(.white.opacity(0.08), lineWidth: 0.75))
                    }.help("复制解析报告")
                }
            }
            .padding(7)
            .frame(maxWidth: .infinity).frame(height: 58)
            .background(graphite.opacity(0.84), in: Dial.tray)
            .buttonStyle(.plain).clipShape(Dial.tray)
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
                                GeometryReader { g in Capsule().fill(c.model == selected?.model ? orange : muted).frame(width:g.size.width * exp(-20*c.delta)) }.frame(height:3)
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
            .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 13))
            .contentShape(Rectangle())
        .buttonStyle(.plain)
    }
}

struct PanelContent: View {
    @EnvironmentObject var m: Model
    var compact: Bool
    var switchMode: () -> Void
    var hide: () -> Void
    @ViewBuilder
    private var statusBanner: some View {
        HStack(spacing: 7) {
            if let error = m.error {
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(amber)
                Text(error).help(error).foregroundStyle(amber.opacity(0.95)).lineLimit(1)
            } else if m.testing, m.count("waiting") > 0 {
                Text("\(m.count("waiting")) 个账号等待重试 · \(m.count("progress")) 个运行中").foregroundStyle(amber)
            } else if m.testing, let active = m.activeAccount {
                Circle().fill(orange).frame(width: 7, height: 7)
                let name = m.displayName(for: active)
                let short = m.masked ? name : String(name.prefix { $0 != "@" && $0 != "." }.prefix(10))
                Text("并发中 · \(m.count("progress")) 个账号运行中 · \(short)" + (m.count("progress") > 1 ? " 等" : ""))
                    .minimumScaleFactor(0.8).help(name)
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                Text("第 \(m.results[active.id]?.question ?? 1)/3 题")
                    .foregroundStyle(orange).fontWeight(.semibold).fixedSize()
            } else if m.imported && m.pickedOff > 0 {
                Image(systemName: "pause.circle.fill").foregroundStyle(amber.opacity(0.92))
                Text("复测提醒").foregroundStyle(.white.opacity(0.9))
                Spacer()
                Text("已选 \(m.pickedOff) 个停用账号")
                    .foregroundStyle(orange).fontWeight(.semibold)
            } else if m.imported {
                MatrixMark(icon: .pulse).foregroundStyle(orange)
                Text(m.batch.isEmpty ? "勾选账号后开始检测" : "本轮已测 \(m.completed) 个账号").foregroundStyle(muted)
                Spacer()
                if m.completed > 0 {
                    Text("匹配 \(m.count("match"))/\(m.completed)")
                        .foregroundStyle(green).fontWeight(.medium)
                }
            } else {
                MatrixMark(icon: .pulse).foregroundStyle(orange)
                Text("每个账号 3 道题  ·  账号间并发").foregroundStyle(.white.opacity(0.88))
            }
        }
        .font(.system(size: 12))
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, minHeight: 40)
    }

    @ViewBuilder private var page: some View {
        switch m.page {
        case .timeline:
            AccountTimelineView().tile(0)
        case .dot:
            DotView()
        case .accounts:
            VStack(spacing: Dial.gap) {
                Summary()
                HStack(spacing: 0) {
                    statusBanner
                    if !m.batch.isEmpty { SummaryBar().frame(maxWidth: 110) }
                    if m.hasResults {
                        Button { m.copySummary() } label: {
                            Image(systemName: m.copied ? "checkmark" : "doc.on.doc").frame(width: 32, height: 36)
                        }.hoverHelp("复制已测结果", "复制当前模型的已测账号及检测详情。")
                        Button { m.exportCard() } label: {
                            Image(systemName: "photo").frame(width: 32, height: 36)
                        }.hoverHelp("复制结果图片", "生成当前模型的检测结果图片并复制。").padding(.trailing, 8)
                    }
                }.tile(1)
                Group {
                    if m.imported { Accounts() } else { ImportView() }
                }.tile(2)
                ActionBar().modifier(DialRevealModifier(order: 3))
            }
        }
    }
    var body: some View {
        Group {
            if compact {
                Mini(open: switchMode,hide: hide)
            } else {
                VStack(spacing: Dial.gap) {
                    if m.lab != 0 {
                        Lab()
                    } else {
                        Controls(hide: hide).padding(.horizontal, 12).frame(height: 42).tile(0)
                        page.transition(.opacity)
                    }
                }
                .animation(Dial.page, value: m.page)
                .animation(Dial.page, value: m.lab)
                .padding(Dial.shellInset).background(DialShell())
                .clipShape(RoundedRectangle(cornerRadius: Dial.shellRadius, style: .continuous))
            }
        }.onAppear { m.prepareDot() }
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
            Image(systemName:"chevron.down").font(.caption2).foregroundStyle(orange)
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
    let channels: Int
    let pulse: Date
    var body: some View {
        TimelineView(.animation(minimumInterval:1/24,paused:Theme.reduceMotion || channels == 0)) { tick in
            Canvas { ctx,size in
                let w = size.width, h = size.height
                let t = Theme.reduceMotion ? 0 : tick.date.timeIntervalSinceReferenceDate
                let kick = max(0,1-tick.date.timeIntervalSince(pulse)*2)
                for x in stride(from:4.0,to:w,by:8) {
                    for y in stride(from:4.0,to:h,by:8) {
                        ctx.fill(Path(CGRect(x:x,y:y,width:1,height:1)),with:.color(.white.opacity(0.19)))
                    }
                }
                let n = max(1,channels)
                let lane = h / Double(n)
                for i in 0..<n {
                    var trace = Path()
                    for x in 0...Int(w) {
                        let phase = Double(x)*0.19 + Double(i)*4 - t*5
                        let a = channels == 0 ? 0.8 : lane*(0.22 + kick*0.12)
                        let y = lane*(Double(i)+0.5) + a*sin(phase)*(0.7+0.3*sin(phase*2.3))
                        let p = CGPoint(x:Double(x),y:y)
                        if x == 0 { trace.move(to:p) } else { trace.addLine(to:p) }
                    }
                    ctx.stroke(trace,with:.color(orange.opacity(channels == 0 ? 0.55+0.18*sin(t*2) : 1)),lineWidth:1.2)
                }
                let light = Theme.reduceMotion ? 1.0 : 0.68 + 0.3*sin(t*2)
                ctx.fill(Path(ellipseIn:CGRect(x:w-7,y:4,width:3,height:3)),with:.color(orange.opacity(light)))
            }
        }.background(.black.opacity(0.44),in:RoundedRectangle(cornerRadius:8)).clipped()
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
                        TimelineView(.animation(minimumInterval:0.08,paused:Theme.reduceMotion || kind != "progress")) { tick in
                            RoundedRectangle(cornerRadius:2).fill(state.1)
                                .opacity(kind == "progress" && !Theme.reduceMotion ? 0.7 + 0.3*sin(tick.date.timeIntervalSinceReferenceDate*5) : 1)
                                .frame(width:mini ? 6 : 10,height:mini ? 6 : 10)
                        }
                    }.buttonStyle(.plain).help(m.displayName(for:a)+" · "+state.0)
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
        HStack {
            Scope(channels:m.count("progress"),pulse:m.pulse).frame(width:46,height:30)
            VStack(alignment:.leading) {
                Text(m.error ?? (m.testing ? "运行中 · \(m.count("progress"))" : m.target)).lineLimit(1)
                HStack(spacing:4) {
                    Circle().fill(orange).frame(width:5,height:5)
                    SummaryBar(mini:true).allowsHitTesting(false)
                    if !hover && !m.batch.isEmpty {
                        Text("\(m.completed)/\(m.batch.count)").monospacedDigit().foregroundStyle(muted)
                    }
                }
            }.font(.caption).contentShape(Rectangle()).onTapGesture(perform:open)
            if hover {
                if m.imported { ActionBar(compact:true).frame(width:158) }
                Button(action:hide) { Image(systemName:"xmark") }.hoverHelp("收起到菜单栏", "隐藏快览小窗，后台任务继续运行。")
            }
            Button(action:open) { Image(systemName:"arrow.down.right.and.arrow.up.left").padding(8).background(Dial.raised,in:Dial.key) }.keyboardShortcut("1").hoverHelp("展开账号面板", "返回完整面板，查看账号列表与检测详情。也可按 ⌘1。")
        }.padding(.horizontal,18).frame(width:hover ? 422 : 300,height:66)
        .background(graphite,in:Dial.tray).onHover { value in withAnimation(Dial.settle) { hover = value } }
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
    let values:[Double]
    var tint:Color = .white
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
                let h = size.height*(0.14+0.86*f)
                let bar = CGRect(x:Double(i)*step,y:(size.height-h)/2,width:step*0.71,height:h)
                ctx.fill(Path(bar),with:.color(tint.opacity(0.18+0.82*f)))
            }
        }.id(values).transition(.opacity).animation(Dial.settle,value:values)
    }
}

private struct Spectrum: View {
    let label:String
    let values:[Double]
    let tint:Color
    init(_ label:String,_ values:[Double],tint:Color = .white) {
        self.label = label; self.values = values; self.tint = tint
    }
    var body: some View {
        VStack(alignment:.leading,spacing:3) {
            Text(label).font(.system(size:10,weight:.medium,design:.monospaced)).foregroundStyle(tint)
            FingerprintBarcodeView(values:values,tint:tint).frame(height:28)
        }
    }
}

private struct Lab: View {
    @EnvironmentObject var m: Model
    @State private var query = ""
    @State private var selection = "gpt-6.3-astra"
    @State private var rival = ""
    @FocusState private var inputFocused: Bool
    @State private var beat = Date.distantPast
    var body: some View {
        VStack(spacing:10) {
            HStack {
                MatrixMark(icon: .star, pitch: 2.5).foregroundStyle(orange)
                Text("实验室").font(.headline).fixedSize()
                Spacer()
                Rail(left:"指纹图鉴",right:"数字实验",second:Binding(get:{m.lab == 2},set:{m.lab = $0 ? 2 : 1}))
                Button { m.lab = 0 } label: { Image(systemName:"xmark").padding(8).background(Dial.raised,in:Dial.key) }
            }.padding(16).tile(0)
            VStack(alignment:.leading,spacing:12) {
                if let bank = m.scorer {
                    if m.lab == 1 { museum(bank) } else { human(bank) }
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
            Text(String(format:"%02d / %02d",ids.count,bank.profiles.count)).font(Dial.numeral(10)).foregroundStyle(orange)
        }.padding(10).background(Dial.raised,in:Dial.key)
        ScrollView {
            LazyVStack(spacing:2) {
                ForEach(ids,id:\.self) { id in
                    Button { selection = id; rival = ""; feedback() } label: {
                        HStack {
                            Text(id).lineLimit(1)
                            Spacer()
                            FingerprintBarcodeView(values:bank.profiles[id]!,tint:id == selection ? orange : muted).frame(width:64,height:18)
                        }.padding(6).background(id == selection ? orange.opacity(0.14) : Dial.raised,in:RoundedRectangle(cornerRadius:6))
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
            }
            HStack {
                Text("幸运数字").foregroundStyle(muted)
                Text(DotScorer.favorites(p).map(String.init).joined(separator:"  ")).font(Dial.numeral(11)).foregroundStyle(orange)
                Spacer()
                Text("最冷 \((p.indices.min { p[$0] < p[$1] } ?? 0)+1)")
            }
            Text("撞脸雷达   /   COSINE     ·     点击切换 PK").font(.caption).foregroundStyle(muted)
            ForEach(near,id:\.0) { name,value in
                Button { rival = name; feedback() } label: {
                    HStack {
                        Text(name).lineLimit(1)
                        Spacer()
                        Text(String(format:"%.4f",value)).monospacedDigit().foregroundStyle(orange)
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
            Text("\(sample.numbers.count) / 40").font(Dial.numeral(12)).foregroundStyle(orange)
        }
        Text("直觉输入 20–40 个 1–355 整数，空格分隔。仅供娱乐。").font(.caption).foregroundStyle(muted)
        HStack(spacing:15) {
            Scope(channels:sample.numbers.isEmpty ? 0 : 1 + sample.numbers.count/14,pulse:beat).frame(height:72)
            Button {
                m.human += " " + String(Int.random(in:1...355))
                feedback()
            } label: {
                ZStack {
                    ForEach(0..<3) { i in Circle().strokeBorder(orange.opacity(0.3),lineWidth:1).padding(CGFloat(i)*4) }
                    Circle().fill(orange).padding(11)
                    Image(systemName:"waveform").font(.title2).foregroundStyle(graphite)
                }.frame(width:84,height:84)
            }.disabled(sample.numbers.count >= 40).help("随机脉冲 · 加一个数字")
        }
        HStack {
            TextField("数字序列",text:$m.human).textFieldStyle(.plain).focused($inputFocused).padding(10).background(Dial.raised,in:Dial.key)
                .onChange(of:m.human) { beat = Date() }
            Button("清空") { m.human = "" }.foregroundStyle(muted)
        }
        Spectrum("OBS   /   HUMAN",sample.histogram,tint:orange)
        if let best = sample.top.first, let ref = bank.profiles[best.model] {
            Spectrum("REF   /   "+best.model,ref)
            Text(sample.invalid ? "请检查数字范围和总数" : sample.ready ? "你的大脑最像 " + best.model : "实时预览 · 再输入 \(20-sample.numbers.count) 个").fontWeight(.bold).foregroundStyle(orange)
            ForEach(sample.lines,id:\.self) { line in Text(line).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7) }
        } else { Text("点击橙色脉冲盘，或输入你的第一个数字。").foregroundStyle(muted) }
        Spacer(minLength:0)
        HStack {
            Button("复制结论") { m.copy((["数字实验 · 仅供娱乐"] + sample.lines).joined(separator:"\n")) }
            Spacer()
            Button("复制结果图片") { m.exportCard() }.foregroundStyle(graphite).padding(12).background(orange,in:Dial.key)
        }.disabled(!sample.ready).opacity(sample.ready ? 1 : 0.4)
    }
}

struct ReportCard: View {
    let title:String
    let lines:[String]
    let values:[Double]
    let stamp:String
    var ink:Color { stamp == "VERIFIED" ? green : stamp == "MISMATCH" ? red : amber }
    var body: some View {
        VStack(alignment:.leading,spacing:22) {
            HStack {
                MatrixMark(icon: .star, pitch: 4)
                Text("AstraCue    /    LAB").font(Dial.numeral(21))
                Spacer()
                Text("Nº   0355").font(Dial.numeral(13))
            }.foregroundStyle(orange)
            Divider().overlay(muted)
            Text(title).font(.system(size:28,weight:.bold))
            FingerprintBarcodeView(values:values,tint:orange).frame(height:100)
                .padding(12).dashboardCard()
            ForEach(lines.indices,id:\.self) { i in
                HStack(alignment: .firstTextBaseline) {
                    Text(String(format:"%02d",i+1)).font(Dial.numeral(12)).foregroundStyle(muted)
                    Text(lines[i]).font(.system(size:17,weight:.medium,design:.monospaced)).lineSpacing(4)
                }
            }
            Divider().overlay(muted)
            HStack {
                Text(Date.now.formatted(date:.numeric,time:.standard)).monospacedDigit().foregroundStyle(muted)
                Spacer()
                Text(stamp).font(Dial.numeral(20)).padding(10).overlay(RoundedRectangle(cornerRadius:5).strokeBorder(lineWidth:3)).foregroundStyle(ink).rotationEffect(.degrees(-7))
            }
        }.padding(44).frame(width:720,alignment:.leading).foregroundStyle(.white).background(graphite)
    }
    @MainActor func png() -> Data? {
        let renderer = ImageRenderer(content:self)
        renderer.scale = 2
        guard let image = renderer.cgImage else { return nil }
        return NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:])
    }
}

extension Model {
    func reportCard() -> ReportCard? {
        guard let scorer else { return nil }
        if lab == 2 {
            let s = HumanSample(human,bank:scorer)
            guard s.ready else { return nil }
            return ReportCard(title:"数字实验 · 仅供娱乐",lines:s.lines,values:s.histogram,stamp:"HUMAN")
        }
        let kinds = showDot ? dotResults.map(\.statusKind) : finished.compactMap { lastResult($0.id)?.kind }
        guard !kinds.isEmpty else { return nil }
        let stamp = kinds.contains("mismatch") ? "MISMATCH" : kinds.allSatisfy { $0 == "match" } ? "VERIFIED" : "REVIEW"
        if showDot {
            let lines = dotResults.enumerated().map { i,r in
                (masked ? "样本 \(i+1)" : r.id) + " · " + r.label + " / " + (r.topCandidates.first?.model ?? "—")
            }
            return ReportCard(title:gptOnly ? "Dot   /   GPT" : "Dot   /   全库",lines:lines,values:dotResults.first { !$0.observed.isEmpty }?.observed ?? [],stamp:stamp)
        }
        let lines = finished.map { a in
            let result = lastResult(a.id)
            let status = result?.kind == "match" ? "匹配" : result?.kind == "mismatch" ? "不匹配" : "待确认"
            return displayName(for: a) + "\n" + status + "  /  " + (result?.prediction ?? "—")
        }
        return ReportCard(title:target,lines:[totals]+lines,values:scorer.profiles[target] ?? [],stamp:stamp)
    }
    func exportCard() {
        guard let data = reportCard()?.png() else { return }
        let board = NSPasteboard.general
        board.clearContents()
        if board.setData(data,forType:.png) { flash(\.imageCopied) }
    }
}
