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
private let green = Color(red: 0.37, green: 0.85, blue: 0.66)
private let red = Color(red: 1, green: 0.46, blue: 0.39)
private let amber = Color(red: 0.98, green: 0.78, blue: 0.28)
private let graphite = Dial.graphite(.dark)

private struct Touch: ButtonStyle {
    @State private var over = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(over ? 0.92 : 1)
            .scaleEffect(configuration.isPressed && !Theme.reduceMotion ? 0.95 : 1)
            .animation(Dial.snap, value: configuration.isPressed)
            .onHover { over = $0 }
    }
}

private extension View {
    func tile(_ index: Int) -> some View {
        background(graphite, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .strokeBorder(.white.opacity(0.065), lineWidth: 1)
                    .allowsHitTesting(false)
            )
            .modifier(DialRevealModifier(order: index))
    }
}

struct Controls: View {
    @EnvironmentObject var m: Model
    var compact: Bool
    var switchMode: () -> Void
    var hide: () -> Void
    func circle(_ icon: String, _ help: String, _ detail: String, lit: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 12, weight: .medium))
                .foregroundStyle(lit ? orange : .white.opacity(0.9))
                .frame(width: 26, height: 30)
                .background(lit ? orange.opacity(0.16) : Dial.raised, in: Circle())
                .overlay(Circle().strokeBorder(lit ? orange.opacity(0.35) : .white.opacity(0.06), lineWidth: 0.75))
        }.hoverHelp(help, detail)
    }
    var body: some View {
        HStack(spacing: m.hasResults && !compact && !m.showDot ? 2 : 6) {
            Image(systemName: "touchid").font(.system(size: 22, weight: .medium)).foregroundStyle(orange)
                .onTapGesture(count: 3) { withAnimation(Dial.snap) { m.lab = 2 } }
                .hoverHelp("人类测谎仪", "连点三次指纹图标，输入一组数字，查看它与不同模型样本的相似度。")
            Text("AstraCue").font(Dial.numeral(m.hasResults && !m.showDot ? 10 : 13)).lineLimit(1).minimumScaleFactor(0.75)
            Spacer(minLength: 0)
            circle(m.sound ? "speaker.wave.2" : "speaker.slash", m.sound ? "关闭声呐音效" : "开启声呐音效", "控制点击按钮、检测进度和结果的提示音，不改变系统音量。", lit: m.sound) { m.sound.toggle() }
            if !compact && m.hasResults && !m.showDot {
                circle("photo", "复制战报图片", "把检测结果生成图片并放入剪贴板，按 ⌘V 即可粘贴。") { m.exportCard() }
                circle(m.copied ? "checkmark" : "doc.on.doc",
                       m.copied ? "已复制已测结果" : "复制已测结果",
                       "复制当前模型的已测账号、匹配情况和检测详情，方便粘贴为文字。", lit: m.copied) { m.copySummary() }
            }
            if !compact {
                circle("sparkles", m.showDot ? "返回账号测试" : "Dot 子代理测试", m.showDot ? "回到账号列表，查看结果或发起模型指纹检测。" : "复制测试题给子代理，再粘贴回答，在本机分析模型指纹。", lit: m.showDot) {
                    withAnimation(Dial.snap) { m.showDot.toggle() }
                }
            }
            if !compact && !m.showDot {
                circle(m.masked ? "eye.slash" : "eye", m.masked ? "显示账号" : "隐藏账号", m.masked ? "恢复显示账号名称，请留意屏幕共享和截图。" : "显示固定代号，隐藏账号名、ID 尾号和备注。", lit: m.masked) { m.masked.toggle() }
            }
            circle(compact ? "rectangle.expand.vertical" : "rectangle.compress.vertical", compact ? "展开账号面板" : "贴顶快览", compact ? "回到完整面板，查看账号列表和检测详情。" : "切换到窄条小窗，保留检测进度和结果。悬停小窗可显示常用操作。", switchMode)
            circle(m.pinned ? "pin.fill" : "pin", m.pinned ? "取消固定" : "固定面板", m.pinned ? "取消后，点击其他应用会自动收起面板。" : "固定后，点击其他应用也会保留这个小窗。", lit: m.pinned) { m.pinned.toggle() }
            circle("xmark", "收起到菜单栏", "只隐藏小窗，正在进行的检测和已开启的预热会继续运行。", hide)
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

private struct Summary: View {
    @EnvironmentObject var m: Model
    var controls: Controls
    private func stat(_ dot: Color, _ label: String, _ value: Int) -> some View {
        HStack(spacing: 4) {
            Circle().fill(dot).frame(width: 5, height: 5)
            Text("\(label) \(value)").foregroundStyle(value > 0 ? dot : muted)
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            controls
            HStack(spacing: 7) {
                Circle().fill(orange).frame(width: 7, height: 7)
                TargetMenu()
                Spacer(minLength: 0)
                MenuFace(title: "并发 \(m.concurrency)").overlay {
                    CuePopup(titles: (1...8).map { "\($0) 个账号并发" }, selected: m.concurrency - 1) {
                        m.concurrency = $0 + 1
                    }
                }.disabled(m.busy).hoverHelp("账号并发数", "最多同时检测 \(m.concurrency) 个账号。每个账号仍依次完成三道题。")
            }.font(.system(size: 12))
            HStack(spacing: 8) {
                DialNumeral(value: m.batch.isEmpty ? m.picked.count : m.completed, size: 50)
                    .frame(height: 54).minimumScaleFactor(0.55)
                VStack(alignment: .leading, spacing: 5) {
                    Text(m.batch.isEmpty ? "已选账号" : m.testing ? "测试中 · \(m.completed)/\(m.batch.count)" : "本轮已测")
                        .font(.system(size: 15, weight: .bold))
                    if m.batch.isEmpty {
                        Text(m.imported ? "共 \(m.accounts.count) 个账号  ·  每号 3 题" : "从本机 magpie 导入")
                            .foregroundStyle(muted)
                    } else {
                        HStack(spacing: 5) {
                            stat(green, "匹配", m.count("match"))
                            stat(red, "不匹配", m.count("mismatch"))
                            stat(amber, "待确认", m.count("unknown"))
                        }
                    }
                }.font(.system(size: 12)).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength:0)
                Scope(channels: m.count("progress"), pulse: m.pulse).frame(width: 68,height: 43)
            }
            if !m.batch.isEmpty {
                SummaryBar()
            }
        }.padding(.horizontal, 19).padding(.vertical, 16).tile(0)
    }
}

private struct ImportView: View {
    @EnvironmentObject var m: Model
    var body: some View {
        VStack(spacing: 11) {
            Button { m.refresh() } label: {
                ZStack {
                    Circle().stroke(.white.opacity(0.35), style: StrokeStyle(lineWidth: 2, dash: [2, 3]))
                        .frame(width: 104, height: 104)
                    Image(systemName: "plus").font(.system(size: 20, weight: .medium))
                        .frame(width: 48, height: 48).background(orange, in: Circle())
                }.contentShape(Circle())
            }.help("从 magpie 导入").padding(.bottom, 10)
            Text(m.error == nil ? "添加 Codex 账号" : "未能导入账号").font(.system(size: 17, weight: .bold))
            Text(m.error ?? "只读取账号列表，导入后可自由勾选。").lineLimit(3).multilineTextAlignment(.center).foregroundStyle(muted).font(.system(size: 12))
            Button { m.refresh() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus").foregroundStyle(.white).frame(width: 24, height: 24).background(orange, in: Circle())
                    Text(m.busy ? "正在导入…" : m.error == nil ? "从 magpie 导入" : "重试导入").foregroundStyle(.black)
                }.font(.system(size: 12, weight: .semibold)).padding(5).padding(.trailing, 9).background(.white, in: Capsule())
            }.padding(.top, 6)
        }.disabled(m.busy).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct AccountRow: View {
    @EnvironmentObject var m: Model
    let account: Account
    @State private var over = false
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
                            if let when = m.checkedAt[account.id] {
                                Text("·").foregroundStyle(muted.opacity(0.55))
                                Text(when, format: .dateTime.month().day().hour().minute()).fixedSize().foregroundStyle(muted.opacity(0.85))
                            }
                        }.font(.system(size: 11))
                    }
                    Spacer(minLength: 6)
                    if !state.0.isEmpty {
                        Text(state.0)
                            .foregroundStyle(state.1)
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, state.2 ? 8 : 2)
                            .padding(.vertical, state.2 ? 3 : 0)
                            .background(state.2 ? state.1.opacity(0.13) : .clear, in: Capsule())
                            .overlay(
                                Capsule()
                                    .strokeBorder(state.2 ? state.1.opacity(0.24) : .clear, lineWidth: 0.75)
                            )
                            .fixedSize()
                        if hasDetail {
                            Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption2).foregroundStyle(muted)
                        }
                    }
                }
                .lineLimit(1)
                .padding(.trailing, 5)
                .frame(height: 50)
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
            .padding(.trailing, 40)
            .overlay(alignment: .trailing) {
                if !m.busy && m.supports(account) {
                    Button("单测") { m.testOnly(account) }
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(orange)
                        .padding(6).background(orange.opacity(0.14), in: Capsule())
                        .opacity(over ? 1 : 0).offset(x: over || Theme.reduceMotion ? 0 : 4)
                        .allowsHitTesting(over).animation(Dial.snap,value: over)
                }
            }
            .contentShape(Rectangle())
            .onHover { over = $0 }
            .contextMenu {
                Button("时间线与备注") { m.timelineAccount = account.id; m.timelineOpen = true }
                Button(m.favorites.contains(account.id) ? "取消收藏" : "收藏置顶") { m.favorite(account.id) }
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
    private func chip(_ title: String, active: Bool, help: String? = nil, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? orange : muted)
                .padding(.horizontal, m.hasRecent ? 5 : 8)
                .padding(.vertical, 3)
                .background(active ? orange.opacity(0.14) : .clear, in: Capsule())
                .overlay(Capsule().strokeBorder(active ? orange.opacity(0.3) : .clear, lineWidth: 0.75))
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
                LazyVStack(spacing: 1) {
                    let ordered = m.ordered
                    ForEach(ordered) { a in
                        AccountRow(account: a).id(a.id)
                        if a.id != ordered.last?.id { Divider().padding(.leading, 38).opacity(0.38) }
                    }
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
                    .background(Dial.raised, in: Circle())
                    .overlay(Circle().strokeBorder(.white.opacity(0.08), lineWidth: 0.75))
                }.hoverHelp("刷新账号", "重新读取 Magpie 的账号、开关和模型列表，不发送检测题。").disabled(m.busy)
                if !compact && !m.testing {
                    Button { m.smart.toggle() } label: {
                        Text(m.smart ? "智能" : "已选").font(.callout.bold())
                            .foregroundStyle(m.smart ? orange : muted).frame(width: 44, height: 44)
                            .background(Dial.raised, in: Circle())
                    }.disabled(m.busy).hoverHelp("切换检测范围", "已选模式按勾选发送。智能跳过停用、6 小时内手动匹配和 5 分钟内过载的账号。预计次数不含重试。")
                }
                SwiftUI.TimelineView(.periodic(from: .now, by: 10)) { tick in
                    let count = m.plan(at: tick.date).count
                    Button { if m.testing { m.stop() } else { m.start(at: tick.date) } } label: {
                        ZStack(alignment: .leading) {
                            if m.testing {
                                GeometryReader { geo in
                                    Capsule().fill(orange.opacity(0.28))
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
                            }.frame(maxWidth: .infinity)
                        }
                        .frame(height: compact ? 38 : 44)
                        .background(m.testing ? Dial.raised : orange, in: Capsule())
                        .clipShape(Capsule())
                        .overlay(Capsule().strokeBorder(m.testing ? orange.opacity(0.32) : .white.opacity(0.14), lineWidth: 0.75))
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
        .background(compact ? .clear : graphite.opacity(0.84), in: Capsule())
        .clipShape(Capsule())
    }
}

private struct DotView: View {
    @FocusState private var editing: Bool
    @EnvironmentObject var m: Model
    var controls: Controls
    var body: some View {
        VStack(spacing: Dial.gap) {
            VStack(alignment: .leading, spacing: 11) {
                controls
                HStack(spacing: 6) {
                    Circle().fill(orange).frame(width: 7, height: 7)
                    Text("Dot 子代理测试").fontWeight(.semibold)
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
                                .background(active ? orange.opacity(0.15) : Dial.raised, in: Capsule())
                                .overlay(Capsule().strokeBorder(active ? orange.opacity(0.35) : .white.opacity(0.06), lineWidth: 0.75))
                        }.buttonStyle(.plain)
                    }
                    Spacer()
                    Button { m.copyDotPrompt() } label: {
                        HStack(spacing: 4) {
                            Image(systemName: m.dotPromptCopied ? "checkmark" : "doc.on.doc")
                            Text(m.dotPromptCopied ? "已复制" : "复制题")
                        }
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(m.dotPromptCopied ? green : .white)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(m.dotPromptCopied ? green.opacity(0.16) : orange, in: Capsule())
                    }
                }
            }.padding(.horizontal, 18).padding(.vertical, 16).tile(0)

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Rail(left: "全库 \(m.scorer?.profiles.count ?? 83)",right: "仅 GPT",second: $m.gptOnly)
                        .onChange(of: m.gptOnly) { if m.dotParsing || !m.dotResults.isEmpty { m.parseDot() } }
                    Spacer()
                    Button("基因图鉴") { m.lab = 1 }
                    Button("人类测谎仪") { m.lab = 2 }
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
                    .background(orange, in: Capsule())
                }
                if !m.dotResults.isEmpty {
                    Button { m.exportCard() } label: { Image(systemName:"photo").frame(width:36,height:36).background(Dial.raised,in:Circle()) }.help("复制战报图片")
                    Button { m.copyDotReport() } label: {
                        Image(systemName: m.dotReportCopied ? "checkmark" : "square.and.arrow.up")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(m.dotReportCopied ? green : .white)
                            .frame(width: 44, height: 44)
                            .background(m.dotReportCopied ? green.opacity(0.16) : Dial.raised, in: Circle())
                            .overlay(Circle().strokeBorder(.white.opacity(0.08), lineWidth: 0.75))
                    }.help("复制解析报告")
                }
            }
            .padding(7)
            .frame(maxWidth: .infinity).frame(height: 58)
            .background(graphite.opacity(0.84), in: Capsule())
            .buttonStyle(.plain).clipShape(Capsule())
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
        let color = r.statusKind == "match" ? green : r.statusKind == "mismatch" ? red : amber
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
    var controls: Controls { Controls(compact: compact, switchMode: switchMode, hide: hide) }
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
                Text("已停用，可勾选复测").foregroundStyle(.white.opacity(0.9))
                Spacer()
                Text("已选停用 \(m.pickedOff) 个")
                    .foregroundStyle(orange).fontWeight(.semibold)
            } else if m.imported {
                Image(systemName: "waveform.path.ecg").foregroundStyle(orange)
                Text("勾选测试 · 点击结果查看详情").foregroundStyle(muted)
                Spacer()
                if m.completed > 0 {
                    Text("匹配 \(m.count("match"))/\(m.completed)")
                        .foregroundStyle(green).fontWeight(.medium)
                }
            } else {
                Image(systemName: "waveform.path.ecg").foregroundStyle(orange)
                Text("每个账号 3 道题  ·  账号间并发").foregroundStyle(.white.opacity(0.88))
            }
        }
        .font(.system(size: 12))
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, minHeight: 40)
        .tile(1)
    }
    var body: some View {
        Group {
            if compact {
                Mini(open: switchMode,hide: hide)
            } else if m.timelineOpen {
                AccountTimelineView().padding(Dial.shellInset).background(DialShell())
                    .clipShape(RoundedRectangle(cornerRadius: Dial.shellRadius))
            } else if m.lab != 0 {
                Lab().padding(Dial.shellInset).background(DialShell()).clipShape(RoundedRectangle(cornerRadius: Dial.shellRadius))
            } else if m.showDot {
                DotView(controls: controls)
                    .padding(Dial.shellInset).background(DialShell())
                    .clipShape(RoundedRectangle(cornerRadius: Dial.shellRadius, style: .continuous))
            } else {
                VStack(spacing: Dial.gap) {
                    Summary(controls: controls)
                    HStack(spacing: 6) {
                        statusBanner
                        if m.imported {
                            Button { m.timelineAccount = nil; m.timelineOpen = true } label: {
                                Image(systemName: "clock.arrow.circlepath").font(.system(size: 17))
                                    .foregroundStyle(m.storageWarning == nil ? muted : amber)
                                    .frame(width: 40, height: 40).tile(1)
                            }.buttonStyle(.plain).hoverHelp("账号时间线", m.storageWarning ?? "搜索账号，编辑备注和收藏，查看各模型的历史与恢复时间。")
                        }
                        Button { m.orbitMenu?() } label: {
                            Image(systemName: "circle.hexagongrid.circle.fill")
                                .font(.system(size: 21)).foregroundStyle(m.orbitOn ? orange : muted)
                                .frame(width: 40, height: 40).tile(1)
                        }.buttonStyle(.plain).hoverHelp(m.orbitOn ? "Orbit · 预热已开启" : "Orbit · 预热已关闭", "点击管理自动预热和风险账号。每轮预热发送三道 Luna 6 检测题，会消耗额度。")
                    }
                    Group {
                        if m.imported { Accounts() } else { ImportView() }
                    }.tile(2)
                    ActionBar().modifier(DialRevealModifier(order: 3))
                }.padding(Dial.shellInset).background(DialShell())
                    .clipShape(RoundedRectangle(cornerRadius: Dial.shellRadius, style: .continuous))
            }
        }.onAppear { m.prepareDot() }
        .overlay(alignment:.top) {
            if m.imageCopied { Text("已复制图片").padding(9).background(graphite,in:Capsule()).foregroundStyle(green).padding(.top,12).allowsHitTesting(false) }
        }.foregroundStyle(.white).buttonStyle(Touch()).environment(\.colorScheme, .dark)
    }
}

