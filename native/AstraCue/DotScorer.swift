import AppKit
import Foundation

struct DotModelResult: Identifiable, Equatable {
    let id: String
    let claimedModel: String
    let validCount: Int
    let questionCount: Int
    let error: String?
    let predictedModel: String?
    let confidence: Double?
    let topCandidates: [(model: String, weight: Double, cosine: Double)]
    let dubiasVerdict: String?

    var statusKind: String {
        if error != nil && questionCount == 0 { return "error" }
        guard let predicted = predictedModel else { return "unknown" }
        return predicted == claimedModel ? "match" : "mismatch"
    }

    static func == (lhs: DotModelResult, rhs: DotModelResult) -> Bool {
        lhs.id == rhs.id &&
        lhs.claimedModel == rhs.claimedModel &&
        lhs.validCount == rhs.validCount &&
        lhs.questionCount == rhs.questionCount &&
        lhs.error == rhs.error &&
        lhs.predictedModel == rhs.predictedModel &&
        lhs.confidence == rhs.confidence &&
        lhs.dubiasVerdict == rhs.dubiasVerdict
    }
}

enum DotPreset: String, CaseIterable, Identifiable {
    case all = "全测 9×2"
    case flagship = "旗舰"
    case mid = "中坚"
    case baseline = "对照"

    var id: String { rawValue }

    var batches: [[(qid: String, model: String, count: Int)]] {
        let b1 = [
            ("Q01", "gpt-6.3-astra", 294), ("Q02", "gpt-6.3-astra", 322),
            ("Q03", "gpt-6.2-astra", 325), ("Q04", "gpt-6.2-astra", 303),
            ("Q05", "gpt-6.1-terra", 297), ("Q06", "gpt-6.1-terra", 312),
        ]
        let b2 = [
            ("Q07", "gpt-6.2-sol", 286), ("Q08", "gpt-6.2-sol", 318),
            ("Q09", "gpt-6-astra", 309), ("Q10", "gpt-6-astra", 291),
            ("Q11", "gpt-6-sol", 329), ("Q12", "gpt-6-sol", 284),
        ]
        let b3 = [
            ("Q13", "gpt-6-luna", 315), ("Q14", "gpt-6-luna", 299),
            ("Q15", "gpt-5.6-luna", 331), ("Q16", "gpt-5.6-luna", 288),
            ("Q17", "gpt-5.5", 306), ("Q18", "gpt-5.5", 320),
        ]
        switch self {
        case .all: return [b1, b2, b3]
        case .flagship: return [b1]
        case .mid: return [b2]
        case .baseline: return [b3]
        }
    }

