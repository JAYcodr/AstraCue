import SwiftUI

struct ObservationReport: Decodable, Sendable {
    struct Metric: Decodable {
        let N: Int
        let Median, P95: Double?
        func display(_ divisor: Double = 1, high: Bool = false) -> String {
            guard let value = high ? P95 : Median else { return "—" }
            return String(format: divisor == 1 ? "%.1f" : "%.2f", value / divisor)
        }
    }

    struct Row: Decodable {
        let Model: String
        let OK, Failed, Canceled, Retried: Int
        let First, Duration, Speed: Metric
        var count: Int { OK + Failed }
        var rate: String { count == 0 ? "—" : String(format: "%.1f%%", 100 * Double(OK) / Double(count)) }
    }

    let Trend: [Int]
    let Failures: [String:Int]
    let Total: Row
    let Models: [Row]
    let Skipped: Int
    enum Failure: Error { case missing, unavailable }

    static func read(_ range: ClosedRange<Date>) async throws -> Self {
        let process = Process(), pipe = Pipe()
        process.executableURL = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("astra-check")
        // The helper takes a half-open millisecond interval, including yesterday up to midnight.
        process.arguments = ["observatory", String(Int64(range.lowerBound.timeIntervalSince1970 * 1000)),
                             String(Int64(range.upperBound.timeIntervalSince1970 * 1000) + 1)]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        if process.terminationStatus == 2 { throw Failure.missing }
        guard process.terminationStatus == 0 else { throw Failure.unavailable }
        return try JSONDecoder().decode(Self.self, from: data)
    }
}

struct ObservatoryDashboard: View {
    @State private var period = PulsePeriod.today
    @State private var refresh = Date()
    @State private var report: ObservationReport?
    @State private var warning: String?
    @State private var range = PulsePeriod.today.range(at: Date())

    private func metric(_ title: String, _ value: String, _ caption: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).foregroundStyle(.secondary)
            if MatrixText.supports(value) && value.count <= 8 {
                MatrixText(word: value, pitch: min(3.1, 19 / CGFloat(max(1, value.count))))
                    .foregroundStyle(Face.orange).frame(height: 24)
            } else {
                Text(value).monospacedDigit().foregroundStyle(Face.orange).frame(height: 24)
            }
            Text(caption).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
            .dashboardCard()
    }

    private func reading(_ value: ObservationReport.Metric, seconds: Bool = true) -> some View {
        VStack(alignment: .trailing) {
            Text(value.display(seconds ? 1000 : 1))
            Text(value.display(seconds ? 1000 : 1, high: true)).foregroundStyle(Face.orange)
            Text("\(value.N) 条").foregroundStyle(.secondary).font(.caption)
        }
    }

    private func results(_ data: ObservationReport) -> some View {
        let all = data.Total
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                metric("成功率", all.rate, "\(all.OK) 成功 · \(all.Failed) 失败")
                metric("记录到重试", "\(all.Retried)", "共 \(all.count) 条非取消请求")
                metric("首个 token · 秒", all.First.display(1000), "\(all.First.N) 条有效样本")
                metric("总耗时 · 秒", all.Duration.display(1000), "\(all.Duration.N) 条有效样本")
                metric("输出 · tok/s", all.Speed.display(), "\(all.Speed.N) 条有效样本")
            }
            HStack(spacing: 8) {
                Text("请求趋势").foregroundStyle(.secondary)
                let peak = max(1, data.Trend.max() ?? 0)
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(data.Trend.indices, id: \.self) { index in
                        let count = data.Trend[index]
                        let start = range.lowerBound.addingTimeInterval(range.upperBound.timeIntervalSince(range.lowerBound) * Double(index) / Double(data.Trend.count))
                        Rectangle().fill(count == 0 ? Face.dim : Face.orange)
                            .frame(width: 12, height: max(1, 26 * CGFloat(count) / CGFloat(peak)))
                            .help(start.formatted() + " 起 · \(count) 次")
                            .accessibilityLabel(start.formatted() + " 起 \(count) 次")
                    }
                }.frame(height: 26, alignment: .bottom)
                Spacer()
                Text(data.Failures.isEmpty ? "无失败" : data.Failures.keys.sorted().map { $0 + " " + String(data.Failures[$0] ?? 0) }.joined(separator: " · "))
                    .foregroundStyle(Face.dim)
            }.font(.caption)
            HStack {
                Text("按模型 · P50 / P95 / 样本数").font(.headline)
                Spacer()
                Text("取消 \(all.Canceled) 条 · 全文件跳过 \(data.Skipped) 条无效记录").foregroundStyle(.secondary)
            }
            ScrollView {
                Grid(alignment: .trailing, horizontalSpacing: 18, verticalSpacing: 10) {
                    GridRow {
                        Text("模型").frame(maxWidth: .infinity, alignment: .leading)
                        ForEach(["请求", "失败", "成功率", "重试", "取消", "首个 token (秒)", "耗时 (秒)", "tok/s"], id: \.self) { Text($0) }
                    }.foregroundStyle(.secondary)
                    ForEach(data.Models, id: \.Model) { row in
                        Divider()
                        GridRow {
                            Text(row.Model).lineLimit(1).truncationMode(.middle)
                                .frame(maxWidth: .infinity, alignment: .leading).help(row.Model)
                            Text("\(row.count)")
                            Text("\(row.Failed)").foregroundStyle(row.Failed > 0 ? Face.bad : Face.dim)
                            Text(row.rate)
                            Text("\(row.Retried)")
                            Text("\(row.Canceled)")
                            reading(row.First)
                            reading(row.Duration)
                            reading(row.Speed, seconds: false)
                        }
                    }
                }.monospacedDigit().padding(12).dashboardCard()
                if data.Models.isEmpty { Text("此时段没有可统计的网关请求").padding(32) }
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                DashboardTitle(title: "网关观测", symbol: .scope, word: "SCOPE")
                Spacer()
                PeriodPicker(period: $period).frame(width: 300)
                Button { refresh = Date() } label: { HStack { Pixel(.refresh); Text("刷新") } }
                    .disabled(report == nil && warning == nil)
            }
            Text(range.lowerBound.formatted() + " – " + range.upperBound.formatted() + "  ·  本机 Magpie 网关").foregroundStyle(.secondary)
            if let report { results(report) }
            else if let warning { Text(warning).foregroundStyle(.orange) }
            else { ProgressView("正在读取本机用量日志…").frame(maxWidth: .infinity) }
            Spacer(minLength: 0)
            Divider()
            Text("成功率按非取消终态计算。重试只统计明确记录多次尝试的请求。趋势按时段等分 12 段。上方指标取成功样本中位数，缺失值以 — 表示。\n仅读取 ~/.config/magpie/usage.jsonl，包含经过网关的检测流量。不会发起模型请求或保存正文。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.padding(20).frame(width: 820, height: 510).dashboard()
        .onChange(of: period) { refresh = Date() }
        .task(id: refresh) {
            report = nil
            warning = nil
            range = period.range(at: Date())
            do {
                let next = try await ObservationReport.read(range)
                if !Task.isCancelled { report = next }
            } catch {
                if !Task.isCancelled {
                    warning = error as? ObservationReport.Failure == .missing
                        ? "未找到用量日志。请确认本机 Magpie 已记录网关请求。"
                        : "无法读取用量日志，请检查文件权限和日志格式后刷新。"
                }
            }
        }
    }
}
