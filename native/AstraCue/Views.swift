import SwiftUI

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
    func circle(_ icon: String, _ help: String, lit: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 12, weight: .medium))
                .foregroundStyle(lit ? orange : .white.opacity(0.9))
                .frame(width: 30, height: 30)
                .background(lit ? orange.opacity(0.16) : Dial.raised, in: Circle())
                .overlay(Circle().strokeBorder(lit ? orange.opacity(0.35) : .white.opacity(0.06), lineWidth: 0.75))
        }.help(help).accessibilityLabel(help)
    }
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "touchid").font(.system(size: 22, weight: .medium)).foregroundStyle(orange)
            Text("AstraCue").font(Dial.numeral(13))
            Spacer()
            if !compact && m.hasResults && !m.showDot {
                circle(m.copied ? "checkmark" : "doc.on.doc",
                       m.copied ? "已复制本轮结果" : "复制本轮结果",
                       lit: m.copied) { m.copySummary() }
            }
            if !compact {
                circle("sparkles", m.showDot ? "返回账号测试" : "Dot 子代理测试", lit: m.showDot) {
                    withAnimation(Dial.snap) { m.showDot.toggle() }
                }
            }
            if !compact && !m.showDot {
                circle(m.masked ? "eye.slash" : "eye", m.masked ? "显示账号" : "隐藏账号", lit: m.masked) { m.masked.toggle() }
            }
            circle(compact ? "rectangle.expand.vertical" : "rectangle.compress.vertical", compact ? "展开账号面板" : "贴顶快览", switchMode)
            circle(m.pinned ? "pin.fill" : "pin", m.pinned ? "取消固定" : "固定面板", lit: m.pinned) { m.pinned.toggle() }
            circle("xmark", "收起到菜单栏", hide)
        }
    }
}

