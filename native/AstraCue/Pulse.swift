import SwiftUI

struct PulseSample {
    let account: String
    let date: Date
    let model, kind: String
    let reason: String?
    let recovered: Bool

    var category: String? {
        switch kind {
        case "match": return recovered ? "重新匹配" : nil
        case "mismatch": return "指纹不匹配"
        default:
            switch reason {
            case "HTTP 529", "overloaded": return "服务过载"
            case "timeout", "HTTP 408", "HTTP 504", "HTTP 524": return "请求超时"
            case "score", "evidence": return "评分证据不足"
            default: return explanation(reason)
            }
        }
    }
}

struct PulseGroup: Identifiable {
    struct Key: Hashable {
        let model, category: String
    }
    let id: Key
    let rows: [PulseSample]
    var accounts: Set<String> { Set(rows.map(\.account)) }
    var recovery: Bool { rows[0].recovered }
    var range: String { pulseTime(rows[0].date) + " – " + pulseTime(rows[rows.count-1].date) }
}

private func pulseTime(_ date: Date) -> String {
    date.formatted(.dateTime.month(.twoDigits).day(.twoDigits).hour().minute())
}

struct PulseReport {
    let rows: [PulseSample]
    var accounts: Int { Set(rows.map(\.account)).count }
    var groups: [PulseGroup] {
        var buckets = [PulseGroup.Key: [PulseSample]]()
        for row in rows {
            guard let category = row.category else { continue }
            buckets[.init(model: row.model, category: category), default: []].append(row)
        }
        return buckets.map { PulseGroup(id: $0.key, rows: $0.value) }
            .sorted { $0.rows.last!.date > $1.rows.last!.date }
    }
}

struct PulseInbox {
    var alerts = Set<PulseGroup.Key>()
    var recoveries = Set<String>()
    var title: String {
        [alerts.isEmpty ? "" : "⚠ \(alerts.count) 组", recoveries.isEmpty ? "" : "✓ \(recoveries.count) 个重新匹配"]
            .filter { !$0.isEmpty }.joined(separator: "  ")
    }

    // Only signal a threshold crossing. Existing samples suppress repeats even after relaunch.
    mutating func receive(_ recent: [PulseSample]) {
        guard let row = recent.last, let category = row.category else { return }
        if row.recovered { recoveries.insert(row.account); return }
        let previous = Set(recent.dropLast().filter { $0.model == row.model && $0.category == category }.map(\.account))
        if previous.count == 1 && !previous.contains(row.account) {
            alerts.insert(.init(model: row.model, category: category))
        }
    }
}

enum PulsePeriod: String, CaseIterable {
    case recent = "近 30 分钟", today = "今日", yesterday = "昨日"
    func range(at now: Date, calendar: Calendar = .current) -> ClosedRange<Date> {
        let start = calendar.startOfDay(for: now)
        switch self {
        case .recent: return now.addingTimeInterval(-1800)...now
        case .today: return start...now
        case .yesterday:
            let last = Date(timeIntervalSince1970: start.timeIntervalSince1970.nextDown)
            return calendar.startOfDay(for: last)...last
        }
    }
}

struct PeriodPicker: View {
    @Binding var period: PulsePeriod
    var body: some View {
        HStack(spacing: 4) {
            ForEach(PulsePeriod.allCases, id: \.self) { option in
                let active = period == option
                Button { period = option } label: {
                    Text(option.rawValue).font(Face.label)
                        .foregroundStyle(active ? Face.base : Face.dim)
                        .frame(maxWidth: .infinity).frame(height: 28)
                        .background(active ? Face.orange : Face.key, in: Cut())
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
            }
        }.accessibilityElement(children: .contain).accessibilityLabel("时间范围")
    }
}

struct PulseDashboard: View {
    @ObservedObject var model: Model
    @State private var period = PulsePeriod.today
    @State private var report = PulseReport(rows: [])
    @State private var now = Date()
    @State private var failed = false

    private func reload() {
        now = Date()
        do {
            report = PulseReport(rows: try model.pulse(period.range(at: now)))
            failed = false
        } catch { failed = true }
    }

    var body: some View {
        let range = period.range(at: now)
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                DashboardTitle(title: "异常简报", symbol: .pulse, word: "PULSE")
                Spacer()
                Button { reload() } label: { HStack { Pixel(.refresh); Text("刷新") } }
            }
            PeriodPicker(period: $period)
            Text(pulseTime(range.lowerBound) + " – " + pulseTime(range.upperBound)).foregroundStyle(.secondary)
            if let warning = model.storageWarning { Text(warning).foregroundStyle(.orange) }
            if failed {
                ContentUnavailableView("无法读取本地时间线", systemImage: "exclamationmark.triangle")
            } else if report.rows.isEmpty {
                ContentUnavailableView("这段时间没有检测记录", systemImage: "waveform.path.ecg")
            } else {
                summary
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        let groups = report.groups
                        if groups.isEmpty { Text("本时段所有样本均匹配").foregroundStyle(.secondary) }
                        ForEach(groups) { group in card(group) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Spacer(minLength: 0)
            Text("近 30 分钟同一模型同类异常涉及至少两个账号时提醒。重新匹配只表示指纹观测变化，Orbit 暂停仍需手动解除。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.padding(20).frame(width: 440, height: 550)
        .dashboard()
        .onAppear { reload() }
        .onChange(of: period) { reload() }
        .onChange(of: model.timelineRevision) { reload() }
        .onReceive(Timer.publish(every: 30, on: .main, in: .common).autoconnect()) { _ in reload() }
    }

    private var summary: some View {
        let matches = report.rows.filter { $0.kind == "match" }.count
        let mismatches = report.rows.filter { $0.kind == "mismatch" }.count
        return VStack(alignment: .leading, spacing: 7) {
            Text("\(report.accounts) 个独立账号 · \(report.rows.count) 个样本").font(.headline)
            HStack(spacing: 16) {
                number(matches, "匹配", Face.good)
                number(mismatches, "不匹配", Face.bad)
                number(report.rows.count - matches - mismatches, "待确认", Face.wait)
            }.padding(.vertical, 4)
            Text("匹配中有 \(report.rows.filter { $0.recovered }.count) 次重新匹配").foregroundStyle(.secondary)
        }.monospacedDigit().frame(maxWidth: .infinity, alignment: .leading)
            .padding(14).dashboardCard()
    }

    private func number(_ count: Int, _ label: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            MatrixText(word: String(format: "%02d", count), pitch: count > 999 ? 2 : 3.1).foregroundStyle(color)
            Text(label).foregroundStyle(Face.dim)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func card(_ group: PulseGroup) -> some View {
        let ids = group.accounts
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(group.id.category).bold().foregroundStyle(Dial.resultColor(group.rows[0].kind))
                Spacer()
                Text("\(ids.count) 个账号 · \(group.rows.count) 个样本")
            }
            Text(group.id.model + "   ·   " + group.range).font(.caption).foregroundStyle(.secondary)
            Text(ids.map { model.alias($0) }.sorted().joined(separator: "、")).font(.caption).textSelection(.enabled)
        }.padding(12).dashboardCard()
    }
}
