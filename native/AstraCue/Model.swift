import AppKit
import Foundation
import SwiftUI

struct Account: Codable, Identifiable, Equatable {
    let id, label, plan: String
    let off: Bool
    let models: [String]
}

struct Candidate: Codable {
    let model: String
    let score: Double
    let probability: Double?

    var display: String {
        probability.map { String(format: "%.2f%%", 100 * $0) } ?? String(format: "分数 %.3f", score)
    }
}

struct Event: Codable {
    var kind: String
    var model: String?
    var confidence: Double?
    var topCandidates: [Candidate]?
    var validNumbers: Int?

    var scoreText: String {
        let value = confidence.map { String(format: "%.2f%%", 100 * $0) } ?? "暂无"
        let count = validNumbers.map(String.init) ?? "—"
        return "库内置信度 \(value) · 有效数字 \(count)"
    }
    var accounts: [Account]? = nil
    var id: String? = nil
    var question: Int? = nil
    var seconds: Int?, retried: Bool?, deadline: Date?
    var reason: String? = nil
    var prediction: String? = nil
}

private struct Command: Encodable {
    struct Pick: Encodable { let id: String; let off: Bool }
    let action: String
    let model: String
    let retry = true
    let concurrency: Int
    let selected: [Pick]
}

func explanation(_ reason: String?) -> String {
    switch reason {
    case "address": return "无法读取 magpie 的本机地址"
    case "connection": return "连接失败，请先打开 magpie"
    case "quota": return "额度信息不可用"
    case "inventory": return "账号清单异常，请刷新"
    case "overloaded": return "上游过载"
    case "HTTP 503": return "上游暂不可用 · HTTP 503"
    case "HTTP 502": return "网关异常 · HTTP 502"
    case "HTTP 408","HTTP 504","HTTP 524": return "请求超时 · " + (reason ?? "")
    case "timeout": return "请求超时"
    case "changed": return "账号状态有变，请刷新"
    case "incomplete": return "回答不完整"
    case "challenge": return "无法生成测试题"
    case "score", "evidence": return "有效样本或置信度不足"
    case "model": return "本地指纹库未覆盖此模型，请刷新"
    case "bank": return "本地指纹库校验失败"
    case "HTTP 401", "HTTP 403": return "访问受限 · " + (reason ?? "")
    case "HTTP 429": return "请求受限 · HTTP 429"
    case "HTTP 529": return "服务繁忙 · HTTP 529"
    case "cancel": return "测试已停止"
    default: return reason?.hasPrefix("HTTP ") == true ? reason! : "测试组件异常，请再试一次"
    }
}

@MainActor
final class Model: ObservableObject {
    @Published var accounts = [Account]()
    @Published var selected = Set<String>()
    @Published var results = [String:Event]()
    @Published var busy = false
    @Published var testing = false
    @Published var error: String?
    @Published var imported = false
    @Published var panelVisible = true
    var panelMotion: Bool { panelVisible && matrixMotion && !Theme.reduceMotion }

