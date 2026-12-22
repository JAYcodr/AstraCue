import Foundation
import SQLite3
import SwiftUI

struct Observation: Codable, Identifiable {
    var id = UUID()
    let target: String
    let source: String
    let date: Date
    let event: Event
    let bank: String?

    var title: String {
        switch event.kind {
        case "match": return "匹配"
        case "mismatch": return "不匹配"
        default: return explanation(event.reason)
        }
    }
}

struct Episode {
    let start: Date
    var end: Date?

    // An inconclusive request neither starts nor closes an incident.
    static func latest(_ newestFirst: [Observation]) -> Episode? {
        var result: Episode?
        for row in newestFirst.reversed() {
            if row.event.kind == "mismatch", result == nil || result?.end != nil {
                result = Episode(start: row.date)
            } else if row.event.kind == "match", result?.end == nil {
                result?.end = row.date
            }
        }
        return result
    }
}

final class TimelineStore {
    enum Failure: Error { case database }
    private let db: OpaquePointer

    static func localPath() throws -> String {
        let directory = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true).appendingPathComponent("AstraCue")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        return directory.appendingPathComponent("Timeline.sqlite").path
    }

    init(path: String) throws {
        var handle: OpaquePointer?
        guard sqlite3_open(path, &handle) == SQLITE_OK, let handle else {
            sqlite3_close(handle)
            throw Failure.database
        }
        db = handle
        sqlite3_busy_timeout(db, 500)
        try execute("""
            CREATE TABLE IF NOT EXISTS checks(account TEXT NOT NULL, stamp REAL NOT NULL, payload BLOB NOT NULL);
            CREATE INDEX IF NOT EXISTS by_account ON checks(account, stamp DESC);
            CREATE INDEX IF NOT EXISTS by_stamp ON checks(stamp);
            CREATE TABLE IF NOT EXISTS imports(name TEXT PRIMARY KEY);
            """)
    }
    deinit { sqlite3_close(db) }

    private func execute(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw Failure.database }
    }

    func migrate(_ items: [(String, Observation)]) throws {
        try execute("BEGIN IMMEDIATE")
        do {
            try execute("INSERT OR IGNORE INTO imports VALUES ('defaults')")
            if sqlite3_changes(db) == 1 {
                for (account, item) in items { try append(item, for: account) }
            }
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    private func statement<T>(_ sql: String, account: String, body: (OpaquePointer) throws -> T) throws -> T {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw Failure.database }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_bind_text(stmt, 1, account, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK
        else { throw Failure.database }
        return try body(stmt)
    }

    func append(_ item: Observation, for account: String) throws {
        let data = try JSONEncoder().encode(item)
        try statement("INSERT INTO checks VALUES (?, ?, ?)", account: account) { stmt in
            try data.withUnsafeBytes { bytes in
                guard sqlite3_bind_double(stmt, 2, item.date.timeIntervalSince1970) == SQLITE_OK,
                      sqlite3_bind_blob(stmt, 3, bytes.baseAddress, Int32(bytes.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK,
                      sqlite3_step(stmt) == SQLITE_DONE else { throw Failure.database }
            }
        }
    }

    func rows(for account: String, limit: Int = -1, since: Date = .distantPast) throws -> [Observation] {
        try statement("SELECT payload FROM checks WHERE account=? AND stamp>=? ORDER BY stamp DESC, rowid DESC LIMIT \(limit)", account: account) { stmt in
            sqlite3_bind_double(stmt, 2, since.timeIntervalSince1970)
            var rows = [Observation]()
            let decoder = JSONDecoder()
            while true {
                switch sqlite3_step(stmt) {
                case SQLITE_DONE: return rows
                case SQLITE_ROW:
                    guard let bytes = sqlite3_column_blob(stmt, 0) else { throw Failure.database }
                    let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 0)))
                    rows.append(try decoder.decode(Observation.self, from: data))
                default: throw Failure.database
                }
            }
        }
    }
}

struct TimelineHistory {
    let entries: [Observation]
    let models: [String]
    let episodes: [String: Episode]

