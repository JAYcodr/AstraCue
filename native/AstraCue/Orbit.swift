import AppKit
import Foundation
import SwiftUI

struct OrbitSlot: Codable {
    let id: String
    let reset: Double
    let stale: Bool
    var skip: String?
    var fiveUsed, weekUsed: Double?
    var estimated: Bool? = nil
}


struct PanelQuota: Equatable {
    let end: Date?
    let estimated: Bool
    let remaining: Double?
    let fiveRemaining: Double?
    let stale: Bool
    let synced: Date
    let missing: String

    init(_ slot: OrbitSlot, record: OrbitRecord, date: Date) {
        synced = date
        missing = slot.skip == nil ? "窗口未更新" : slot.reason(OrbitRecord(), now: date.timeIntervalSince1970) ?? "窗口缺失"
        let valid = slot.skip == nil || slot.skip == "week" || slot.skip == "window"
        fiveRemaining = valid ? slot.fiveUsed.flatMap { $0.isFinite && $0 >= 0 ? max(0, 100 - $0) : nil } : nil
        let window = slot.window(record, now: date.timeIntervalSince1970)
        end = valid && window.end > 0 && window.end.isFinite ? Date(timeIntervalSince1970: window.end) : nil
        estimated = !window.confirmed
        stale = slot.stale
        if valid, let used = slot.weekUsed, used.isFinite, used >= 0 {
            remaining = max(0, 100 - used)
        } else { remaining = nil }
    }

    func next(at date: Date) -> Date? {
        guard let end, end > date else { return nil }
        return end
    }
}

struct OrbitRecord: Codable {
    var last = 0.0
    var heldUntil = 0.0
    var retry = 0.0
    var risk: String?
    var acknowledged = false
    var result = ""
    var confirmed: Bool?
}

struct OrbitPlan {
    static let period = 18_000.0
    var count = 0
    var due: String?
    var next = 0.0
    var interval: Double { Self.period / Double(max(1, count)) }

    init(_ slots: [OrbitSlot], _ records: [String:OrbitRecord], now: Double) {
        let pool = slots.filter { $0.skip == nil && records[$0.id]?.risk == nil }
        count = pool.count
        var latest = 0.0
        var idle = [(String, Double)]()
        var firstReset = Double.infinity
        for slot in pool {
            let record = records[slot.id] ?? OrbitRecord()
            let reset = slot.reset > now ? slot.reset : record.heldUntil
            if reset > now {
                latest = max(latest, reset - Self.period)
                firstReset = min(firstReset, reset)
            } else if record.retry <= now {
                idle.append((slot.id, record.last))
            } else {
                firstReset = min(firstReset, record.retry)
            }
        }
        guard let candidate = idle.min(by: { ($0.1, $0.0) < ($1.1, $1.0) }) else {
            next = firstReset
            return
        }
        next = max(now, latest + interval)
        if next <= now { due = candidate.0 }
    }
}

private struct OrbitReply: Decodable {
    let kind: String
    var pool: [OrbitSlot]?
    var reason, prediction: String?
    var confidence: Double?
    var validNumbers: Int?
    var topCandidates: [Candidate]?
    var question: Int?
}

struct OrbitBudget {
    let defaults: UserDefaults
    var paused: Bool { defaults.bool(forKey: "orbit.paused") }
    var limit: Int { defaults.object(forKey: "orbit.limit") as? Int ?? 30 }
    func reserved(at date: Date) -> Int {
        let day = Calendar.current.startOfDay(for: date).timeIntervalSince1970
        guard let entry = defaults.dictionary(forKey: "orbit.reservation"),
              entry["day"] as? Double == day else { return 0 }
        return entry["count"] as? Int ?? 0
    }
    func available(at date: Date) -> Bool { !paused && limit - reserved(at: date) >= 3 }
    @MainActor func reserve(at date: Date) -> Bool {
        guard available(at: date) else { return false }
        defaults.set(["day": Calendar.current.startOfDay(for: date).timeIntervalSince1970,
                      "count": reserved(at: date) + 3] as [String:Any], forKey: "orbit.reservation")
        return true
    }
}

