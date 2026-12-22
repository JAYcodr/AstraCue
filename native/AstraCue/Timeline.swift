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

    func rows(for account: String, limit: Int = -1) throws -> [Observation] {
        try statement("SELECT payload FROM checks WHERE account=? ORDER BY stamp DESC, rowid DESC LIMIT \(limit)", account: account) { stmt in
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
    @State private var query = ""
    @State private var rows = [Observation]()
    @State private var target: String?

    var body: some View {
        VStack(spacing: 12) {
            if m.timelineAccount != nil {
                HStack {
                    Button { m.timelineAccount = nil } label: {
                        Label("账号列表", systemImage: "chevron.left").foregroundStyle(Dial.orange)
                    }
                    Spacer()
                }
            }
            if let warning = m.storageWarning { Text(warning).foregroundStyle(.yellow) }
            if let account = m.accounts.first(where: { $0.id == m.timelineAccount }) {
                detail(account).id(account.id)
            } else {
                directory
            }
        }
        .buttonStyle(.plain).padding(16).frame(maxHeight: .infinity, alignment: .top)
        .animation(Dial.page, value: m.timelineAccount)
        .onAppear { reload(reset: true) }
        .onChange(of: m.timelineAccount) { reload(reset: true) }
        .onChange(of: m.timelineRevision) { reload(reset: false) }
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
                .textFieldStyle(.roundedBorder)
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
                                    MatrixTrail(kinds: m.trails[a.id] ?? [])
                                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                                }.contentShape(Rectangle())
                            }
                        }.padding(9).background(Dial.raised, in: Dial.key)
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
                    set: { m.notes[a.id] = String($0.prefix(100)) })).textFieldStyle(.roundedBorder)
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
                    MatrixTrail(kinds: entries.prefix(12).map { $0.event.kind }, allModels: target == nil)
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
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if entries.isEmpty { Text("该账号暂无检测记录").foregroundStyle(.secondary) }
                    ForEach(entries) { row in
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
                                if row.event.confidence != nil { Text(row.event.scoreText).font(.caption) }
                                Text(row.date.formatted(date: .numeric, time: .standard) + " · 库 " + (row.bank ?? "未知"))
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        Divider()
                    }
                }
            }.id(target)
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
               CASE WHEN json_extract(CAST(c.payload AS TEXT),'$.event.kind')='match' THEN (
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
                                           model: model, kind: kind, reason: field(4), recovered: field(5) == "mismatch"))
            default: throw Failure.database
            }
        }
    }
}