    @Published var matrixMotion: Bool {
        didSet { defaults.set(matrixMotion, forKey: "matrix.motion") }
    }
    @Published var pinned = false
    @Published var foldedPrint = false
    @Published var revealTick = 0
    @Published var masked = false
    @Published var batch = Set<String>()
    @Published var checkedAt = [String:Date]()
    @Published var copied = false
    enum Page: String, CaseIterable { case accounts = "检测", timeline = "时间线", dot = "子代理" }
    var page: Page { timelineOpen ? .timeline : showDot ? .dot : .accounts }
    func navigate(_ destination: Page, account: String? = nil, event: UUID? = nil) {
        ticketPreview = nil
        timelineEvent = event
        lab = 0
        timelineAccount = account
        timelineOpen = destination == .timeline
        showDot = destination == .dot
    }
    @Published var showDot = false
    @Published var dotPreset: DotPreset = .all
    @Published var dotQuestions = 2
    @Published var dotCollapsed = false
    @Published var dotLoading = false
    @Published var dotParsing = false
    @Published var dotInput = "" {
        didSet {
            guard oldValue != dotInput else { return }
            analysis?.cancel()
            dotParsing = false
            dotResults = []
            dotError = nil
            dotCollapsed = false
        }
    }
    @Published var dotResults = [DotModelResult]()
    @Published var dotPromptCopied = false
    @Published var dotReportCopied = false
    @Published var dotError: String?
    @Published var scorer: DotScorer?
    @Published var gptOnly = false
    @Published var lab = 0
    @Published var human = ""
    @Published var locate: String?
    @Published var pulse = Date.distantPast
    @Published var imageCopied = false
    @Published var ticketPreview: ReceiptPreview?
    @Published var sound = UserDefaults.standard.bool(forKey: "sonar") {
        didSet { UserDefaults.standard.set(sound, forKey: "sonar"); Sonar.shared.toggle(sound) }
    }
    private var bank: Task<DotScorer, Error>?
    private var analysis: Task<Void, Never>?
    private var resets = [ReferenceWritableKeyPath<Model, Bool>: Task<Void, Never>]()
    @Published var feeding: String?
    @Published var ranch: Bool {
        didSet { defaults.set(ranch, forKey: "ranch") }
    }
    @Published var orbitRisks = [String:String]()
    var beforeCheck: (() -> Void)?
    var toolsMenu: (() -> Void)?
    var finishedCheck: ((Event) -> Void)?
    @Published var orbitOn = false
    var statusChanged: (() -> Void)?
    private struct Record: Codable {
        let event: Event
        let date: Date
    }
    private let defaults: UserDefaults
    private static let initialModel = "gpt-6.3-astra"
    @Published private(set) var target: String
    @Published private(set) var models = [String]()
    @Published var concurrency = 3
    @Published var expanded = Set<String>()
    private var histories: [String: [String: Record]]
    private var history: [String: Record] {
        get { histories[target] ?? [:] }
        set { histories[target] = newValue }
    }

    @Published var timelineOpen = false
    @Published var timelineEvent: UUID?
    @Published var timelineAccount: String?
    @Published var timelineRevision = 0
    @Published var storageWarning: String?
    @Published var smart = false
    @Published private(set) var nicknames: [String:String] = [:]

    @Published private(set) var groups = [String:String]()
    @Published var countdown = false {
        didSet { defaults.set(countdown, forKey: "quota.countdown") }
    }
    func assignGroup(_ id: String, _ value: String) {
        let name = String(value.trimmingCharacters(in: .whitespacesAndNewlines).prefix(20))
        groups[id] = name.isEmpty ? nil : name
        defaults.set(groups, forKey: "accountGroups")
    }

    func rename(_ id: String, to value: String) {
        let name = String(value.trimmingCharacters(in: .whitespacesAndNewlines).prefix(32))
        nicknames[id] = name.isEmpty ? nil : name
        defaults.set(nicknames, forKey: "accountNicknames")
    }

    @Published var notes: [String:String] {
        didSet { defaults.set(notes, forKey: "notes") }
    }
    @Published var favorites: Set<String> {
        didSet { defaults.set(Array(favorites), forKey: "favorites") }
    }
    private var aliases: [String:Int]
    private var store: TimelineStore?
    private let bankVersion = Bundle.main.object(forInfoDictionaryKey: "AstraCueBank") as? String

    func alias(_ id: String) -> String {
        if aliases[id] == nil {
            aliases[id] = (aliases.values.max() ?? 0) + 1
            defaults.set(aliases, forKey: "aliases")
        }
        return String(format: "Account %02d", aliases[id]!)
    }

    func favorite(_ id: String) {
        if !favorites.insert(id).inserted { favorites.remove(id) }
    }

    // The display order never changes request scheduling or the starred timeline directory.
    @Published private(set) var manualIDs: [String] = []
    @Published private(set) var quotas: [String: PanelQuota] = [:]
    @Published private(set) var trails: [String: [Observation]] = [:]
    var refreshQuotas: (() -> Void)?

    func receiveQuotas(_ slots: [OrbitSlot], records: [String: OrbitRecord], at date: Date) {
        var next = [String: PanelQuota]()
        for slot in slots {
            next[slot.id] = PanelQuota(slot, record: records[slot.id] ?? OrbitRecord(), date: date)
        }
        if next != quotas { quotas = next }
    }