    init(_ rows: [Observation], target: String?) {
        let groups = Dictionary(grouping: rows, by: \.target)
        models = groups.keys.sorted()
        if let target, let selected = groups[target] {
            entries = selected
            episodes = Episode.latest(selected).map { [target: $0] } ?? [:]
        } else {
            entries = rows
            episodes = groups.compactMapValues(Episode.latest)
        }
    }
}

struct AccountTimelineView: View {
    @EnvironmentObject var m: Model
    @State private var browsing = false
    @State private var matrix = false
    @State private var query = ""
    @State private var rows = [Observation]()
    @State private var target: String?

    var body: some View {
        VStack(spacing: 12) {
            if let warning = m.storageWarning { Text(warning).foregroundStyle(.yellow) }
            let detailOpen = m.timelineAccount != nil
            ZStack(alignment: .top) {
                TimelineOverview(browse: { browsing = true }, showMatrix: { matrix = true })
                    .covered(detailOpen || browsing || matrix)
                if browsing || matrix {
                    VStack {
                        backButton
                        if matrix { ObservationMatrixView() } else { directory }
                    }.covered(detailOpen)
                }
                if let account = m.accounts.first(where: { $0.id == m.timelineAccount }) {
                    VStack { backButton; detail(account).id(account.id) }
                }
            }
        }
        .buttonStyle(.plain).frame(maxHeight: .infinity, alignment: .top)
        .animation(Dial.page, value: m.timelineAccount)
        .onAppear { reload(reset: true) }
        .onChange(of: m.timelineAccount) { reload(reset: true) }
        .onChange(of: m.timelineRevision) { reload(reset: false) }
        .onChange(of: m.accounts) {
            if let id = m.timelineAccount, !m.accounts.contains(where: { $0.id == id }) {
                m.timelineEvent = nil
                m.timelineAccount = nil
            }
        }
    }

    private var backButton: some View {
        HStack {
            Button {
                if m.timelineAccount != nil { m.timelineEvent = nil; m.timelineAccount = nil }
                else { browsing = false; matrix = false }
            } label: {
                Label(browsing && m.timelineAccount != nil ? "账号列表" : "时间线概览", systemImage: "chevron.left")
                    .foregroundStyle(Dial.orange)
            }.keyboardShortcut("[", modifiers: .command)
            Spacer()
        }
    }

    private func reload(reset: Bool) {
        guard let id = m.timelineAccount else { rows = []; return }
        rows = m.observations(id)
        if reset { target = nil }
    }

    private func star(_ a: Account) -> some View {
        Button { m.favorite(a.id) } label: {
            Image(systemName: m.favorites.contains(a.id) ? "star.fill" : "star")
                .foregroundStyle(Dial.orange).frame(width: 28, height: 32)
        }.help(m.favorites.contains(a.id) ? "取消收藏" : "收藏置顶")
    }