@MainActor final class Orbit: ObservableObject {
    @Published private(set) var slots = [OrbitSlot]()
    @Published private(set) var synced: Date?
    @Published private(set) var reading = false
    var budget: OrbitBudget { OrbitBudget(defaults: defaults) }
    var blockedReason: String {
        budget.paused ? "调度已暂停 · 仍同步额度" : "今日预算不足一轮 · 已停止预热"
    }
    func pauseScheduling(_ paused: Bool) {
        defaults.set(paused, forKey: "orbit.paused")
        updateBudgetStatus()
    }
    func setLimit(_ limit: Int) {
        defaults.set(max(0, limit), forKey: "orbit.limit")
        updateBudgetStatus()
    }
    private func updateBudgetStatus() {
        if enabled && !working {
            status = budget.available(at: Date()) ? "等待下一次调度评估" : blockedReason
        }
        objectWillChange.send()
    }
    func refreshOnly(cached: Bool = false) {
        guard !enabled, !reading, !working else { return }
        reading = true
        task = Task {
            defer { reading = false }
            await tick(preview: true, cached: cached)
        }
    }

    private let defaults: UserDefaults
    private let model: Model
    private var task: Task<Void,Never>?
    var working: Bool { worker != nil }
    private var worker: Process?
    private var lastFresh = Date.distantPast
    private var generation = 0
    @Published private(set) var records: [String:OrbitRecord]
    @Published private(set) var status = "未开启"
    private(set) var lastEvent = ""
    var enabled: Bool { defaults.bool(forKey: "orbit.enabled") }
    var risks: [String] { records.keys.filter { records[$0]?.risk != nil }.sorted() }
    var pending: [String] { risks.filter { records[$0]?.acknowledged == false } }
    var changed: (() -> Void)?
    var showPanel: (() -> Void)?
    private var now: Double { Date().timeIntervalSince1970 }