    func displayAccounts(at date: Date) -> [Account] {
        var rank = [String: Int]()
        for (i, id) in manualIDs.enumerated() { rank[id] = i }
        return accounts.sorted { a, b in
            if a.off != b.off { return !a.off }
            if !a.off {
                if !rank.isEmpty {
                    let x = rank[a.id] ?? Int.max, y = rank[b.id] ?? Int.max
                    if x != y { return x < y }
                } else {
                    let x = quotas[a.id]?.next(at: date) ?? .distantFuture
                    let y = quotas[b.id]?.next(at: date) ?? .distantFuture
                    if x != y { return x < y }
                }
            }
            return a.id < b.id
        }
    }

    func setOrder(_ ids: [String]) {
        guard !busy else { return }
        let active = Set(accounts.filter { !$0.off }.map(\.id))
        guard ids.isEmpty || (ids.count == active.count && Set(ids) == active) else { return }
        // Preserve positions for temporarily missing or disabled accounts.
        var pending = ids.makeIterator()
        var next = [String]()
        if !ids.isEmpty {
            for id in manualIDs {
                if active.contains(id) {
                    if let moved = pending.next() { next.append(moved) }
                } else { next.append(id) }
            }
            next.append(contentsOf: pending)
        }
        manualIDs = next
        defaults.set(next, forKey: "matrix.order")
    }

    func moveAccount(_ id: String, to target: String, at date: Date) {
        var ids = displayAccounts(at: date).filter { !$0.off }.map(\.id)
        guard let from = ids.firstIndex(of: id), let to = ids.firstIndex(of: target), from != to else { return }
        ids.insert(ids.remove(at: from), at: to)
        setOrder(ids)
    }

    var ordered: [Account] {
        accounts.filter { favorites.contains($0.id) } + accounts.filter { !favorites.contains($0.id) }
    }

    func search(_ query: String) -> [Account] {
        ordered.filter {
            query.isEmpty || alias($0.id).localizedCaseInsensitiveContains(query) ||
            (!masked && (nicknames[$0.id, default: ""].localizedCaseInsensitiveContains(query) || $0.label.localizedCaseInsensitiveContains(query) ||
                notes[$0.id, default: ""].localizedCaseInsensitiveContains(query)))
        }
    }

    var pulseInbox = PulseInbox()

    func pulse(_ range: ClosedRange<Date>) throws -> [PulseSample] {
        guard let store else { throw TimelineStore.Failure.database }
        return try store.pulse(from: range.lowerBound, through: range.upperBound)
    }

    func logCheck(_ event: Event, id: String, target: String, date: Date, source: String) {
        guard let store else { return }
        let row = Observation(target: target, source: source, date: date, event: event, bank: bankVersion)
        do {
            try store.append(row, for: id)
            let recent = [row] + (trails[id] ?? [])
            trails[id] = Array(recent.sorted { $0.date > $1.date }.prefix(12))
            timelineRevision += 1
            do {
                pulseInbox.receive(try pulse(PulsePeriod.recent.range(at: date)))
                statusChanged?()
            } catch { storageWarning = "Pulse 暂时无法读取时间线" }
        } catch { storageWarning = "时间线写入失败，本次记录未保存" }
    }

    func observations(_ id: String, since: Date = .distantPast, limit: Int = -1) -> [Observation] {
        do { return try store?.rows(for: id, limit: limit, since: since) ?? [] }
        catch { storageWarning = "无法读取时间线"; return [] }
    }

    func skipReason(_ account: Account, at now: Date) -> String? {
        guard smart else { return nil }
        if account.off { return "已停用" }
        guard let record = history[account.id] else { return nil }
        let age = now.timeIntervalSince(record.date)
        guard age >= 0 else { return nil }
        if record.event.kind == "match" && age < 21600 { return "6 小时内已匹配" }
        if ["HTTP 529", "overloaded"].contains(record.event.reason) && age < 300 { return "5 分钟内服务过载" }
        return nil
    }

    func plan(at now: Date) -> [Account] {
        picked.filter { skipReason($0, at: now) == nil }
    }