    private var directory: some View {
        let matches = m.search(query)
        return VStack {
            TextField(m.masked ? "搜索代号" : "搜索账号、代号或备注", text: $query)
                .faceField()
            ScrollView {
                LazyVStack(spacing: 6) {
                    if matches.isEmpty { Text("没有找到账号").padding() }
                    ForEach(matches) { a in
                        HStack {
                            star(a)
                            Button { m.timelineAccount = a.id } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(verbatim: m.displayName(for: a)).truncationMode(.middle)
                                        if !m.masked {
                                            Text([m.alias(a.id), m.notes[a.id] ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                                                .font(.caption).foregroundStyle(.secondary)
                                        }
                                    }.lineLimit(1)
                                    Spacer()

                                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                                }.contentShape(Rectangle())
                            }
                            HistoryTrail(rows: m.trails[a.id] ?? []) { row in
                                m.navigate(.timeline, account: a.id, event: row.id)
                            }
                        }.padding(9).dashboardCard()
                    }
                }
            }
        }
    }

    private func detail(_ a: Account) -> some View {
        let history = TimelineHistory(rows, target: target)
        let entries = history.entries
        let models = history.models
        let valid = entries.filter { ["match","mismatch"].contains($0.event.kind) }
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                star(a)
                Text(verbatim: m.displayName(for: a)).lineLimit(1).truncationMode(.middle)
                Spacer()
                if !m.masked { Text(m.alias(a.id)).font(.caption).foregroundStyle(.secondary) }
            }
            if !m.masked {
                TextField("本机备注", text: Binding(get: { m.notes[a.id] ?? "" },
                    set: { m.notes[a.id] = String($0.prefix(100)) })).faceField()
            }
            if models.count > 1 {
                let options: [String?] = [nil] + models
                let titles = ["全部模型"] + models
                let index = options.firstIndex(of: target) ?? 0
                HStack {
                    Text("筛选").foregroundStyle(.secondary)
                    MenuFace(title: titles[index])
                        .overlay {
                            CuePopup(titles: titles, selected: index) { target = options[$0] }
                        }
                        .hoverHelp("时间线模型", "仅筛选该账号已检测的模型，不改变主面板的检测目标。")
                }
            }
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text("匹配 \(valid.filter { $0.event.kind == "match" }.count) / \(valid.count) 次有效检测 · 待确认 \(entries.count - valid.count)")
                    Spacer()
                    HistoryTrail(rows: Array(entries.prefix(12))) { m.timelineEvent = $0.id }
                }
                ForEach(history.episodes.keys.sorted(), id: \.self) { model in
                    if let episode = history.episodes[model] {
                        if target == nil && models.count > 1 { Text(model).fontWeight(.medium) }
                        Text("最近异常  " + episode.start.formatted())
                        Text(episode.end.map { "重新匹配  " + $0.formatted() } ?? "尚未观察到重新匹配")
                            .foregroundStyle(episode.end == nil ? Dial.mismatch : Dial.match)
                    }
                }
            }.font(.callout).frame(maxWidth: .infinity, alignment: .leading)
                .padding(12).dashboardCard()
            let days = Dictionary(grouping: entries) { Calendar.current.startOfDay(for: $0.date) }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        if entries.isEmpty { Text("该账号暂无检测记录").foregroundStyle(.secondary) }
                        ForEach(days.keys.sorted(by: >), id: \.self) { day in
                            Text(day.formatted(date: .long, time: .omitted)).font(.headline).padding(.vertical, 6)
                            ForEach(days[day] ?? []) { row in
                                HStack(alignment: .top, spacing: 10) {
                                    let kind = row.event.kind
                                    MatrixMark(icon: kind == "match" ? .check : kind == "mismatch" ? .cross : .pending)
                                        .foregroundStyle(Dial.resultColor(kind))
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack {
                                            Text(row.target).fontWeight(.semibold)
                                            Text(row.title).font(.caption).foregroundStyle(Dial.resultColor(kind))
                                            Spacer()
                                            Text(row.source).font(.caption).foregroundStyle(.secondary)
                                        }
                                        if let candidate = row.event.prediction { Text("指纹识别为 \(candidate)").font(.caption) }
                                        DisclosureGroup("专业指标") {
                                            VStack(alignment: .leading, spacing: 4) {
                                                Text(row.event.scoreText)
                                                ForEach(Array((row.event.topCandidates ?? []).enumerated()), id: \.offset) { _, item in
                                                    Text(item.model + " · " + item.display + String(format: " · 原始分 %.4f", item.score))
                                                }
                                            }.frame(maxWidth: .infinity, alignment: .leading)
                                        }.font(.caption)
                                        Text(row.date.formatted(date: .numeric, time: .standard) + " · 库 " + (row.bank ?? "未知"))
                                            .font(.caption2).foregroundStyle(.secondary)
                                    }
                                }.padding(12).background(row.event.kind == "mismatch" ? Face.alert : Face.panel, in: Cut())
                                .overlay { if row.id == m.timelineEvent { Cut().stroke(Face.orange, lineWidth: 2) } }
                                .id(row.id)
                            }
                        }
                    }
                }.id(target)
                .task(id: m.timelineEvent) {
                    await Task.yield()
                    if let id = m.timelineEvent, !Task.isCancelled { proxy.scrollTo(id, anchor: .center) }
                }
            }
        }
    }
}