    init(_ model: Model, defaults: UserDefaults = .standard) {
        self.model = model
        self.defaults = defaults
        records = (try? JSONDecoder().decode([String:OrbitRecord].self, from: defaults.data(forKey: "orbit.records") ?? Data())) ?? [:]
    }
    func name(_ id: String) -> String { model.alias(id) }
    private func publishQuotas() {
        if let synced { model.receiveQuotas(slots, records: records, at: synced) }
    }
    private func save() {
        publishQuotas()
        defaults.set(try? JSONEncoder().encode(records), forKey: "orbit.records")
        changed?()
    }
    func flag(_ id: String, _ reason: String) {
        guard records[id]?.risk != reason else { return }
        records[id, default: OrbitRecord()].risk = reason
        records[id]?.acknowledged = false
        save()
    }
    func acknowledge(_ id: String) {
        records[id]?.acknowledged = true
        save()
    }
    func restore(_ id: String) {
        records[id]?.risk = nil
        records[id]?.result = ""
        save()
    }
    func manual(_ e: Event) {
        guard let id = e.id, ["match","mismatch"].contains(e.kind) else { return }
        if e.kind == "mismatch", e.model == "gpt-6.3-astra" {
            flag(id, "Astra 指纹异常 · " + (e.prediction ?? "待复核"))
        }
    }
    func review(_ id: String, test: Bool) {
        model.navigate(.accounts)
        showPanel?()
        guard !model.busy else { model.error = "请在当前任务完成后再复检"; return }
        guard let a = model.accounts.first(where: { $0.id == id }) else {
            model.refresh()
            Task {
                while model.busy { try? await Task.sleep(for: .milliseconds(100)) }
                if model.accounts.contains(where: { $0.id == id }) { review(id, test: test) }
                else { model.error = "Magpie 当前清单中没有该账号" }
            }
            return
        }
        if a.models.contains("gpt-6.3-astra") { model.choose("gpt-6.3-astra") }
        Task {
            await Task.yield()
            model.locate = id
        }
        if test && !a.models.contains("gpt-6.3-astra") {
            model.error = "该账号未列出 6.3 Astra，未发送复检请求"
            return
        }
        model.expanded.insert(id)
        if test && model.target == "gpt-6.3-astra" { model.testOnly(a) }
    }
    func toggle() {
        defaults.set(!enabled, forKey: "orbit.enabled")
        start()
    }
    func manualWillStart() {
        // Manual work takes priority even while the helper is checking quota.
        if enabled { start() }
    }
    func stop() {
        generation += 1
        task?.cancel()
        if let worker, worker.isRunning { worker.terminate() }
    }
    func start() {
        stop()
        changed?()
        guard enabled else { status = "未开启"; return }
        status = "正在同步额度"
        lastFresh = .distantPast
        let token = generation
        task = Task {
            while !Task.isCancelled && generation == token {
                if model.busy {
                    try? await Task.sleep(for: .seconds(2))
                    continue
                }
                await tick()
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    private func send(_ action: String, id: String? = nil, fresh: Bool = false) async throws -> OrbitReply {
        let job = Process(), input = Pipe(), output = Pipe()
        job.executableURL = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("astra-check")
        job.standardInput = input
        job.standardOutput = output
        job.standardError = FileHandle.nullDevice
        var command: [String:Any] = ["action": action, "fresh":fresh]
        if let id {
            command["selected"] = [["id":id]]
        }
        let data = try JSONSerialization.data(withJSONObject: command)
        try Task.checkCancellation()
        try job.run()
        worker = job
        defer { if worker === job { worker = nil } }
        let writer = input.fileHandleForWriting
        _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
        try writer.write(contentsOf: data)
        try writer.close()
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        for try await line in output.fileHandleForReading.bytes.lines {
            try Task.checkCancellation()
            let reply = try decoder.decode(OrbitReply.self, from: Data(line.utf8))
            if reply.kind == "progress", let id, let n = reply.question {
                status = name(id) + " · Luna 6 预热 · 第 \(n)/3 题"
                continue
            }
            if reply.kind != "end" { return reply }
        }
        throw CocoaError(.fileReadUnknown)
    }

    private func tick(preview: Bool = false, cached: Bool = false) async {
        do {
            let fresh = !cached && (preview || Date().timeIntervalSince(lastFresh) >= 600)
            let snapshot = try await send("orbit", fresh: fresh)
            guard snapshot.kind == "orbit" else { status = "等待 Magpie 额度同步"; return }
            if fresh { lastFresh = Date() }
            guard !Task.isCancelled else { return }
            slots = snapshot.pool ?? []
            synced = Date()
            publishQuotas()
            for slot in slots { _ = name(slot.id) }
            if preview { status = "未开启 · 仅查看额度"; return }
            var updated = false
            for s in slots where s.reset > now && !s.stale && s.estimated != true {
                guard let rec = records[s.id], rec.last > 0, rec.last + OrbitPlan.period > now,
                      s.reset > rec.last, rec.confirmed != true || rec.heldUntil != s.reset else { continue }
                records[s.id]?.heldUntil = s.reset
                records[s.id]?.confirmed = true
                lastEvent = name(s.id) + " · 窗口已确认 · " + rec.result
                updated = true
            }
            if updated { save() }
            let plan = OrbitPlan(slots, records, now: now)
            status = plan.count == 0 ? "暂无符合条件的 Plus 账号" : "\(plan.count) 个账号 · 间隔 \(Int(plan.interval/60)) 分钟"
            if plan.next.isFinite && plan.next > now {
                status += " · " + Date(timeIntervalSince1970: plan.next).formatted(date: .omitted, time: .shortened) + " 再评估"
            }
            guard budget.available(at: Date()) else { status = blockedReason; return }
            guard let id = plan.due, enabled, !model.busy, records[id]?.risk == nil,
                  budget.reserve(at: Date()) else { return }
            let started = now
            var rec = records[id] ?? OrbitRecord()
            // Reserve before spawning. Even a crash after a POST cannot trigger a burst on restart.
            rec.retry = started + OrbitPlan.period
            records[id] = rec
            save()
            status = "正在复核窗口 · " + name(id)
            model.feeding = id
            defer { model.feeding = nil }
            let reply = try await send("warm", id:id)
            guard !Task.isCancelled else { return }
            let event = Event(kind: reply.kind == "error" ? "unknown" : reply.kind,
                              confidence: reply.confidence, topCandidates: reply.topCandidates, validNumbers: reply.validNumbers,
                              reason: reply.reason, prediction: reply.prediction)
            model.logCheck(event, id: id, target: "gpt-6-luna", date: Date(), source: "Orbit")
            if reply.kind == "error" || (reply.kind == "unknown" && reply.reason != "evidence" && reply.reason != "score") {
                let reason = reply.reason ?? "未知错误"
                if reason == "changed" || reason == "bank" || reason == "quota" || reason == "inventory" {
                    records[id]?.retry = now + 600
                }
                lastEvent = name(id) + " · 未确认 · " + reason
            } else {
                records[id]?.confirmed = false
                records[id]?.last = started
                records[id]?.heldUntil = started + OrbitPlan.period
                records[id]?.retry = 0
                let result = reply.kind == "match" ? "符合 Luna 6" : reply.kind == "mismatch" ? "疑似 Luna 5.6" : "证据不足"
                records[id]?.result = result
                lastEvent = name(id) + " · Luna 已响应，窗口待确认 · " + result
                if reply.kind == "mismatch" { flag(id, "Luna 6 三题检测 · 疑似 Luna 5.6") }
            }
            status = budget.available(at: Date()) ? "等待额度同步" : blockedReason
            lastFresh = .distantPast
            save()
        } catch {
            if !Task.isCancelled { status = "同步中断 · 稍后重试" }
        }
    }
}

extension OrbitSlot {
    func window(_ record: OrbitRecord, now: Double) -> (end: Double, confirmed: Bool) {
        if reset > now { return (reset, !stale && estimated != true) }
        if record.heldUntil > now { return (record.heldUntil, record.confirmed == true) }
        return (0, false)
    }

    func reason(_ record: OrbitRecord, now: Double) -> String? {
        if record.risk != nil { return "风险暂停 · 需手动恢复" }
        if let skip {
            return ["disabled":"账号已停用", "model":"未列出 Luna 6", "plan":"未确认 Plus 方案",
                    "missing":"无对应额度", "read":"额度读取失败", "invalid":"窗口数据异常",
                    "window":"缺少五小时窗口", "week":"周额度已用尽"][skip] ?? "不可用"
        }
        if stale { return "数据过期 · 需复核" }
        if window(record, now: now).end > now { return "等待窗口重置" }
        if record.retry > now {
            return "冷却至 " + Date(timeIntervalSince1970: record.retry).formatted(date: .omitted, time: .shortened)
        }
        return nil
    }
}

struct OrbitDashboard: View {
    @ObservedObject var orbit: Orbit

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { clock in
            let date = clock.date
            let budget = orbit.budget
            let used = budget.reserved(at: date)
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    DashboardTitle(title: "窗口与预算", symbol: .bars, word: "ORBIT")
                    Text(orbit.status).font(.callout).foregroundStyle(.secondary).lineLimit(1).help(orbit.status)
                    Spacer()
                    if !orbit.enabled {
                        Button("仅读取额度") { orbit.refreshOnly() }.disabled(orbit.reading)
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("今日已预留")
                        MatrixText(word: "\(used)/\(budget.limit)", pitch: 2.2).foregroundStyle(Face.orange)
                        Spacer()
                        Stepper("每日上限", value: Binding(get: { orbit.budget.limit },
                            set: { orbit.setLimit($0) }), in: 0...9999, step: 3).labelsHidden().help("调整每日上限")
                        Button(budget.paused ? "继续调度" : "暂停调度") { orbit.pauseScheduling(!budget.paused) }
                            .help("只控制新一轮调度，不改变预算和账号风险暂停状态。")
                        Button("默认 30 条") { orbit.setLimit(30) }
                    }
                    ProgressView(value: Double(min(used, budget.limit)), total: Double(max(1, budget.limit)))
                        .progressViewStyle(MatrixMeter(tint: budget.available(at: date) ? Dial.match : Dial.orange))
                    Text("剩余 \(max(0, budget.limit-used)) 条 · 最多 \(max(0, budget.limit-used)/3) 轮。每轮预留 3 条，中断也计入。午夜清零，手动另计。")
                        .font(.callout).foregroundStyle(.secondary)
                }.padding(14).dashboardCard()
                HStack {
                    Text("五小时窗口 · \(orbit.slots.count) 个账号").bold()
                    Spacer()
                    if let synced = orbit.synced {
                        Text("快照 " + synced.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.secondary)
                    }
                }
                if orbit.slots.isEmpty {
                    ContentUnavailableView(orbit.synced == nil ? "尚未读取额度" : "清单为空", systemImage: "clock")
                } else {
                    ScrollView {
                        LazyVStack(spacing: 10) {
                            ForEach(orbit.slots, id: \.id) { slot in
                                row(slot, date)
                            }
                        }
                    }
                }
            }.monospacedDigit().padding(20).frame(width: 536, height: 560)
                .dashboard()
        }
    }