    func actionTitle(_ rows: [Account]) -> String {
        guard !rows.isEmpty else { return smart && !picked.isEmpty ? "暂无需要检测的账号" : "请选择账号" }
        let known = rows.filter { lastResult($0.id) != nil }.count
        let verb = known == 0 ? "开始检测" : known == rows.count ? "复测" : "检测"
        return "\(verb) \(rows.count) 个 · 预计 \(rows.count * 3) 次请求"
    }

    init(defaults: UserDefaults = .standard, timelinePath: String? = nil) {
        groups = defaults.dictionary(forKey: "accountGroups") as? [String:String] ?? [:]
        countdown = defaults.bool(forKey: "quota.countdown")
        nicknames = defaults.dictionary(forKey: "accountNicknames") as? [String:String] ?? [:]
        notes = defaults.dictionary(forKey: "notes") as? [String:String] ?? [:]
        aliases = defaults.dictionary(forKey: "aliases") as? [String:Int] ?? [:]
        favorites = Set(defaults.stringArray(forKey: "favorites") ?? [])
        self.defaults = defaults
        ranch = defaults.object(forKey: "ranch") as? Bool ?? true
        petSlots = defaults.dictionary(forKey: "ranch.slots") as? [String:Int] ?? [:]
        matrixMotion = defaults.object(forKey: "matrix.motion") as? Bool ?? true
        manualIDs = defaults.stringArray(forKey: "matrix.order") ?? []
        target = defaults.string(forKey: "selectedModel") ?? Self.initialModel
        let decoder = JSONDecoder()
        histories = (try? decoder.decode([String: [String: Record]].self,
                                          from: defaults.data(forKey: "modelHistories") ?? Data())) ?? [:]
        if histories.isEmpty, let old = defaults.data(forKey: "astraHistory") {
            histories[Self.initialModel] = try? decoder.decode([String: Record].self, from: old)
        }
        do {
            let db = try TimelineStore(path: timelinePath ?? TimelineStore.localPath())
            try db.migrate(histories.flatMap { target, entries in
                entries.map { id, record in
                    (id, Observation(target: target, source: "旧版", date: record.date, event: record.event, bank: nil))
                }
            })
            store = db
        } catch { storageWarning = "时间线不可用，仍保留最近检测结果" }
    }

    private func saveHistory() {
        guard let data = try? JSONEncoder().encode(histories) else { return }
        defaults.set(data, forKey: "modelHistories")
        defaults.removeObject(forKey: "astraHistory")
    }

    func supports(_ account: Account) -> Bool { account.models.contains(target) }

    func choose(_ model: String) {
        feedback()
        guard !busy, model != target, models.contains(model) else { return }
        target = model
        defaults.set(model, forKey: "selectedModel")
        restoreTarget()
        selectInitial(accounts)
        error = nil
        statusChanged?()
    }

    private func restoreTarget() {
        batch.removeAll()
        expanded.removeAll()
        results = history.mapValues(\.event)
        checkedAt = history.mapValues(\.date)
    }

    var anomalies: Set<String> {
        Set(available.filter { ["mismatch", "unknown"].contains(results[$0.id]?.kind) }.map(\.id))
    }
    var hasRecent: Bool { results.values.contains { ["match","mismatch","unknown"].contains($0.kind) } }

    private var control: FileHandle?
    func retryNow(_ id: String) {
        guard let control, let event = results[id], event.kind == "waiting", let question = event.question else { return }
        do {
            let data = try JSONSerialization.data(withJSONObject: ["action":"retry", "id":id, "question":question])
            try control.write(contentsOf: data + Data([10]))
        } catch { self.error = "立即重试失败，仍会按时重试" }
    }
    private var worker: Process?