extension TimelineStore {
    // Look behind the interval for a decisive result, including across midnight or restart.
    func pulse(from start: Date, through end: Date) throws -> [PulseSample] {
        let sql = """
        SELECT c.account, c.stamp, json_extract(CAST(c.payload AS TEXT),'$.target') AS model,
               json_extract(CAST(c.payload AS TEXT),'$.event.kind') AS kind,
               json_extract(CAST(c.payload AS TEXT),'$.event.reason'),
               CASE WHEN json_extract(CAST(c.payload AS TEXT),'$.event.kind') IN ('match','mismatch') THEN (
                 SELECT json_extract(CAST(p.payload AS TEXT),'$.event.kind') FROM checks p
                 WHERE p.account=c.account AND p.stamp<=c.stamp
                   AND (p.stamp<c.stamp OR p.rowid<c.rowid)
                   AND json_extract(CAST(p.payload AS TEXT),'$.target')=json_extract(CAST(c.payload AS TEXT),'$.target')
                   AND json_extract(CAST(p.payload AS TEXT),'$.event.kind') IN ('match','mismatch')
                 ORDER BY p.stamp DESC,p.rowid DESC LIMIT 1
               ) END
        FROM checks c WHERE c.stamp BETWEEN ? AND ? ORDER BY c.stamp,c.rowid
        """
        var query: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &query, nil) == SQLITE_OK, let query else { throw Failure.database }
        defer { sqlite3_finalize(query) }
        sqlite3_bind_double(query, 1, start.timeIntervalSince1970)
        sqlite3_bind_double(query, 2, end.timeIntervalSince1970)
        func field(_ i: Int32) -> String? { sqlite3_column_text(query, i).map { String(cString: $0) } }
        var samples = [PulseSample]()
        while true {
            switch sqlite3_step(query) {
            case SQLITE_DONE: return samples
            case SQLITE_ROW:
                guard let account = field(0), let model = field(2), let kind = field(3) else { throw Failure.database }
                samples.append(PulseSample(account: account, date: Date(timeIntervalSince1970: sqlite3_column_double(query, 1)),
                                           model: model, kind: kind, reason: field(4), previousMismatch: field(5) == "mismatch"))
            default: throw Failure.database
            }
        }
    }
}

struct TimelineSample: Identifiable {
    let account: String
    let row: Observation
    var id: UUID { row.id }
    var severity: Int {
        switch row.event.kind {
        case "match": 1
        case "mismatch": 3
        default: 2
        }
    }
}

struct TimelineGrid {
    static let columns = 48
    static let recentLimit = 8
    let range: DateInterval
    let days: [Date]
    var lanes = [String: [Int]]()
    var week = Array(repeating: Array(repeating: 0, count: columns), count: 7)
    var bars = Array(repeating: 0, count: columns)
    var counts = [0, 0, 0, 0]
    var alerts = Set<String>()
    var records = [TimelineSample]()
    var fallback = false

    static func dates(_ now: Date, calendar: Calendar = .current) -> [Date] {
        let today = calendar.startOfDay(for: now)
        return (-6...0).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
    }

    // Input is newest first. Count every check, but only one mismatch per account per column.
    init(_ samples: [TimelineSample], now: Date, day: Date?, target: String?, calendar: Calendar = .current) {
        days = Self.dates(now, calendar: calendar)
        range = day.flatMap { calendar.dateInterval(of: .day, for: $0) }
            ?? DateInterval(start: now.addingTimeInterval(-86400), end: now)
        var recent = [TimelineSample]()
        var older = [TimelineSample]()
        for sample in samples {
            let date = sample.row.date
            guard date <= now, target == nil || sample.row.target == target else { continue }
            let level = sample.severity
            if let index = days.firstIndex(of: calendar.startOfDay(for: date)) {
                let time = calendar.dateComponents([.hour, .minute], from: date)
                let slot = (time.hour ?? 0) * 2 + (time.minute ?? 0) / 30
                week[index][slot] = max(week[index][slot], level)
            }
            guard date >= range.start, day == nil || date < range.end else {
                if older.count < Self.recentLimit { older.append(sample) }
                continue
            }
            let column = min(Self.columns - 1, Int(date.timeIntervalSince(range.start) / range.duration * Double(Self.columns)))
            let id = sample.account
            if lanes[id] == nil { lanes[id] = Array(repeating: 0, count: Self.columns) }
            let previous = lanes[id]![column]
            if level == 3 && previous != 3 { bars[column] += 1 }
            if level > previous { lanes[id]![column] = level }
            counts[level] += 1
            if level > 1 {
                alerts.insert(id)
                records.append(sample)
            }
            if recent.count < Self.recentLimit { recent.append(sample) }
        }
        fallback = records.isEmpty
        if fallback {
            records = recent
            if day == nil { records += older.prefix(Self.recentLimit - recent.count) }
        }
    }