private struct SummaryBar: View {
    @EnvironmentObject var m: Model
    var body: some View {
        GeometryReader { geo in
            let total = max(1, m.batch.count)
            let w = geo.size.width
            let matchW = w * CGFloat(m.count("match")) / CGFloat(total)
            let mismatchW = w * CGFloat(m.count("mismatch")) / CGFloat(total)
            let unknownW = w * CGFloat(m.count("unknown")) / CGFloat(total)
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.08))
                if m.testing {
                    Capsule().fill(orange.opacity(0.85))
                        .frame(width: max(8, w * CGFloat(m.progressFraction)))
                        .animation(Dial.settle, value: m.progressFraction)
                } else {
                    HStack(spacing: 2) {
                        if m.count("match") > 0 {
                            Capsule().fill(green).frame(width: max(4, matchW - 1))
                        }
                        if m.count("mismatch") > 0 {
                            Capsule().fill(red).frame(width: max(4, mismatchW - 1))
                        }
                        if m.count("unknown") > 0 {
                            Capsule().fill(amber).frame(width: max(4, unknownW - 1))
                        }
                    }
                    .animation(Dial.settle, value: m.completed)
                }
            }
        }
        .frame(height: 4)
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
                Text("GPT-6.3 Astra").fontWeight(.semibold)
                Text("·  模型指纹").foregroundStyle(muted)
            }.font(.system(size: 12))
            HStack(spacing: 14) {
                DialNumeral(value: m.batch.isEmpty ? m.picked.count : m.completed, size: 50)
                    .frame(height: 54).minimumScaleFactor(0.55)
                VStack(alignment: .leading, spacing: 5) {
                    Text(m.batch.isEmpty ? "已选账号" : m.testing ? "测试中 · \(m.completed)/\(m.batch.count)" : "本轮已测")
                        .font(.system(size: 15, weight: .bold))
                    if m.batch.isEmpty {
                        Text(m.imported ? "共 \(m.accounts.count) 个账号  ·  每号 3 题" : "从本机 magpie 导入")
                            .foregroundStyle(muted)
                    } else {
                        HStack(spacing: 10) {
                            stat(green, "匹配", m.count("match"))
                            stat(red, "不匹配", m.count("mismatch"))
                            stat(amber, "待确认", m.count("unknown"))
                        }
                    }
                }.font(.system(size: 12)).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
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
            Text("添加 Codex 账号").font(.system(size: 17, weight: .bold))
            Text("只读取账号列表，导入后可自由勾选。").foregroundStyle(muted).font(.system(size: 12))
            Button { m.refresh() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus").foregroundStyle(.white).frame(width: 24, height: 24).background(orange, in: Circle())
                    Text(m.busy ? "正在导入…" : "从 magpie 导入").foregroundStyle(.black)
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
    var isActive: Bool { result?.kind == "progress" }
    var name: String { m.displayName(for: account) }
    var state: (String, Color, Bool) {
        if !account.supported { return ("未列出 Astra", muted, false) }
        switch result?.kind {
        case "match": return ("匹配", green, true)
        case "mismatch": return ("不匹配", red, true)
        case "unknown": return ("待确认", amber, true)
        case "progress": return ("第 \(result?.question ?? 1)/3 题", orange, true)
        case "queue": return ("排队中", muted, true)
        default: return (picked ? "待测" : "", muted, false)
        }
    }
    var subtitle: String {
        if let reason = result?.reason { return explanation(reason) }
        if let prediction = result?.prediction { return prediction }
        return (account.plan.isEmpty ? "Codex" : account.plan.capitalized) + "  ·  " + account.id.suffix(5)
    }
    var rowTint: Color {
        if isActive { return orange.opacity(0.08) }
        if over { return .white.opacity(0.075) }
        if result?.kind == "mismatch" { return red.opacity(0.045) }
        return .clear
    }
    var body: some View {
        Button { withAnimation(Dial.snap) { m.toggle(account) } } label: {
            HStack(spacing: 10) {
                Image(systemName: picked ? "checkmark.square.fill" : "square")
                    .font(.system(size: 17))
                    .foregroundStyle(picked ? orange : muted.opacity(0.8))
                    .contentTransition(.symbolEffect(.replace))
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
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
                            Text(when, format: .dateTime.hour().minute()).foregroundStyle(muted.opacity(0.85))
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
                }
            }
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(height: 50)
            .background(rowTint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(isActive ? orange.opacity(0.32) : .clear, lineWidth: 0.8)
            )
            .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(m.busy || !account.supported)
            .accessibilityValue(picked ? "已勾选" : "未勾选")
            .help(name + (account.off ? " · 已停用，勾选可单独测试" : "") + " · " + subtitle)
            .onHover { over = $0 }
    }
}

private struct Accounts: View {
    @EnvironmentObject var m: Model
    private func chip(_ title: String, active: Bool, help: String? = nil, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? orange : muted)
                .padding(.horizontal, 8)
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
                Text("账号  \(m.selected.count)/\(m.accounts.count)")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
                chip(m.hasAll ? "取消全选" : "全选", active: m.hasAll) {
                    if m.hasAll { m.selected.removeAll() } else { m.select() }
                }
                chip("仅选启用", active: m.hasOnlyEnabled, help: "只勾选已启用的账号") {
                    m.select(false)
                }
                chip("仅选停用", active: m.hasOnlyOff, help: "只勾选已停用的账号") {
                    m.select(true)
                }
            }.padding(.horizontal, 10).padding(.vertical, 6)
                .disabled(m.busy)
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(m.accounts) { a in
                        AccountRow(account: a)
                        if a.id != m.accounts.last?.id { Divider().padding(.leading, 38).opacity(0.38) }
                    }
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
                }.help("刷新 magpie 账号").disabled(m.busy).accessibilityLabel("刷新账号")
                Button { if m.testing { m.stop() } else { m.start() } } label: {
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
                                 compact ? "测试 \(m.picked.count) 个" : "开始测试  ·  \(m.picked.count) 个账号")
                                .font(.system(size: compact ? 13 : 14, weight: .bold))
                        }.frame(maxWidth: .infinity)
                    }
                    .frame(height: compact ? 38 : 44)
                    .background(m.testing ? Dial.raised : orange, in: Capsule())
                    .clipShape(Capsule())
                    .overlay(Capsule().strokeBorder(m.testing ? orange.opacity(0.32) : .white.opacity(0.14), lineWidth: 0.75))
                }.disabled(!m.testing && (m.busy || m.picked.isEmpty))
                    .opacity(!m.testing && (m.busy || m.picked.isEmpty) ? 0.45 : 1)
            } else {
                Image(systemName: "lock").font(.system(size: 11.5)).foregroundStyle(muted)
                Text("本地评分  ·  不更改账号开关").foregroundStyle(muted).font(.system(size: 12))
            }
        }
        .padding(compact ? 4 : 7)
        .frame(maxWidth: .infinity)
        .frame(height: compact ? 46 : 58)
        .background(compact ? .clear : graphite.opacity(0.84), in: Capsule())
        .overlay(
            Capsule().strokeBorder(compact ? .clear : .white.opacity(0.1), lineWidth: 1)
                .allowsHitTesting(false)
        )
    }
}