    var available: [Account] { accounts.filter { supports($0) } }
    var picked: [Account] { available.filter { selected.contains($0.id) } }
    var pickedOff: Int { picked.filter { $0.off }.count }
    var hasAll: Bool { !available.isEmpty && picked.count == available.count }
    var hasOnlyEnabled: Bool {
        let enabled = available.filter { !$0.off }
        return !enabled.isEmpty && selected == Set(enabled.map(\.id))
    }
    var hasOnlyOff: Bool {
        let off = available.filter { $0.off }
        return !off.isEmpty && selected == Set(off.map(\.id))
    }
    var hasResults: Bool { !finished.isEmpty }
    var completed: Int { count("match") + count("mismatch") + count("unknown") }
    var progressFraction: Double {
        guard !batch.isEmpty else { return 0 }
        let total = Double(batch.count * 3)
        var done = 0.0
        for id in batch {
            switch results[id]?.kind {
            case "match", "mismatch", "unknown": done += 3
            case "waiting", "progress": done += Double(max(0, (results[id]?.question ?? 1) - 1))
            default: break
            }
        }
        return min(1, max(0, done / total))
    }
    var activeAccount: Account? {
        accounts.first { batch.contains($0.id) && results[$0.id]?.kind == "progress" }
    }
    func displayName(for a: Account) -> String {
        masked ? alias(a.id) : (nicknames[a.id] ?? a.label)
    }
    func count(_ state: String) -> Int { batch.filter { results[$0]?.kind == state }.count }

    // A retry can temporarily replace the displayed event with a queue or progress event.
    func lastResult(_ id: String) -> Event? {
        if let current = results[id], ["match","mismatch","unknown"].contains(current.kind) { return current }
        return history[id]?.event
    }
    var finished: [Account] { available.filter { lastResult($0.id) != nil } }
    func reportRows(round: Bool) -> [Account] {
        guard round else { return finished }
        return available.filter { batch.contains($0.id) && ["match","mismatch","unknown"].contains(results[$0.id]?.kind) }
    }

    func totals(_ finished: [Account]) -> String {
        func n(_ kind: String) -> Int { finished.filter { lastResult($0.id)?.kind == kind }.count }
        return "匹配 \(n("match")) / 不匹配 \(n("mismatch")) / 待确认 \(n("unknown"))"
    }
    func copySummary(round: Bool = false) {
        let rows = reportRows(round: round)
        guard !rows.isEmpty else { return }
        var lines = ["AstraCue · \(target) · \(round ? "本轮" : "最近")已测 \(rows.count) · " + totals(rows)]
        lines += rows.map { rowText($0, latest: true) }
        copy(lines.joined(separator: "\n"))
        flash(\.copied)
    }