    func visible(_ accounts: [Account], expanded: Bool) -> [Account] {
        accounts.count > 8 && !expanded ? accounts.filter { alerts.contains($0.id) } : accounts
    }
}

private struct TimelineOverview: View {
    @EnvironmentObject var m: Model
    let browse: () -> Void
    let showMatrix: () -> Void
    @State private var grid = TimelineGrid([], now: Date(), day: nil, target: nil)
    @State private var models = [String]()
    @State private var samples = [TimelineSample]()
    @State private var target: String?
    @State private var day: Date?
    @State private var expanded = false
    @State private var selected: Int?
    @State private var hovered: String?
    @State private var sweep = TimelineGrid.columns

    private func refresh() {
        let time = Date()
        let dates = TimelineGrid.dates(time)
        if let day, !dates.contains(day) { self.day = nil }
        var result = [TimelineSample]()
        for account in m.accounts {
            var rows = m.observations(account.id, since: dates[0])
            if rows.count < TimelineGrid.recentLimit { rows = m.observations(account.id, limit: TimelineGrid.recentLimit) }
            result += rows.map { TimelineSample(account: account.id, row: $0) }
        }
        samples = result.sorted { $0.row.date > $1.row.date }
        models = Set(samples.map { $0.row.target }).sorted()
        if let target, !models.contains(target) { self.target = nil }
        rebuild(at: time)
    }

    private func rebuild(at time: Date = Date()) {
        grid = TimelineGrid(samples, now: time, day: day, target: target)
    }

