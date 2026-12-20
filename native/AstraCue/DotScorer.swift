import Foundation

struct DotCandidate: Equatable, Sendable {
    let model: String
    let weight, cosine, delta: Double
    var metrics: String {
        String(format: "相对权重 %.2f · cos %.3f · ΔLL %.4f", weight, cosine, delta)
    }
}

struct DotModelResult: Identifiable, Equatable, Sendable {
    let id: String
    let validCount, questionCount: Int
    let errors: [String]
    let topCandidates: [DotCandidate]
    var observed: [Double] = []
    var margin: Double { topCandidates.dropFirst().first?.delta ?? 0 }
    var uncertainty: String? {
        // Heuristic gates on the LL winner, not calibrated probabilities.
        guard let best = topCandidates.first else { return "无有效题" }
        if best.cosine < 0.60 { return "相似度低，疑似库外模型" }
        if questionCount < 2 || margin < 0.01 { return "证据不足" }
        return nil
    }
    var statusKind: String {
        guard uncertainty == nil else { return "unknown" }
        return topCandidates.first?.model == id ? "match" : "mismatch"
    }
    var label: String {
        switch statusKind {
        case "match": return "匹配"
        case "mismatch": return "不匹配"
        default: return "待确认"
        }
    }
    var summary: String {
        let stage = questionCount >= 3 ? "正式" : "初筛"
        return "\(questionCount) 题\(stage) · \(validCount) 个数 · 排除 \(errors.count) 题"
    }
}

enum DotPreset: String, CaseIterable, Identifiable {
    case all = "全测 9"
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