    func rowText(_ a: Account, latest: Bool = false) -> String {
        let r = latest ? lastResult(a.id) : results[a.id]
        let tag: String
        switch r?.kind {
        case "match": tag = "匹配"
        case "mismatch": tag = "不匹配"
        case "unknown": tag = "待确认"
        case "progress": tag = "测试中"
        case "cancelled": tag = "已停止"
        case "waiting": tag = "等待重试"
        case "queue": tag = "排队中"
        default: tag = "-"
        }
        let detail = r?.reason.map { explanation($0) } ?? r?.prediction ?? ""
        let time = (latest ? history[a.id]?.date ?? checkedAt[a.id] : checkedAt[a.id]).map { $0.formatted(date: .numeric, time: .shortened) } ?? ""
        let offTag = a.off ? " [已停用]" : ""
        let extra = [detail, time].filter { !$0.isEmpty }.joined(separator: " · ")
        var lines = [""]
        if let r, r.validNumbers != nil {
            lines += [r.scoreText] + (r.topCandidates ?? []).map { "\($0.model) · \($0.display)" }
        }
        return "- [\(target)] \(displayName(for: a))\(offTag): \(tag)" + (extra.isEmpty ? "" : "（\(extra)）") + lines.joined(separator: "\n  ")
    }

    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func flash(_ key: ReferenceWritableKeyPath<Model, Bool>) {
        resets[key]?.cancel()
        self[keyPath: key] = true
        resets[key] = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(1.8)) } catch { return }
            self?[keyPath: key] = false
        }
    }

    func copyDotPrompt() {
        copy(dotPreset.buildPrompt(questions: dotQuestions))
        flash(\.dotPromptCopied)
    }

    func prepareDot() {
        guard bank == nil else { return }
        dotLoading = true
        let task = Task.detached(priority: .userInitiated) { try DotScorer.loadBank() }
        bank = task
        Task {
            defer { dotLoading = false }
            do { scorer = try await task.value }
            catch {
                bank = nil
                dotError = "指纹库加载失败，解析时将重试"
            }
        }
    }

    func pasteAndParseDot(append: Bool = false) {
        if dotInput.isEmpty || append {
            guard let text = NSPasteboard.general.string(forType: .string),
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                dotError = "剪贴板没有文本"
                return
            }
            if append {
                guard let merged = DotScorer.merging(dotInput, text) else {
                    dotError = "剪贴板未识别到分段，已保留原文"
                    return
                }
                dotInput = merged
            } else { dotInput = text }
        }
        parseDot()
    }

    func parseDot() {
        prepareDot()
        guard let bank else { return }
        analysis?.cancel()
        dotParsing = true
        dotError = nil
        let scope = gptOnly
        let input = dotInput
        analysis = Task {
            defer { if !Task.isCancelled { dotParsing = false } }
            guard let scorer = try? await bank.value, !Task.isCancelled else { return }
            let parsed = await Task.detached(priority: .userInitiated) { scorer.parseAndScore(input, gptOnly: scope) }.value
            guard !Task.isCancelled else { return }
            dotResults = parsed
            dotCollapsed = !parsed.isEmpty
            if parsed.isEmpty { dotError = "未识别到 === Q编号 | 模型名 === 分段" }
        }
    }

    func copyDotReport() {
        guard !dotResults.isEmpty else { return }
        copy(DotScorer.reportText(for: dotResults))
        flash(\.dotReportCopied)
    }

    func toggle(_ a: Account) {
        feedback()
        guard !busy, supports(a) else { return }
        if !selected.insert(a.id).inserted { selected.remove(a.id) }
    }

    func select(_ off: Bool? = nil) {
        guard !busy else { return }
        selected = Set(available.filter { off == nil || $0.off == off }.map(\.id))
    }

    private(set) var petSlots: [String:Int]

    func update(_ rows: [Account]) {
        // Keep existing animals and reuse vacant slots after account removal.
        if !rows.isEmpty {
            let ids = Set(rows.map(\.id))
            var slots = petSlots.filter { ids.contains($0.key) }
            let occupied = Set(slots.values)
            var next = 0
            for row in rows where slots[row.id] == nil {
                while occupied.contains(next) { next += 1 }
                slots[row.id] = next
                next += 1
            }
            if slots != petSlots {
                petSlots = slots
                defaults.set(slots, forKey: "ranch.slots")
            }
        }
        let previous = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, $0) })
        for row in rows { _ = alias(row.id) }
        accounts = rows
        var recent = [String: [Observation]]()
        for row in rows {
            recent[row.id] = (try? store?.rows(for: row.id, limit: 12)) ?? []
        }
        trails = recent
        if !rows.isEmpty { refreshQuotas?() }
        models = Set(rows.flatMap(\.models)).sorted()
        let byID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0.models) })
        for (model, records) in histories {
            histories[model] = records.filter { byID[$0.key]?.contains(model) == true }
        }
        saveHistory()
        let changed = !models.contains(target)
        if changed, let first = models.first {
            target = models.contains(Self.initialModel) ? Self.initialModel : first
        }
        if !imported || changed {
            restoreTarget()
            if !imported { selectInitial(rows) } else { selected.removeAll() }
        } else {
            selected = Set(rows.filter { supports($0) && selected.contains($0.id) && previous[$0.id]?.off == $0.off }.map(\.id))
        }
        let supported = Set(available.map(\.id))
        expanded.formIntersection(supported)
        results = results.filter { supported.contains($0.key) }
        batch.formIntersection(supported)
        checkedAt = checkedAt.filter { supported.contains($0.key) }
        statusChanged?()
        imported = !rows.isEmpty
        error = rows.isEmpty ? "magpie 里没有 Codex 账号" : models.isEmpty ? "账号与本地指纹库没有共同模型" : nil
    }

    private func selectInitial(_ rows: [Account]) {
        selected = Set(rows.filter { !$0.off && supports($0) }.map(\.id))
    }

    func refresh() { launch([]) }
    func start(at date: Date = Date()) {
        let targets = plan(at: date)
        if !targets.isEmpty { launch(targets) }
    }
    func testOnly(_ account: Account) {
        guard supports(account), accounts.contains(account) else { return }
        launch([account])
    }

    private func launch(_ targets: [Account]) {
        if !targets.isEmpty { feedback(.levelChange) }
        guard !busy else { return }
        let check = !targets.isEmpty
        if check { beforeCheck?() }
        let job = Process(), input = Pipe(), output = Pipe()
        job.executableURL = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("astra-check")
        job.standardInput = input
        job.standardOutput = output
        let diagnostics = Pipe()
        job.standardError = diagnostics
        let command = Command(action: check ? "check" : "list",
                              model: target, concurrency: concurrency,
                              selected: targets.map { .init(id: $0.id, off: $0.off) })
        do {
            let data = try JSONEncoder().encode(command)
            // A stopped or failed helper may close stdin before our first write.
            _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
            try job.run()
            worker = job
            busy = true
            testing = check
            error = nil
            if check {
                batch = Set(targets.map(\.id))
                expanded.subtract(batch)
                for id in batch {
                    checkedAt[id] = nil
                    results[id] = Event(kind: "queue")
                }
            }
            statusChanged?()
            let tail = Task.detached {
                var buffer = Data()
                let handle = diagnostics.fileHandleForReading
                while let chunk = try? handle.read(upToCount: 4096), !chunk.isEmpty {
                    buffer.append(chunk)
                    buffer = Data(buffer.suffix(512))
                }
                return String(decoding: buffer, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            Task {
                guard worker === job else { return }
                var failure: String? = "worker"
                do {
                    try input.fileHandleForWriting.write(contentsOf: data + Data([10]))
                    if check { control = input.fileHandleForWriting } else { try input.fileHandleForWriting.close() }
                    let decoder = JSONDecoder()
                    decoder.keyDecodingStrategy = .convertFromSnakeCase
                    for try await line in output.fileHandleForReading.bytes.lines {
                        guard worker === job else { return }
                        var event = try decoder.decode(Event.self, from: Data(line.utf8))
                        switch event.kind {
                        case "accounts": update(event.accounts ?? [])
                        case "end": failure = nil
                        case "error": failure = event.reason ?? "worker"
                        default:
                            if event.model == target, let id = event.id, batch.contains(id) {
                                pulse = Date()
                                if event.kind == "progress" { Sonar.shared.play([930]) }
                                if ["match","mismatch"].contains(event.kind) {
                                    feedback(event.kind == "match" ? .alignment : .levelChange)
                                    if event.kind == "mismatch" { Sonar.shared.play([168], duration: 0.16) }
                                }
                                if event.kind == "waiting" { event.deadline = Date().addingTimeInterval(Double(event.seconds ?? 300)) }
                                results[id] = event
                                if !["waiting","progress"].contains(event.kind) {
                                    let now = Date()
                                    checkedAt[id] = now
                                    history[id] = Record(event: event, date: now)
                                    logCheck(event, id: id, target: target, date: now, source: "手动")
                                    saveHistory()
                                    finishedCheck?(event)
                                    statusChanged?()
                                }
                            }
                        }
                    }
                } catch {
                    if job.isRunning { job.terminate() }
                    failure = "worker"
                }
                let detail = await tail.value
                if worker === job {
                    finish(failure)
                    if failure != nil && !detail.isEmpty { self.error = explanation(failure) + " · " + detail }
                }
            }
        } catch { self.error = explanation(nil) }
    }

    func stop() {
        if let worker, worker.isRunning { worker.terminate() }
        finish("cancel")
    }

    private func finish(_ reason: String?) {
        if testing {
            if !batch.isEmpty && count("match") == batch.count { Sonar.shared.play([550,825], duration: 0.1) }
            for id in batch where ["progress", "waiting", "queue"].contains(results[id]?.kind ?? "") {
                if reason == "cancel" {
                    results[id] = Event(kind: "cancelled")
                } else {
                    let event = Event(kind: "unknown", reason: reason ?? "worker")
                    let now = Date()
                    results[id] = event
                    checkedAt[id] = now
                    history[id] = Record(event: event, date: now)
                    logCheck(event, id: id, target: target, date: now, source: "手动")
                }
            }
        }
        if let reason { error = explanation(reason) }
        saveHistory()
        try? control?.close()
        control = nil
        worker = nil
        busy = false
        testing = false
        statusChanged?()
    }
}