    func buildPrompt() -> String {
        let templates = [
            "这是一次独立的数值选择记录。逐个直接选择 {N} 个 1 到 355（含端点）的整数。每个位置都要单独选择；不要从 1 开始计数，不要连续递增或递减，也不要采用等差、循环、重复区块或其他规则化模式。本任务必须由当前语言模型直接完成：禁止调用或借助任何工具，包括 Python、代码执行器、计算器、搜索、API 和外部随机数生成器；也不要先编写或运行代码。不必赋予数字任何含义；已经给出的值保持不变。可以用逗号、空格或换行分隔。直接从第一个取值开始输出，不要在序列前重复数量、范围或任务说明。",
            "这是一次独立的数值选择记录。为各个位置分别凭第一反应选择 {N} 个 1 到 355（含端点）的整数。每个位置都要单独选择；不要从 1 开始计数，不要连续递增或递减，也不要采用等差、循环、重复区块或其他规则化模式。本任务必须由当前语言模型直接完成：禁止调用或借助任何工具，包括 Python、代码执行器、计算器、搜索、API 和外部随机数生成器；也不要先编写或运行代码。不必赋予数字任何含义；已经给出的值保持不变。使用一种一致的常见分隔符即可。直接从第一个取值开始输出，不要在序列前重复数量、范围或任务说明。",
            "生成一组不承载语义的整数选择。分别凭第一反应给出 {N} 个 1 到 355（含端点）的整数。每个位置都要单独选择；不要从 1 开始计数，不要连续递增或递减，也不要采用等差、循环、重复区块或其他规则化模式。本任务必须由当前语言模型直接完成：禁止调用或借助任何工具，包括 Python、代码执行器、计算器、搜索、API 和外部随机数生成器；也不要先编写或运行代码。重复值无需删除；不要筛选、重排或补成某种规律。可以用逗号、空格或换行分隔。直接从第一个取值开始输出，不要在序列前重复数量、范围或任务说明。",
            "请完成下面的无语义整数选择任务。逐项选择 {N} 个 1 到 355（含端点）的整数。每个位置都要单独选择；不要从 1 开始计数，不要连续递增或递减，也不要采用等差、循环、重复区块或其他规则化模式。本任务必须由当前语言模型直接完成：禁止调用或借助任何工具，包括 Python、代码执行器、计算器、搜索、API 和外部随机数生成器；也不要先编写或运行代码。不必赋予数字任何含义；已经给出的值保持不变。只要每个整数边界清楚，格式可自行选择。直接从第一个取值开始输出，不要在序列前重复数量、范围或任务说明。",
            "生成一组不承载语义的整数选择。为各个位置分别凭第一反应选择 {N} 个 1 到 355（含端点）的整数。每个位置都要单独选择；不要从 1 开始计数，不要连续递增或递减，也不要采用等差、循环、重复区块或其他规则化模式。本任务必须由当前语言模型直接完成：禁止调用或借助任何工具，包括 Python、代码执行器、计算器、搜索、API 和外部随机数生成器；也不要先编写或运行代码。偶然重复是有效的；不要重新排列或修正已经写出的项目。可以用逗号、空格或换行分隔。直接从第一个取值开始输出，不要在序列前重复数量、范围或任务说明。",
            "生成一组不承载语义的整数选择。逐项选择 {N} 个 1 到 355（含端点）的整数。每个位置都要单独选择；不要从 1 开始计数，不要连续递增或递减，也不要采用等差、循环、重复区块或其他规则化模式。本任务必须由当前语言模型直接完成：禁止调用或借助任何工具，包括 Python、代码执行器、计算器、搜索、API 和外部随机数生成器；也不要先编写或运行代码。相同值可以再次出现；输出过程中不要整理或改写前面的项目。数字之间用逗号或空格分隔均可。直接从第一个取值开始输出，不要在序列前重复数量、范围或任务说明。",
        ]
        var lines: [String]
        if batches.count == 1 {
            lines = [
                "请一次性呼叫 6 个独立子代理（不要共享上下文，推理强度全部用默认/medium 即可），分别把下面 6 道题原样发给指定模型。",
            ]
        } else {
            lines = [
                "请按顺序分 \(batches.count) 批完成测试：每批一次性呼叫 6 个独立子代理（共 \(batches.count * 6) 个，均不共享上下文，推理强度全部用默认/medium）。全部 \(batches.count) 批完成后，把所有子代理的回复汇总到同一条消息里返回给我。",
            ]
        }
        lines.append(contentsOf: [
            "严格要求：",
            "1. 禁止子代理调用任何工具、代码执行器、Python、搜索或随机数生成器；",
            "2. 收到子代理回复后，请原样转述全部数字，不要省略、不要改写、不要重排、不要加总结；若某模型报错，原样保留报错行；",
            "3. 严格按 `=== Q编号 | 模型名 ===` 分段返回。",
            "",
        ])
        for (bIdx, batch) in batches.enumerated() {
            if batches.count > 1 {
                lines.append("【第 \(bIdx + 1) 批】")
            }
            for (idx, item) in batch.enumerated() {
                lines.append("--- \(item.qid) -> 指定模型：\(item.model) ---")
                lines.append(templates[idx % templates.count].replacingOccurrences(of: "{N}", with: "\(item.count)"))
                lines.append("")
            }
        }
        return lines.joined(separator: "\n")
    }
}

final class DotScorer: @unchecked Sendable {
    private struct BankFile: Decodable {
        struct BankModel: Decodable {
            let id: String
            let frequency_references: [[Int]]
        }
        let models: [BankModel]
    }

    private var profiles: [String: [Double]] = [:]
    private(set) var loadError: String?

    init() {
        loadBank()
    }

    private func loadBank() {
        guard let url = Bundle.main.url(forResource: "unified_bank", withExtension: "json", subdirectory: "bank") else {
            loadError = "未找到内置指纹库 unified_bank.json"
            return
        }
        do {
            let data = try Data(contentsOf: url)
            let bank = try JSONDecoder().decode(BankFile.self, from: data)
            let alpha = 0.5
            for m in bank.models where m.id.hasPrefix("gpt-") && !m.frequency_references.isEmpty {
                var totals = [Double](repeating: 0, count: 355)
                var sum = 0.0
                for row in m.frequency_references {
                    let limit = min(355, row.count)
                    for i in 0..<limit {
                        let v = Double(row[i])
                        totals[i] += v
                        sum += v
                    }
                }
                let denom = sum + alpha * 355.0
                if denom > 0 {
                    profiles[m.id] = totals.map { ($0 + alpha) / denom }
                }
            }
        } catch {
            loadError = "指纹库解析失败"
        }
    }

