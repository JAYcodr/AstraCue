import Foundation

@main
struct DotScorerTests {
    static func main() {
        func profile(_ first: Int) -> [Double] {
            var p = Array(repeating: 0.00001, count: 355)
            for i in first..<(first + 4) { p[i] = (1 - 351 * 0.00001) / 4 }
            return p
        }
        let uniform = Array(repeating: 1.0 / 355, count: 355)
        let scorer = DotScorer(profiles: ["demo": profile(0), "other": profile(8), "flat": uniform])
        let numbers = Array(repeating: "1,3,2,4", count: 20).joined(separator: ",")
        let a = "=== Q01 | demo ===\n好的，以下是 80 个 1 到 355 的整数：\n" + numbers
        let b = "**=== Q02 | demo ===**\n1 到 355\n共 80 个数\n" + numbers
        let raw = a + "\n" + b
        let r = scorer.parseAndScore(raw)[0]
        precondition(r.validCount == 160 && r.statusKind == "match" && r.topCandidates.count == 3)
        precondition(abs(r.topCandidates.reduce(0) { $0 + $1.weight } - 1) < 1e-9)
        precondition(DotScorer.numbers("以下是 3 个数：1,2,3") == [1,2,3])
        func sequence(_ step: Int) -> String {
            (0..<80).map { String(($0 * step) % 355 + 1) }.joined(separator: ",")
        }
        let bad = """
        ```text
        === Q03 | demo ===
        \(sequence(1))
        ```
        `=== Q04 | demo ===`
        \(sequence(354))
        ```=== Q05 | demo ===```
        \(sequence(73))
        === Q06 | demo ===
        Agent errored: fixture
        """
        let excluded = scorer.parseAndScore(raw + "\n" + bad)[0]
        let report = DotScorer.reportText(for: [excluded])
        precondition(excluded.errors.count == 4 && excluded.questionCount == 2)
        for token in ["+1", "-1", "+73 mod 355", "Q06", "flat", "ΔLL"] {
            precondition(report.contains(token), token)
        }
        let merged = DotScorer.merging(raw, "=== Q01 | demo ===\n9\n=== Q01 | other ===\n" + numbers)!
        let updated = scorer.parseAndScore(merged)
        precondition(updated.count == 2 && updated[0].validCount == 80 && updated[0].errors.count == 1)
        precondition(DotScorer.merging(raw, "invalid") == nil)
        let tie = DotScorer(profiles: ["a": profile(0), "b": profile(0)]).parseAndScore(raw)[0]
        let low = DotScorer(profiles: ["a": uniform, "b": profile(8)]).parseAndScore(raw)[0]
        precondition(tie.margin == 0 && tie.statusKind == "unknown" && tie.topCandidates[0].cosine > 0.9)
        precondition(low.margin > 0.01 && low.topCandidates[0].cosine < 0.6 && low.statusKind == "unknown")
        precondition(!DotScorer.reportText(for: [tie, low]).contains("100%"))
        for preset in DotPreset.allCases {
            for n in [2, 3] {
                let prompt = preset.buildPrompt(questions: n)
                let tasks = prompt.matches(of: /--- (Q\d+) -> 指定模型：([^ ]+) ---/)
                let groups = Dictionary(grouping: tasks, by: { String($0.2) })
                precondition(groups.count == (preset == .all ? 9 : 3))
                precondition(groups.values.allSatisfy { $0.count == n })
                precondition(Set(tasks.map { String($0.1) }).count == tasks.count)
            }
        }
        print("DotScorer OK: Markdown, Chinese preambles, 4 exclusions, merge, cosine/margin, report, 8 prompts")
    }
}