    var body: some View {
        let accounts = m.ordered
        let visible = grid.visible(accounts, expanded: expanded)
        VStack(spacing: 10) {
            summary(grid)
            VStack(spacing: 2) {
                HStack {
                    if let day {
                        Button("‹  近 24 小时") { self.day = nil }
                            .foregroundStyle(Face.orange)
                        Text(day.formatted(.dateTime.month().day())).bold()
                    } else { Text("近 24 小时").font(.headline) }
                    Spacer()
                    if let selected {
                        let interval = grid.range.duration / Double(TimelineGrid.columns)
                        let start = grid.range.start.addingTimeInterval(Double(selected) * interval)
                        Text(Self.clock(start) + " – " + Self.clock(start.addingTimeInterval(interval)) +
                             " · 不匹配 \(grid.bars[selected]) 个账号").foregroundStyle(Face.orange)
                    } else {
                        Text("顶部柱高 = 不匹配账号数").foregroundStyle(Face.dim)
                    }
                }
                lane("") { strip(grid.bars, bars: true) }.frame(height: 32)
                if !visible.isEmpty {
                    ScrollView(.vertical) {
                        LazyVStack(spacing: 0) {
                            ForEach(visible) { account in
                                HStack(spacing: 6) {
                                    Button { m.timelineAccount = account.id } label: {
                                        label(m.displayName(for: account))
                                    }.help(m.displayName(for: account))
                                    strip(grid.lanes[account.id] ?? Array(repeating: 0, count: TimelineGrid.columns), focused: hovered == account.id)
                                }.frame(height: 21)
                                .background(hovered == account.id ? Color.white.opacity(0.065) : .clear)
                                .onHover { inside in
                                    if inside { hovered = account.id }
                                    else if hovered == account.id { hovered = nil }
                                }
                            }
                        }
                    }.frame(height: CGFloat(min(8, visible.count)) * 21)
                }
                if accounts.count > 8 && grid.alerts.count < accounts.count {
                    Button(expanded ? "收起无异常账号  ▴" : "展开其余 \(accounts.count - visible.count) 个无异常账号  ▾") {
                        expanded.toggle()
                    }.foregroundStyle(Face.dim).frame(height: 21)
                }
                lane("") {
                    HStack(spacing: 0) {
                        ForEach(0..<6, id: \.self) { i in
                            let date = grid.range.start.addingTimeInterval(Double(i) * grid.range.duration / 6)
                            Text(Self.clock(date)).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }.monospacedDigit().foregroundStyle(Face.dim)
                }.frame(height: 18)
            }.padding(12).background(Face.panel, in: Cut())
            VStack(spacing: 0) {
                HStack {
                    Text("近 7 天").font(.headline)
                    Spacer()
                    Text("点某天，在上方展开").foregroundStyle(Face.dim)
                }.padding(.bottom, 5)
                ForEach(grid.days.indices, id: \.self) { i in
                    let date = grid.days[i]
                    Button { day = day == date ? nil : date } label: {
                        lane(date.formatted(.dateTime.month(.twoDigits).day(.twoDigits))) {
                            strip(grid.week[i], small: true)
                        }.frame(height: 17).contentShape(Rectangle())
                    }.foregroundStyle(day == date ? Face.orange : i == 6 ? .white : Face.dim)
                }
            }.padding(12).background(Face.panel, in: Cut())
            records(grid)
        }
        .font(Face.label)
        .onAppear { refresh() }
        .onChange(of: m.timelineRevision) { refresh() }
        .onChange(of: m.accounts) { refresh() }
        .task(id: m.matrixMotion && !Theme.reduceMotion) {
            guard m.matrixMotion && !Theme.reduceMotion else { sweep = TimelineGrid.columns; return }
            let start = ProcessInfo.processInfo.systemUptime
            while !Task.isCancelled {
                let t = min(1, (ProcessInfo.processInfo.systemUptime - start) / 0.4)
                sweep = Int(t * Double(TimelineGrid.columns))
                if t >= 1 { return }
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
        .onChange(of: day) { expanded = false; selected = nil; rebuild() }
        .onChange(of: target) { expanded = false; selected = nil; rebuild() }
        .onReceive(Timer.publish(every: 60, on: .main, in: .common).autoconnect()) { time in
            if grid.days.last == Calendar.current.startOfDay(for: time) { rebuild(at: time) }
            else { refresh() }
        }
    }

    private func summary(_ grid: TimelineGrid) -> some View {
        let titles = ["全部模型"] + models
        return HStack(spacing: 8) {
            ForEach([1, 3, 2], id: \.self) { level in
                MatrixText(word: String(format: "%02d", grid.counts[level]), pitch: 2.2)
                    .foregroundStyle(Self.color(level))
                Text(["", "匹配", "待确认", "不匹配"][level]).foregroundStyle(Face.dim)
            }
            Spacer(minLength: 2)
            Button("矩阵", action: showMatrix).foregroundStyle(Face.orange)
            Button("账号列表", action: browse).foregroundStyle(Face.dim)
            if models.count > 1 {
                MenuFace(title: target ?? titles[0]).overlay {
                    CuePopup(titles: titles, selected: target.flatMap { titles.firstIndex(of: $0) } ?? 0) {
                        target = $0 == 0 ? nil : titles[$0]
                    }
                }.hoverHelp("概览模型", "仅筛选时间线，不改变检测目标。")
            }
        }.lineLimit(1).frame(height: 26)
    }

    nonisolated private static func color(_ level: Int) -> Color {
        [Color(white: 0.26), Face.good, Face.wait, Face.bad][level]
    }

    private func label(_ name: String) -> some View {
        Text(verbatim: name).lineLimit(1).truncationMode(.middle)
            .frame(width: 72, alignment: .leading).contentShape(Rectangle())
    }

    private func lane<Content: View>(_ name: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 6) { label(name); content() }
    }

    private func strip(_ values: [Int], bars: Bool = false, small: Bool = false, focused: Bool = false) -> some View {
        Canvas { context, size in
            let step = size.width / CGFloat(values.count)
            let peak = max(4, values.max() ?? 0)
            for (i, value) in values.enumerated() {
                context.opacity = small || i < sweep ? 1 : 0.16
                let x = (CGFloat(i) + 0.5) * step
                let y = size.height / 2
                func dot(_ dx: CGFloat, _ dy: CGFloat, _ r: CGFloat, _ level: Int) {
                    let rect = CGRect(x: x + dx - r, y: dy - r, width: r*2, height: r*2)
                    context.fill(Path(ellipseIn: rect), with: .color(Self.color(level)))
                }
                if !small && selected == i {
                    let rect = CGRect(x: x-0.75, y: 0, width: 1.5, height: size.height)
                    context.fill(Path(rect), with: .color(Face.orange.opacity(0.52)))
                }
                if value == 0 { dot(0, bars ? size.height-4 : y, 0.9, 0) }
                else if bars {
                    let n = Int(ceil(4 * Double(value) / Double(peak)))
                    for j in 0..<n { dot(0, size.height-4-CGFloat(j)*7, 2.5, 3) }
                } else if small {
                    dot(0, y, 1.65, value)
                    if value == 3 { dot(0, y-4, 1.65, value); dot(0, y+4, 1.65, value) }
                } else {
                    for j in -1...1 {
                        for k in -1...1 where value != 3 || abs(j) == abs(k) {
                            let enlarge = focused && selected == i && value == 3
                            let pitch: CGFloat = enlarge ? 3.3 : 2.5
                            dot(CGFloat(j)*pitch, y+CGFloat(k)*pitch, enlarge ? 1.5 : 1, value)
                        }
                    }
                }
            }
        }.overlay {
            if !small {
                GeometryReader { proxy in
                    Color.clear.contentShape(Rectangle()).onContinuousHover { phase in
                        if case .active(let point) = phase {
                            selected = min(values.count-1, max(0, Int(point.x / max(1, proxy.size.width) * CGFloat(values.count))))
                        } else { selected = nil }
                    }
                }
            }
        }
    }

    private static func clock(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    private func records(_ grid: TimelineGrid) -> some View {
        let names = Dictionary(uniqueKeysWithValues: m.accounts.map { ($0.id, m.displayName(for: $0)) })
        return VStack(spacing: 10) {
            HStack {
                Text(grid.fallback ? "最近检测" : "异常记录").font(.headline)
                Spacer()
                Text("\(grid.records.count) 条，最新在前").foregroundStyle(Face.dim)
            }
            ScrollView(.vertical) {
                LazyVStack(spacing: 3) {
                    if grid.records.isEmpty {
                        Text(m.accounts.isEmpty ? "请先导入账号" : "暂无检测记录").foregroundStyle(Face.dim).padding()
                    }
                    ForEach(grid.records) { sample in
                        let row = sample.row
                        let color = Self.color(sample.severity)
                        Button { m.navigate(.timeline, account: sample.account, event: row.id) } label: {
                            HStack(spacing: 10) {
                                Text(Calendar.current.isDateInToday(row.date) ? "今天" : row.date.formatted(.dateTime.month(.twoDigits).day(.twoDigits)))
                                    .frame(width: 45).foregroundStyle(Face.dim)
                                MatrixText(word: Self.clock(row.date), pitch: 1.65)
                                MatrixMark(icon: sample.severity == 3 ? .cross : sample.severity == 1 ? .check : .pending)
                                    .foregroundStyle(color)
                                label(names[sample.account] ?? "—")
                                Text(sample.severity == 3 ? row.event.prediction.map { "指纹识别为 " + $0 } ?? "不匹配" :
                                    sample.severity == 2 ? "结果待确认" : "匹配").foregroundStyle(color)
                                Spacer(minLength: 0)
                                Text(row.target).foregroundStyle(Face.dim).truncationMode(.middle)
                            }.lineLimit(1).padding(.horizontal, 10).frame(height: 43)
                            .background(Face.panel).contentShape(Rectangle())
                        }.help(row.target + " · " + row.title)
                    }
                }
            }.id(day).id(target)
        }
    }
}

private extension View {
    // Keep the underlying scroll views mounted while inspecting a record.
    func covered(_ flag: Bool) -> some View {
        opacity(flag ? 0 : 1).allowsHitTesting(!flag).accessibilityHidden(flag).disabled(flag)
    }
}

struct MatrixCell {
    let latest: Observation
    let count: Int
    var status: String {
        switch latest.event.kind {
        case "match": return "匹配"
        case "mismatch": return "不匹配"
        default: return "待确认"
        }
    }
    var summary: String {
        [status, latest.date.formatted(date: .numeric, time: .standard), "共 \(count) 次", latest.event.scoreText].joined(separator: " · ")
    }
    static func cells(_ rows: [Observation]) -> [String: Self] {
        Dictionary(grouping: rows, by: \.target).compactMapValues { samples in
            guard let latest = samples.max(by: { $0.date < $1.date }) else { return nil }
            return Self(latest: latest, count: samples.count)
        }
    }
}

private struct ObservationMatrixView: View {
    @EnvironmentObject var m: Model
    @State private var cells = [String:[String:MatrixCell]]()
    @State private var preview = false
    @State private var report = ""
    @State private var end = Date()

    private func refresh() {
        let now = Date()
        end = now
        let start = now.addingTimeInterval(-7 * 86400)
        var lines = ["AstraCue · 近 168 小时 · 截至 " + now.formatted(date: .numeric, time: .standard) + " " + TimeZone.current.identifier,
                     "每格取最近一次的结果与库内置信度。指纹相似度无法证明后端身份。"]
        var next = [String:[String:MatrixCell]]()
        for a in m.accounts {
            let values = MatrixCell.cells(m.observations(a.id, since: start).filter { $0.date <= now })
            next[a.id] = values
            for model in values.keys.sorted() {
                if let cell = values[model] {
                    lines.append([m.alias(a.id), model, cell.summary].joined(separator: " · "))
                }
            }
        }
        cells = next
        report = lines.joined(separator: "\n")
    }

    var body: some View {
        let models = Set(cells.values.flatMap { $0.keys }).sorted()
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("近 168 小时 · " + end.formatted(date: .omitted, time: .shortened)).font(.headline)
                Spacer()
                if preview { Button("复制预览") { m.copy(report) } }
                Button(preview ? "返回矩阵" : "脱敏报告预览") { preview.toggle() }
                    .foregroundStyle(Face.orange).disabled(models.isEmpty && !preview)
            }
            if preview {
                ScrollView { Text(verbatim: report).textSelection(.enabled).lineSpacing(5) }
            } else if models.isEmpty {
                Text("此时段没有观测记录").foregroundStyle(Face.dim)
            } else {
                Text("每格显示最近结果和观测次数，悬停查看置信度。指纹相似度无法证明后端身份。").font(.caption)
                ScrollView([.horizontal, .vertical]) {
                    Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 6) {
                        GridRow {
                            Text("本机代号")
                            ForEach(models, id: \.self) { model in Text(verbatim: model).fontWeight(.medium) }
                        }
                        ForEach(m.accounts) { a in
                            GridRow {
                                Text(m.alias(a.id))
                                ForEach(models, id: \.self) { model in
                                    if let cell = cells[a.id]?[model] {
                                        Button { m.navigate(.timeline, account: a.id, event: cell.latest.id) } label: {
                                            VStack(alignment: .leading) {
                                                Text("\(cell.status) · \(cell.count) 次").foregroundStyle(Dial.resultColor(cell.latest.event.kind))
                                                Text(cell.latest.date.formatted(date: .numeric, time: .shortened)).font(.caption2)
                                            }.padding(8).frame(maxWidth: .infinity, alignment: .leading).dashboardCard()
                                        }.help(cell.summary).accessibilityLabel(model + " · " + cell.summary)
                                    } else { Text("—").foregroundStyle(Face.dim) }
                                }
                            }
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }.font(.callout).onAppear { refresh() }
        .onChange(of: m.timelineRevision) { refresh() }
        .onChange(of: m.accounts) { refresh() }
    }
}