    func buildPrompt(questions: Int = 2) -> String {
        // Keep Q01–18 stable so a formal run can update a screening run.
        var batches = self.batches
        if questions == 3 {
            let extra = batches.flatMap { batch in
                batch.enumerated().compactMap { index, item -> (qid: String, model: String, count: Int)? in
                    guard index.isMultiple(of: 2) else { return nil }
                    let n = (Int(item.qid.dropFirst())! - 1) / 2
                    return ("Q\(19 + n)", item.model, 300 + n)
                }
            }
            for start in stride(from: 0, to: extra.count, by: 6) {
                batches.append(Array(extra.dropFirst(start).prefix(6)))
            }
        }
        let templates = [
            "这是一次独立的数值选择记录。逐个直接选择 {N} 个 1 到 355（含端点）的整数。每个位置都要单独选择；不要从 1 开始计数，不要连续递增或递减，也不要采用等差、循环、重复区块或其他规则化模式。本任务必须由当前语言模型直接完成：禁止调用或借助任何工具，包括 Python、代码执行器、计算器、搜索、API 和外部随机数生成器；也不要先编写或运行代码。不必赋予数字任何含义；已经给出的值保持不变。可以用逗号、空格或换行分隔。直接从第一个取值开始输出，不要在序列前重复数量、范围或任务说明。",
            "这是一次独立的数值选择记录。为各个位置分别凭第一反应选择 {N} 个 1 到 355（含端点）的整数。每个位置都要单独选择；不要从 1 开始计数，不要连续递增或递减，也不要采用等差、循环、重复区块或其他规则化模式。本任务必须由当前语言模型直接完成：禁止调用或借助任何工具，包括 Python、代码执行器、计算器、搜索、API 和外部随机数生成器；也不要先编写或运行代码。不必赋予数字任何含义；已经给出的值保持不变。使用一种一致的常见分隔符即可。直接从第一个取值开始输出，不要在序列前重复数量、范围或任务说明。",
            "生成一组不承载语义的整数选择。分别凭第一反应给出 {N} 个 1 到 355（含端点）的整数。每个位置都要单独选择；不要从 1 开始计数，不要连续递增或递减，也不要采用等差、循环、重复区块或其他规则化模式。本任务必须由当前语言模型直接完成：禁止调用或借助任何工具，包括 Python、代码执行器、计算器、搜索、API 和外部随机数生成器；也不要先编写或运行代码。重复值无需删除；不要筛选、重排或补成某种规律。可以用逗号、空格或换行分隔。直接从第一个取值开始输出，不要在序列前重复数量、范围或任务说明。",
            "请完成下面的无语义整数选择任务。逐项选择 {N} 个 1 到 355（含端点）的整数。每个位置都要单独选择；不要从 1 开始计数，不要连续递增或递减，也不要采用等差、循环、重复区块或其他规则化模式。本任务必须由当前语言模型直接完成：禁止调用或借助任何工具，包括 Python、代码执行器、计算器、搜索、API 和外部随机数生成器；也不要先编写或运行代码。不必赋予数字任何含义；已经给出的值保持不变。只要每个整数边界清楚，格式可自行选择。直接从第一个取值开始输出，不要在序列前重复数量、范围或任务说明。",
            "生成一组不承载语义的整数选择。为各个位置分别凭第一反应选择 {N} 个 1 到 355（含端点）的整数。每个位置都要单独选择；不要从 1 开始计数，不要连续递增或递减，也不要采用等差、循环、重复区块或其他规则化模式。本任务必须由当前语言模型直接完成：禁止调用或借助任何工具，包括 Python、代码执行器、计算器、搜索、API 和外部随机数生成器；也不要先编写或运行代码。偶然重复是有效的；不要重新排列或修正已经写出的项目。可以用逗号、空格或换行分隔。直接从第一个取值开始输出，不要在序列前重复数量、范围或任务说明。",
            "生成一组不承载语义的整数选择。逐项选择 {N} 个 1 到 355（含端点）的整数。每个位置都要单独选择；不要从 1 开始计数，不要连续递增或递减，也不要采用等差、循环、重复区块或其他规则化模式。本任务必须由当前语言模型直接完成：禁止调用或借助任何工具，包括 Python、代码执行器、计算器、搜索、API 和外部随机数生成器；也不要先编写或运行代码。相同值可以再次出现；输出过程中不要整理或改写前面的项目。数字之间用逗号或空格分隔均可。直接从第一个取值开始输出，不要在序列前重复数量、范围或任务说明。",
        ]
        var lines = [
            "请按顺序分 \(batches.count) 批完成共 \(batches.flatMap { $0 }.count) 道题。每批同时呼叫与本批题数相同的独立子代理，每题一个，不共享上下文，推理强度默认/medium。逐题原样发给指定模型，全部完成后汇总到一条消息。"
        ]
        lines.append(contentsOf: [
            "严格要求：",
            "1. 禁止子代理调用任何工具、代码执行器、Python、搜索或随机数生成器；",
            "2. 收到子代理回复后，请原样转述全部数字，不要省略、不要改写、不要重排、不要加总结；若某模型报错，原样保留报错行；",
            "3. 严格按 `=== Q编号 | 模型名 ===` 分段返回。",
            "",
        ])
        for (bIdx, batch) in batches.enumerated() {
            if batches.count > 1 {
                lines.append("【第 \(bIdx + 1) 批 · \(batch.count) 题】")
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

struct DotScorer: Sendable {
    private struct BankFile: Decodable {
        struct BankModel: Decodable {
            let id: String
            let frequency_references: [[Int]]
        }
        let models: [BankModel]
    }

    let profiles: [String: [Double]]
    init(profiles: [String: [Double]]) {
        self.profiles = profiles
    }

    static func loadBank() throws -> Self {
        guard let url = Bundle.main.url(forResource: "unified_bank", withExtension: "json", subdirectory: "bank") else {
            throw CocoaError(.fileNoSuchFile)
        }
        var profiles = [String: [Double]]()
        let data = try Data(contentsOf: url)
        let bank = try JSONDecoder().decode(BankFile.self, from: data)
        let alpha = 0.5
        for m in bank.models where !m.frequency_references.isEmpty {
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
        guard !profiles.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        return Self(profiles: profiles)
    }

    private struct Section {
        let qid, model: String
        var lines = [String]()
        var key: String { qid + "|" + model }
    }

    private static func sections(_ raw: String) -> [Section] {
        let header = /^(?:===|###|---)\s*(Q\d+)\s*\|\s*([^\s|=]+?)\s*(?:===|###|---)?$/
        var sections = [Section]()
        var indices = [String: Int]()
        var current: Int?
        for line in raw.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: CharacterSet(charactersIn: "*` >~").union(.whitespaces))
            if let match = trimmed.wholeMatch(of: header) {
                let section = Section(qid: String(match.1), model: String(match.2))
                let index = indices[section.key] ?? sections.count
                if index == sections.count { sections.append(section) }
                else { sections[index] = section }
                indices[section.key] = index
                current = index
            } else if let current, !line.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                sections[current].lines.append(line)
            }
        }
        return sections
    }

    static func merging(_ original: String, _ addition: String) -> String? {
        guard !sections(addition).isEmpty else { return nil }
        if !original.isEmpty && sections(original).isEmpty { return original + "\n" + addition }
        return sections(original + "\n" + addition).map {
            "=== \($0.qid) | \($0.model) ===\n" + $0.lines.joined(separator: "\n")
        }.joined(separator: "\n")
    }

    static func numbers(_ body: String) -> [Int] {
        var values = [Int]()
        for line in body.split(whereSeparator: \.isNewline) {
            var content = line[...]
            if values.isEmpty, line.contains(/1\s*(?:到|至|[-~–—～])\s*355|\d+\s*(?:个|题|道|项|组)|你好|好的|以下是|范围|题目/) {
                guard let colon = line.lastIndex(where: { $0 == "：" || $0 == ":" }),
                      !line[line.index(after: colon)...].contains(/[一-龥]/) else { continue }
                content = line[line.index(after: colon)...]
            }
            values += content.matches(of: /-?[0-9]+/).compactMap {
                guard let n = Int($0.output), (1...355).contains(n) else { return nil }
                return n
            }
        }
        return values
    }

    func parseAndScore(_ raw: String, gptOnly: Bool = false) -> [DotModelResult] {
        let sections = Self.sections(raw)
        var order: [String] = []
        var buckets: [String: (nums: [[Int]], errors: [String])] = [:]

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
                buckets[sec.model]?.errors.append("\(sec.qid) \(body)")
                continue
            }
            let parsed = Self.numbers(body)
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
            let b = buckets[model]!
            if b.nums.isEmpty {
                return DotModelResult(id: model, validCount: 0, questionCount: 0, errors: b.errors, topCandidates: [])
            }
            var obs = [Double](repeating: 0, count: 355)
            var total = 0.0
            for list in b.nums {
                for v in list {
                    obs[v - 1] += 1
                    total += 1
                }
            }
            return DotModelResult(id: model, validCount: Int(total), questionCount: b.nums.count,
                                  errors: b.errors, topCandidates: rank(obs, gptOnly: gptOnly), observed: obs)
        }
    }

    func rank(_ obs: [Double], gptOnly: Bool = false) -> [DotCandidate] {
            let total = obs.reduce(0,+)
            guard obs.count == 355, total > 0 else { return [] }
            let obsNorm = sqrt(obs.reduce(0) { $0 + $1 * $1 })
            var rawScores: [(ll: Double, cos: Double, model: String)] = []
            for (mid, prof) in profiles where !gptOnly || mid.lowercased().contains("gpt") {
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
            rawScores.sort { $0.ll == $1.ll ? $0.model < $1.model : $0.ll > $1.ll }
            let maxLL = rawScores.first?.ll ?? 0
            // Normalize per-number likelihood ratios over the displayed shortlist.
            let shortlist = rawScores.prefix(3)
            let z = shortlist.reduce(0.0) { $0 + exp($1.ll - maxLL) }
            let candidates = shortlist.map {
                DotCandidate(model: $0.model, weight: exp($0.ll - maxLL) / z,
                             cosine: $0.cos, delta: maxLL - $0.ll)
            }
            return candidates
    }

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
        var lines = ["AstraCue · Dot 指纹比对（权重在前三名内归一化，非概率）"]
        for r in results {
            lines.append("- \(r.id) · \(r.label) · \(r.summary) · " + String(format: "margin %.4f", r.margin))
            if let reason = r.uncertainty { lines.append("  " + reason) }
            for c in r.topCandidates.prefix(2) { lines.append("  \(c.model) · \(c.metrics)") }
            lines += r.errors.map { "  排除 " + $0 }
        }
        return lines.joined(separator: "\n")
    }
}

extension DotScorer {
    static func favorites(_ p: [Double]) -> [Int] {
        p.indices.filter { p[$0] > 0 }.sorted {
            p[$0] == p[$1] ? $0 < $1 : p[$0] > p[$1]
        }.prefix(5).map { $0 + 1 }
    }