    private func remaining(_ used: Double?) -> String {
        guard let used else { return "—" }
        return max(0, 100 - used).formatted(.number.precision(.fractionLength(0...1))) + "%"
    }

    private func row(_ slot: OrbitSlot, _ date: Date) -> some View {
        let now = date.timeIntervalSince1970
        let record = orbit.records[slot.id] ?? OrbitRecord()
        let window = slot.window(record, now: now)
        let color: Color = window.confirmed ? Face.good : Face.orange
        let reason = slot.reason(record, now: now) ?? (!orbit.enabled ? "自动预热已关闭" :
            orbit.budget.available(at: date) ? "空闲 · 等待调度复核" : orbit.blockedReason)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(orbit.name(slot.id)).bold()
                Spacer()
                Text(reason).foregroundStyle(record.risk != nil ? Face.bad : Face.dim)
            }
            if let risk = record.risk {
                HStack {
                    Text(risk).lineLimit(1).help(risk)
                    Spacer()
                    Button("查看复核") { orbit.review(slot.id, test: false) }
                    Button("恢复预热") { orbit.restore(slot.id) }
                        .help("解除此账号的风险暂停，调度仍受每日上限和全局暂停限制")
                }.font(.caption)
            }
            if window.end > now {
                let end = Date(timeIntervalSince1970: window.end)
                HStack {
                    Text(end.addingTimeInterval(-OrbitPlan.period), style: .time)
                    ProgressView(value: min(1, max(0, 1 - (window.end - now) / OrbitPlan.period)))
                        .progressViewStyle(MatrixMeter(tint: color))
                    Text(window.confirmed ? "确认" : "估算").foregroundStyle(color)
                    Text((Calendar.current.isDate(end, inSameDayAs: date) ? "" : "明日 ") +
                        end.formatted(date: .omitted, time: .shortened))
                }.font(.callout)
            }
            Text("五小时剩余  \(remaining(slot.fiveUsed))     ·     七天剩余  \(remaining(slot.weekUsed))")
                .foregroundStyle(.secondary).font(.callout)
        }.padding(12).background(record.risk != nil ? Face.alert : Face.panel, in: Cut())
    }
}