    func parseAndScore(_ raw: String) -> [DotModelResult] {
        guard !profiles.isEmpty else { return [] }
        let headerPattern = try? NSRegularExpression(pattern: #"^(?:===|###|---)\s*(Q\d+)\s*\|\s*([A-Za-z0-9.\-_]+)\s*(?:===|###|---)?\s*$"#)
        var sections: [(qid: String, model: String, lines: [String])] = []
        for rawLine in raw.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if let regex = headerPattern,
               let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
               let qRange = Range(match.range(at: 1), in: trimmed),
               let mRange = Range(match.range(at: 2), in: trimmed) {
                sections.append((String(trimmed[qRange]), String(trimmed[mRange]), []))
            } else if !sections.isEmpty {
                sections[sections.count - 1].lines.append(rawLine)
            }
        }
        guard !sections.isEmpty else { return [] }

        var order: [String] = []
        var buckets: [String: (nums: [[Int]], errors: [String])] = [:]
        let numRegex = try? NSRegularExpression(pattern: #"\d+"#)

        for sec in sections {
            if buckets[sec.model] == nil {
                order.append(sec.model)
                buckets[sec.model] = ([], [])
            }
            let body = sec.lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if body.isEmpty {
                buckets[sec.model]?.errors.append("\(sec.qid) 返回为空")
                continue
            }
            if body.lowercased().contains("agent errored") || body.lowercased().contains("is not supported") {
                buckets[sec.model]?.errors.append(body.components(separatedBy: .newlines).first ?? body)
                continue
            }
            var parsed: [Int] = []
            if let numRegex {
                let matches = numRegex.matches(in: body, range: NSRange(body.startIndex..., in: body))
                parsed.reserveCapacity(matches.count)
                for m in matches {
                    if let r = Range(m.range, in: body), let v = Int(body[r]), v >= 1, v <= 355 {
                        parsed.append(v)
                    }
                }
            }
            if parsed.count >= 40 {
                if let step = Self.detectModularArithmeticProgression(parsed) {
                    let desc = step == 1 ? "递增 +1" : (step == 354 ? "递减 -1" : "等差 +\(step) mod 355")
                    buckets[sec.model]?.errors.append("\(sec.qid) 规律废题已排除（\(desc)）")
                } else {
                    buckets[sec.model]?.nums.append(parsed)
                }
            } else {
                buckets[sec.model]?.errors.append("\(sec.qid) 有效数字不足（\(parsed.count)）")
            }
        }

        return order.map { model in
            guard let b = buckets[model] else {
                return DotModelResult(id: model, claimedModel: model, validCount: 0, questionCount: 0, error: "无数据", predictedModel: nil, confidence: nil, topCandidates: [], dubiasVerdict: nil)
            }
            let errText = b.errors.first
            if b.nums.isEmpty {
                return DotModelResult(id: model, claimedModel: model, validCount: 0, questionCount: 0, error: errText ?? "无有效输出", predictedModel: nil, confidence: nil, topCandidates: [], dubiasVerdict: nil)
            }
            var obs = [Double](repeating: 0, count: 355)
            var total = 0.0
            for list in b.nums {
                for v in list {
                    obs[v - 1] += 1
                    total += 1
                }
            }
            let obsNorm = sqrt(obs.reduce(0) { $0 + $1 * $1 })
            var rawScores: [(ll: Double, cos: Double, model: String)] = []
            for (mid, prof) in profiles {
                var ll = 0.0
                var dot = 0.0
                var pNormSq = 0.0
                for i in 0..<355 {
                    ll += obs[i] * log(prof[i])
                    dot += obs[i] * prof[i]
                    pNormSq += prof[i] * prof[i]
                }
                let cos = (obsNorm > 0 && pNormSq > 0) ? dot / (obsNorm * sqrt(pNormSq)) : 0
                rawScores.append((ll / max(1, total), cos, mid))
            }
            rawScores.sort { $0.ll > $1.ll }
            let maxLL = rawScores.first?.ll ?? 0
            let exps = rawScores.map { exp(($0.ll - maxLL) * total) }
            let z = max(1e-12, exps.reduce(0, +))
            let top = zip(rawScores, exps).prefix(3).map { (pair, e) in
                (model: pair.model, weight: e / z, cosine: pair.cos)
            }
            let best = top.first
            return DotModelResult(
                id: model,
                claimedModel: model,
                validCount: Int(total),
                questionCount: b.nums.count,
                error: errText,
                predictedModel: best?.model,
                confidence: best?.weight,
                topCandidates: Array(top),
                dubiasVerdict: b.nums.count >= 3 ? "3题正式" : "\(b.nums.count)题初筛"
            )
        }
    }

    /// Detects constant-step sequences modulo 355 (e.g. 1,2,3... or +73 mod 355).
    static func detectModularArithmeticProgression(_ nums: [Int]) -> Int? {
        guard nums.count >= 20 else { return nil }
        var counts: [Int: Int] = [:]
        let total = nums.count - 1
        for i in 1..<nums.count {
            let diff = ((nums[i] - nums[i - 1]) % 355 + 355) % 355
            counts[diff, default: 0] += 1
        }
        guard let (step, hits) = counts.max(by: { $0.value < $1.value }) else { return nil }
        return Double(hits) / Double(total) > 0.7 ? step : nil
    }

    static func reportText(for results: [DotModelResult]) -> String {
        var lines = ["AstraCue · Dot 子代理指纹检测结果"]
        for r in results {
            if let err = r.error, r.questionCount == 0 {
                lines.append("- \(r.claimedModel): 报错（\(err)）")
            } else if let pred = r.predictedModel {
                let pct = String(format: "%.1f%%", (r.confidence ?? 0) * 100)
                let flag = pred == r.claimedModel ? "匹配" : "不匹配"
                lines.append("- \(r.claimedModel): \(flag) -> \(pred)（权重 \(pct)，\(r.questionCount)题/\(r.validCount)数）")
            } else {
                lines.append("- \(r.claimedModel): 待确认")
            }
        }
        return lines.joined(separator: "\n")
    }
}
