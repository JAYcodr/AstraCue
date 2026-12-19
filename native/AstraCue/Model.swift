import AppKit
import Foundation
import SwiftUI

struct Account: Codable, Identifiable, Equatable {
    let id, label, plan: String
    let off, supported: Bool
}

struct Event: Decodable {
    var kind: String
    var accounts: [Account]? = nil
    var id: String? = nil
    var question: Int? = nil
    var reason: String? = nil
    var prediction: String? = nil
}

private struct Command: Encodable {
    struct Pick: Encodable { let id: String; let off: Bool }
    let action: String
    let selected: [Pick]
}

func explanation(_ reason: String?) -> String {
    switch reason {
    case "address": return "无法读取 magpie 的本机地址"
    case "connection": return "连接失败，请先打开 magpie"
    case "inventory": return "账号清单异常，请刷新"
    case "timeout": return "请求超时"
    case "changed": return "账号状态有变，请刷新"
    case "incomplete": return "回答不完整"
    case "challenge": return "无法生成测试题"
    case "score", "evidence": return "有效样本或置信度不足"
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
    @Published var pinned = false
    @Published var revealTick = 0
    @Published var masked = false
    @Published var batch = Set<String>()
    @Published var checkedAt = [String:Date]()
    @Published var copied = false
    @Published var showDot = false
    @Published var dotPreset: DotPreset = .all
    @Published var dotInput = ""
    @Published var dotResults = [DotModelResult]()
    @Published var dotPromptCopied = false
    @Published var dotReportCopied = false
    @Published var dotError: String?
    private let dotScorer = DotScorer()
    private var worker: Process?

    var available: [Account] { accounts.filter { $0.supported } }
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
    var hasResults: Bool { !batch.isEmpty && completed > 0 }
    var completed: Int { count("match") + count("mismatch") + count("unknown") }
    var progressFraction: Double {
        guard !batch.isEmpty else { return 0 }
        let total = Double(batch.count * 3)
        var done = 0.0
        for id in batch {
            switch results[id]?.kind {
            case "match", "mismatch", "unknown": done += 3
            case "progress": done += Double(max(0, (results[id]?.question ?? 1) - 1))
            default: break
            }
        }
        return min(1, max(0, done / total))
    }
    var activeAccount: Account? {
        accounts.first { batch.contains($0.id) && results[$0.id]?.kind == "progress" }
    }
    func displayName(for a: Account) -> String {
        masked ? "Codex · " + String(a.id.suffix(5)) : a.label
    }
    func count(_ state: String) -> Int { batch.filter { results[$0]?.kind == state }.count }

    func copySummary() {
        guard !batch.isEmpty else { return }
        var lines = ["AstraCue · GPT-6.3 Astra 指纹结果（匹配 \(count("match")) / 不匹配 \(count("mismatch")) / 待确认 \(count("unknown"))）"]
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        for a in accounts where batch.contains(a.id) {
            let r = results[a.id]
            let tag: String
            switch r?.kind {
            case "match": tag = "匹配"
            case "mismatch": tag = "不匹配"
            case "unknown": tag = "待确认"
            case "progress": tag = "测试中"
            case "queue": tag = "排队中"
            default: tag = "-"
            }
            let detail = r?.reason.map { explanation($0) } ?? r?.prediction ?? ""
            let time = checkedAt[a.id].map { formatter.string(from: $0) } ?? ""
            let offTag = a.off ? " [已停用]" : ""
            let extra = [detail, time].filter { !$0.isEmpty }.joined(separator: " · ")
            lines.append("- \(displayName(for: a))\(offTag): \(tag)" + (extra.isEmpty ? "" : "（\(extra)）"))
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(1.8))
            copied = false
        }
    }

    func copyDotPrompt() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(dotPreset.buildPrompt(), forType: .string)
        dotPromptCopied = true
        Task {
            try? await Task.sleep(for: .seconds(1.8))
            dotPromptCopied = false
        }
    }

    func pasteAndParseDot() {
        if let text = NSPasteboard.general.string(forType: .string), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            dotInput = text
        }
        parseDot()
    }

    func parseDot() {
        dotError = nil
        if let err = dotScorer.loadError {
            dotError = err
            return
        }
        let parsed = dotScorer.parseAndScore(dotInput)
        dotResults = parsed
        if parsed.isEmpty {
            dotError = "未识别到 `=== Q编号 | 模型名 ===` 分段"
        }
    }

    func copyDotReport() {
        guard !dotResults.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(DotScorer.reportText(for: dotResults), forType: .string)
        dotReportCopied = true
        Task {
            try? await Task.sleep(for: .seconds(1.8))
            dotReportCopied = false
        }
    }

    func toggle(_ a: Account) {
        guard !busy, a.supported else { return }
        if !selected.insert(a.id).inserted { selected.remove(a.id) }
    }

    func select(_ off: Bool? = nil) {
        guard !busy else { return }
        selected = Set(available.filter { off == nil || $0.off == off }.map(\.id))
    }

    func update(_ rows: [Account]) {
        let previous = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, $0) })
        accounts = rows
        if !imported {
            selectInitial(rows)
        } else {
            selected = Set(rows.filter { $0.supported && selected.contains($0.id) && previous[$0.id]?.off == $0.off }.map(\.id))
        }
        let unchanged = Set(rows.filter { previous[$0.id] == $0 }.map(\.id))
        results = results.filter { unchanged.contains($0.key) }
        batch.formIntersection(unchanged)
        checkedAt = checkedAt.filter { unchanged.contains($0.key) }
        imported = !rows.isEmpty
        error = rows.isEmpty ? "magpie 里没有 Codex 账号" : nil
    }

    private func selectInitial(_ rows: [Account]) {
        selected = Set(rows.filter { !$0.off && $0.supported }.map(\.id))
    }

    func refresh() { launch(check: false) }
    func start() { launch(check: true) }

    private func launch(check: Bool) {
        guard !busy, !check || !picked.isEmpty else { return }
        let job = Process(), input = Pipe(), output = Pipe()
        job.executableURL = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("astra-check")
        job.standardInput = input
        job.standardOutput = output
        job.standardError = FileHandle.nullDevice
        let command = Command(action: check ? "check" : "list",
                              selected: check ? picked.map { .init(id: $0.id, off: $0.off) } : [])
        do {
            let data = try JSONEncoder().encode(command)
            try job.run()
            worker = job
            busy = true
            testing = check
            error = nil
            if check {
                batch = selected
                for id in batch {
                    checkedAt[id] = nil
                    results[id] = Event(kind: "queue")
                }
            }
            Task {
                do {
                    try input.fileHandleForWriting.write(contentsOf: data)
                    try input.fileHandleForWriting.close()
                    for try await line in output.fileHandleForReading.bytes.lines {
                        guard worker === job else { return }
                        let event = try JSONDecoder().decode(Event.self, from: Data(line.utf8))
                        switch event.kind {
                        case "accounts": update(event.accounts ?? [])
                        case "end": finish(nil); return
                        case "error": finish(event.reason ?? "worker"); return
                        default:
                            if let id = event.id, batch.contains(id) {
                                results[id] = event
                                if event.kind != "progress" { checkedAt[id] = Date() }
                            }
                        }
                    }
                } catch {}
                if worker === job {
                    if job.isRunning { job.terminate() }
                    finish("worker")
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
            for id in batch where ["progress", "queue"].contains(results[id]?.kind ?? "") {
                results[id] = Event(kind: "unknown", reason: reason ?? "worker")
            }
        }
        if let reason { error = explanation(reason) }
        worker = nil
        busy = false
        testing = false
    }
}