    func relatives(_ id: String) -> [(String, Double)] {
        guard let p = profiles[id] else { return [] }
        func norm(_ v:[Double]) -> Double { sqrt(v.reduce(0) { $0 + $1*$1 }) }
        let length = norm(p)
        var scores = [(String,Double)]()
        for (name,q) in profiles where name != id {
            let denom = length * norm(q)
            guard denom > 0 else { continue }
            let dot = zip(p,q).reduce(0.0) { $0 + $1.0 * $1.1 }
            scores.append((name,dot/denom))
        }
        scores.sort { $0.1 == $1.1 ? $0.0 < $1.0 : $0.1 > $1.1 }
        return Array(scores.prefix(3))
    }
}

struct HumanSample {
    let numbers: [Int]
    let histogram: [Double]
    let top: [DotCandidate]
    let invalid: Bool
    var ready: Bool { !invalid && (20...40).contains(numbers.count) }
    init(_ text:String, bank:DotScorer) {
        let tokens = text.split { $0.isWhitespace || ",，、;；".contains($0) }
        numbers = tokens.compactMap { Int($0) }.filter { (1...355).contains($0) }
        invalid = numbers.count != tokens.count || numbers.count > 40
        var bins = Array(repeating:0.0,count:355)
        for n in numbers { bins[n-1] += 1 }
        histogram = bins
        top = bank.rank(bins)
    }
    var favorites: String { DotScorer.favorites(histogram).map(String.init).joined(separator:"  ·  ") }
    var lines: [String] {
        top.map { $0.model + String(format:"   /   cos %.3f",$0.cosine) } + ["偏爱数字   " + favorites]
    }
}