private struct DotView: View {
    @EnvironmentObject var m: Model
    var controls: Controls
    var body: some View {
        VStack(spacing: Dial.gap) {
            VStack(alignment: .leading, spacing: 11) {
                controls
                HStack(spacing: 6) {
                    Circle().fill(orange).frame(width: 7, height: 7)
                    Text("Dot 子代理测试").fontWeight(.semibold)
                    Text("·  粘贴即解析").foregroundStyle(muted)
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
                    Text("粘贴 Dot 回复").font(.system(size: 12, weight: .semibold))
                    Spacer()
                    if !m.dotInput.isEmpty {
                        Button("清空") { m.dotInput = ""; m.dotResults = []; m.dotError = nil }
                            .font(.system(size: 11)).foregroundStyle(muted).buttonStyle(.plain)
                    }
                }
                TextEditor(text: $m.dotInput)
                    .font(.system(size: 11, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .frame(height: 110)
                    .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.08), lineWidth: 0.75))
                if let err = m.dotError {
                    Text(err).font(.system(size: 11)).foregroundStyle(amber).lineLimit(2)
                }
                if !m.dotResults.isEmpty {
                    Divider().opacity(0.4)
                    ScrollView {
                        VStack(spacing: 6) {
                            ForEach(m.dotResults) { r in
                                dotResultRow(r)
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
                        Text("粘贴并解析").font(.system(size: 13.5, weight: .bold))
                    }
                    .frame(maxWidth: .infinity).frame(height: 44)
                    .background(orange, in: Capsule())
                }
                if !m.dotResults.isEmpty {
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
            .overlay(Capsule().strokeBorder(.white.opacity(0.1), lineWidth: 1).allowsHitTesting(false))
        }
    }

    private func dotResultRow(_ r: DotModelResult) -> some View {
        let color: Color = r.statusKind == "match" ? green : (r.statusKind == "mismatch" ? red : amber)
        let badge: String = {
            if r.statusKind == "error" { return "报错" }
            if r.statusKind == "match" { return "匹配" }
            if let p = r.predictedModel { return "实为 \(p)" }
            return "待确认"
        }()
        let subtitle: String = {
            if r.statusKind == "error" { return r.error ?? "调用失败" }
            let pct = String(format: "%.1f%%", (r.confidence ?? 0) * 100)
            let base = "\(r.dubiasVerdict ?? "") · \(r.validCount) 个数 · 权重 \(pct)"
            if let note = r.error, !note.isEmpty {
                return "\(base) · 已排废题"
            }
            return base
        }()
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: r.claimedModel).font(.system(size: 12.5, weight: .semibold))
                Text(verbatim: subtitle).font(.system(size: 10.5)).foregroundStyle(muted).lineLimit(1)
            }
            Spacer(minLength: 4)
            Text(verbatim: badge)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(color)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(color.opacity(0.14), in: Capsule())
                .overlay(Capsule().strokeBorder(color.opacity(0.28), lineWidth: 0.75))
                .fixedSize()
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(r.statusKind == "mismatch" ? red.opacity(0.055) : .white.opacity(0.03), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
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
                Text(error).foregroundStyle(amber.opacity(0.95)).lineLimit(1)
            } else if m.testing, let active = m.activeAccount {
                Circle().fill(orange).frame(width: 7, height: 7)
                Text("正在测试 \(m.displayName(for: active))")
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
                Text("点击整行勾选，支持复测停用号").foregroundStyle(muted)
                Spacer()
                if m.hasResults {
                    Text("匹配 \(m.count("match"))/\(m.completed)")
                        .foregroundStyle(green).fontWeight(.medium)
                }
            } else {
                Image(systemName: "waveform.path.ecg").foregroundStyle(orange)
                Text("每个账号 3 道题  ·  按顺序测试").foregroundStyle(.white.opacity(0.88))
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
                VStack(spacing: 10) {
                    controls
                    HStack(spacing: 8) {
                        HStack(spacing: 6) {
                            Circle().fill(orange).frame(width: 6, height: 6)
                            Text("GPT-6.3 Astra").fontWeight(.semibold)
                        }
                        Spacer()
                        if let error = m.error {
                            Text(error).foregroundStyle(amber).lineLimit(1)
                        } else if !m.batch.isEmpty {
                            HStack(spacing: 8) {
                                Text("匹配 \(m.count("match"))").foregroundStyle(m.count("match") > 0 ? green : muted)
                                Text("不匹配 \(m.count("mismatch"))").foregroundStyle(m.count("mismatch") > 0 ? red : muted)
                                Text("待确认 \(m.count("unknown"))").foregroundStyle(m.count("unknown") > 0 ? amber : muted)
                            }
                        } else {
                            Text("已选 \(m.picked.count) 个  ·  含停用 \(m.pickedOff) 个").foregroundStyle(muted)
                        }
                    }.font(.system(size: 12))
                    HStack(spacing: 10) {
                        if m.imported {
                            ActionBar(compact: true)
                            if m.pickedOff > 0 {
                                Label("\(m.pickedOff)", systemImage: "pause.circle.fill")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(amber)
                                    .padding(.horizontal, 9).frame(height: 38)
                                    .background(amber.opacity(0.12), in: Capsule())
                                    .help("本次已选停用账号")
                            }
                        } else {
                            Button("从 magpie 导入") { m.refresh() }.disabled(m.busy)
                                .font(.system(size: 13, weight: .semibold))
                                .padding(.horizontal, 20).frame(height: 38).background(orange, in: Capsule())
                            Spacer()
                        }
                        Button("查看全部 ↗", action: switchMode)
                            .font(.system(size: 12, weight: .medium))
                            .padding(.horizontal, 13).frame(height: 38)
                            .background(Dial.raised, in: Capsule())
                            .overlay(Capsule().strokeBorder(.white.opacity(0.08), lineWidth: 0.75))
                            .fixedSize()
                    }
                }
                .padding(.horizontal, 18).padding(.vertical, 14)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(graphite.opacity(0.96), in: UnevenRoundedRectangle(bottomLeadingRadius: 24, bottomTrailingRadius: 24))
                .overlay(
                    UnevenRoundedRectangle(bottomLeadingRadius: 24, bottomTrailingRadius: 24)
                        .strokeBorder(.white.opacity(0.12), lineWidth: 1)
                        .allowsHitTesting(false)
                )
            } else if m.showDot {
                DotView(controls: controls)
                    .padding(Dial.shellInset).background(DialShell())
                    .clipShape(RoundedRectangle(cornerRadius: Dial.shellRadius, style: .continuous))
            } else {
                VStack(spacing: Dial.gap) {
                    Summary(controls: controls)
                    statusBanner
                    Group {
                        if m.imported { Accounts() } else { ImportView() }
                    }.tile(2)
                    ActionBar().modifier(DialRevealModifier(order: 3))
                }.padding(Dial.shellInset).background(DialShell())
                    .clipShape(RoundedRectangle(cornerRadius: Dial.shellRadius, style: .continuous))
            }
        }.foregroundStyle(.white).buttonStyle(Touch()).environment(\.colorScheme, .dark)
    }
}
