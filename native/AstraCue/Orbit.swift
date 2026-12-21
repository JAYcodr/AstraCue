import AppKit
import Foundation

struct OrbitSlot: Codable {
    let id: String
    let reset: Double
    let stale: Bool
    var estimated: Bool? = nil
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
        let pool = slots.filter { records[$0.id]?.risk == nil }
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

@MainActor final class Orbit {
    private let defaults: UserDefaults
    private let model: Model
    private var task: Task<Void,Never>?
    var working: Bool { worker != nil }
    private var worker: Process?
    private var lastFresh = Date.distantPast
    private var generation = 0
    private(set) var records: [String:OrbitRecord]
    private(set) var status = "未开启"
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
    private func save() {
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
        model.showDot = false
        model.timelineOpen = false
        model.lab = 0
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

    private func tick() async {
        do {
            let fresh = Date().timeIntervalSince(lastFresh) >= 600
            let snapshot = try await send("orbit", fresh: fresh)
            guard snapshot.kind == "orbit" else { status = "等待 Magpie 额度同步"; return }
            if fresh { lastFresh = Date() }
            let slots = snapshot.pool ?? []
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
            guard let id = plan.due, !model.busy, records[id]?.risk == nil else { return }
            let started = now
            var rec = records[id] ?? OrbitRecord()
            // Reserve before spawning. Even a crash after a POST cannot trigger a burst on restart.
            rec.retry = started + OrbitPlan.period
            records[id] = rec
            save()
            status = "正在复核窗口 · " + name(id)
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
            status = "等待额度同步"
            lastFresh = .distantPast
            save()
        } catch {
            if !Task.isCancelled { status = "同步中断 · 稍后重试" }
        }
    }
}