struct MenuFace: View {
    let title: String
    var body: some View {
        HStack(spacing:6) {
            Text(title).lineLimit(1).truncationMode(.middle)
            Image(systemName:"chevron.down").font(.caption2).foregroundStyle(orange)
        }.font(.system(size:12,weight:.semibold)).padding(.horizontal,10).frame(height:24).background(Dial.raised,in:Capsule())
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
                        .background { if second == side { Capsule().fill(orange).matchedGeometryEffect(id:"thumb",in:rail) } }
                        .contentShape(Capsule())
                }.buttonStyle(.plain)
            }
        }.padding(2).background(.black.opacity(0.55),in:Capsule())
    }
}

private struct Scope: View {
    let channels: Int
    let pulse: Date
    @State private var scan = Date.distantPast
    var body: some View {
        TimelineView(.animation(minimumInterval:1/24,paused:Theme.reduceMotion)) { tick in
            Canvas { ctx,size in
                let w = size.width, h = size.height
                let t = Theme.reduceMotion ? 0 : tick.date.timeIntervalSinceReferenceDate
                let age = tick.date.timeIntervalSince(scan)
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
                if age < 0.8 && !Theme.reduceMotion {
                    let d = w*age*1.5
                    ctx.stroke(Path(ellipseIn:CGRect(x:(w-d)/2,y:(h-d)/2,width:d,height:d)),with:.color(orange.opacity(1-age/0.8)))
                }
            }
        }.background(.black.opacity(0.44),in:RoundedRectangle(cornerRadius:8)).clipped()
        .onTapGesture { scan = Date(); Sonar.shared.play([360],duration:0.14) }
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
            Button(action:open) { Image(systemName:"arrow.down.right.and.arrow.up.left").padding(8).background(Dial.raised,in:Circle()) }.keyboardShortcut("1").hoverHelp("展开账号面板", "返回完整面板，查看账号列表与检测详情。也可按 ⌘1。")
        }.padding(.horizontal,18).frame(width:hover ? 422 : 300,height:66)
        .background(graphite,in:Capsule()).onHover { value in withAnimation(Dial.settle) { hover = value } }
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
                Image(systemName:"touchid").foregroundStyle(orange)
                Text("AC   /   LAB").font(Dial.numeral(12))
                Spacer()
                Rail(left:"基因图鉴",right:"人类测谎",second:Binding(get:{m.lab == 2},set:{m.lab = $0 ? 2 : 1}))
                Button { m.lab = 0 } label: { Image(systemName:"xmark").padding(8).background(Dial.raised,in:Circle()) }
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
        }.padding(10).background(Dial.raised,in:Capsule())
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
                    }.padding(8).background(Dial.raised,in:Capsule())
                }
            }
        }
    }

    @ViewBuilder func human(_ bank:DotScorer) -> some View {
        let sample = HumanSample(m.human,bank:bank)
        HStack {
            Text("人类含 AI 量测谎仪").font(.headline)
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
            TextField("数字序列",text:$m.human).textFieldStyle(.plain).focused($inputFocused).padding(10).background(Dial.raised,in:Capsule())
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
            Button("复制结论") { m.copy((["人类测谎仪 · 仅供娱乐"] + sample.lines).joined(separator:"\n")) }
            Spacer()
            Button("生成鉴定卡  ↗") { m.exportCard() }.padding(12).background(orange,in:Capsule())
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
                Image(systemName:"touchid").font(.system(size:36))
                Text("AstraCue    /    LAB").font(Dial.numeral(21))
                Spacer()
                Text("Nº   0355").font(Dial.numeral(13))
            }.foregroundStyle(orange)
            Divider().overlay(muted)
            Text(title).font(.system(size:28,weight:.bold))
            FingerprintBarcodeView(values:values,tint:orange).frame(height:100)
            ForEach(lines.indices,id:\.self) { i in
                HStack {
                    Text(String(format:"%02d",i+1)).font(Dial.numeral(12)).foregroundStyle(muted)
                    Text(lines[i]).font(.system(size:18,weight:.medium,design:.monospaced))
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
            return ReportCard(title:"人类测谎仪 · 仅供娱乐",lines:s.lines,values:s.histogram,stamp:"HUMAN")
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
            displayName(for:a) + "   /   " + (lastResult(a.id)?.kind ?? "") + "   /   " + (lastResult(a.id)?.prediction ?? "—")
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
