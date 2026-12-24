import Foundation
import SQLite3

/// Browsing history in SQLite (history.db): a page load writes one row instead of re-encoding the whole
/// history, and nothing but query results lives in memory.
@MainActor
final class HistoryStore {
    private var db: OpaquePointer?
    private static let keep = 20_000
    /// The last row when Blue started: rows after it are pages first seen since.
    private var start = 0

    /// `":memory:"` for tests.
    init(path: String) {
        guard sqlite3_open(path, &db) == SQLITE_OK else { return }
        exec("""
            PRAGMA journal_mode = WAL; PRAGMA synchronous = NORMAL;
            CREATE TABLE IF NOT EXISTS visits (url TEXT PRIMARY KEY, host TEXT, title TEXT, count INTEGER, last REAL, key TEXT);
            CREATE INDEX IF NOT EXISTS visits_last ON visits(last);
            CREATE TABLE IF NOT EXISTS steps (id INTEGER PRIMARY KEY, at REAL, session TEXT, agent TEXT, task TEXT, tool TEXT, what TEXT, url TEXT, title TEXT, result TEXT, detail TEXT, key TEXT);
            CREATE TABLE IF NOT EXISTS steps_more (step INTEGER PRIMARY KEY, sent TEXT, calls TEXT);
            CREATE TRIGGER IF NOT EXISTS steps_gone AFTER DELETE ON steps BEGIN DELETE FROM steps_more WHERE step = old.id; END;
            DELETE FROM visits WHERE url IN (SELECT url FROM visits ORDER BY last DESC LIMIT -1 OFFSET \(Self.keep));
            """)
        start = lastRow
        // The words of pages (PageText.swift), by the visit's rowid; they go when the visit goes, and nothing of them stays in the file.
        exec("""
            PRAGMA secure_delete = ON;
            CREATE VIRTUAL TABLE IF NOT EXISTS words USING fts5(text, tokenize = 'unicode61 remove_diacritics 2');
            INSERT INTO words(words, rank) VALUES ('secure-delete', 1);
            CREATE TRIGGER IF NOT EXISTS visits_gone AFTER DELETE ON visits BEGIN DELETE FROM words WHERE rowid = old.rowid; END;
            DELETE FROM words WHERE rowid IN (SELECT id FROM words_docsize WHERE id NOT IN (SELECT rowid FROM visits ORDER BY last DESC LIMIT \(PageText.pages)));
            """)
        // What pages said, line by line, for comparing and for when they are gone (PageLines.swift): packed, by visit and profile.
        exec("""
            CREATE TABLE IF NOT EXISTS pages (visit INTEGER, profile TEXT, at REAL, lines BLOB, restless TEXT, PRIMARY KEY (visit, profile)) WITHOUT ROWID;
            CREATE INDEX IF NOT EXISTS pages_at ON pages(at);
            CREATE TRIGGER IF NOT EXISTS visits_gone_pages AFTER DELETE ON visits BEGIN DELETE FROM pages WHERE visit = old.rowid; END;
            """)
    }

    /// Lowercased "title url", made in Swift: SQLite's lower() only knows ASCII (Cyrillic titles).
    private static func key(_ url: URL, _ title: String) -> String { (title + " " + url.absoluteString).lowercased() }

    func record(_ url: URL, title: String, now: Date = .now) {
        run("""
            INSERT INTO visits VALUES (?1, ?2, ?3, 1, ?4, ?5) ON CONFLICT(url) DO UPDATE SET count = count + 1, last = ?4,
            title = CASE WHEN ?3 <> '' THEN ?3 ELSE title END, key = CASE WHEN ?3 <> '' THEN ?5 ELSE key END
            """, [url.absoluteString, url.host()?.lowercased() ?? "", title, now.timeIntervalSince1970, Self.key(url, title)])
    }

    func retitle(_ url: URL, _ title: String) {
        run("UPDATE visits SET title = ?2, key = ?3 WHERE url = ?1", [url.absoluteString, title, Self.key(url, title)])
    }

    /// Imported visits: counts add up, the later time wins. Returns how many URLs were new.
    @discardableResult func merge(_ visits: [Visit]) -> Int {
        let before = count
        exec("BEGIN")
        for v in visits {
            run("""
                INSERT INTO visits VALUES (?1, ?2, ?3, ?4, ?5, ?6) ON CONFLICT(url) DO UPDATE SET count = count + ?4, last = max(last, ?5)
                """, [v.url.absoluteString, v.url.host()?.lowercased() ?? "", v.title, v.count, v.last.timeIntervalSince1970, Self.key(v.url, v.title)])
        }
        exec("COMMIT")
        return count - before
    }

    /// Address-bar matches: host-prefix matches first ("gi" → github.com), then the most visited.
    func search(_ q: String, limit: Int = 8) -> [Visit] {
        select("""
            SELECT url, title, count, last FROM visits WHERE instr(key, ?1) > 0
            ORDER BY (instr(host, ?1) = 1 OR instr(host, 'www.' || ?1) = 1) DESC, count DESC LIMIT ?2
            """, [q.lowercased(), limit])
    }

    /// The most visited sites since `since`, each by its most visited page.
    func frequent(since: Date = .now - 30 * 86400, limit: Int = 12) -> [Visit] {
        // The command bar asks several times while it opens, 5 ms each: the same answer until anything is written or deleted.
        let now = sqlite3_total_changes64(db)
        if let known, known.at == now, known.limit == limit, abs(known.since.timeIntervalSince(since)) < 3600 { return known.visits }
        let found = select("SELECT url, title, max(count), last FROM visits WHERE last > ?1 AND host <> '' GROUP BY host ORDER BY sum(count) DESC LIMIT ?2",
                           [since.timeIntervalSince1970, limit])
        known = (now, limit, since, found)
        return found
    }
    private var known: (at: Int64, limit: Int, since: Date, visits: [Visit])?

    /// The History page: newest first, optionally filtered.
    func recent(matching q: String = "", limit: Int = 5000) -> [Visit] {
        select("SELECT url, title, count, last FROM visits WHERE ?1 = '' OR instr(key, ?1) > 0 ORDER BY last DESC LIMIT ?2",
               [q.lowercased(), limit])
    }

    private var lastRow: Int {
        guard let s = prepare("SELECT max(rowid) FROM visits", []) else { return 0 }
        defer { sqlite3_finalize(s) }
        return sqlite3_step(s) == SQLITE_ROW ? Int(sqlite3_column_int64(s, 0)) : 0
    }

    /// Every host there is, how often, and whether it was there before today (FirstTime.swift): the visit under way doesn't count.
    func hosts(now: Date = .now) -> [(host: String, count: Int, before: Bool)] {
        guard let s = prepare("SELECT host, sum(count), min(last) < ?1 OR min(rowid) <= ?2 FROM visits WHERE host <> '' GROUP BY host", [now.timeIntervalSince1970 - 86400, start]) else { return [] }
        defer { sqlite3_finalize(s) }
        var out: [(host: String, count: Int, before: Bool)] = []
        while sqlite3_step(s) == SQLITE_ROW { out.append((String(cString: sqlite3_column_text(s, 0)), Int(sqlite3_column_int64(s, 1)), sqlite3_column_int(s, 2) != 0)) }
        return out
    }

    func delete(_ urls: Set<URL>) {
        before = [:]
        exec("BEGIN")
        for u in urls { for t in ["visits", "steps"] { run("DELETE FROM \(t) WHERE url = ?1", [u.absoluteString]) } }
        exec("COMMIT; PRAGMA wal_checkpoint(TRUNCATE);")
        start = min(start, lastRow) // numbers set free are given again
    }

    /// Pages last seen since then, and what agents did there: the same addresses are in it.
    func clear(since: Date = .distantPast) {
        before = [:]
        run("DELETE FROM visits WHERE last >= ?1", [since.timeIntervalSince1970])
        run("DELETE FROM steps WHERE at >= ?1", [since.timeIntervalSince1970])
        start = min(start, lastRow)
        exec("PRAGMA wal_checkpoint(TRUNCATE)")
    }

    // MARK: Words of pages

    /// Empty text takes away what was kept before.
    func keep(_ text: String, of url: URL) {
        run("DELETE FROM words WHERE rowid = (SELECT rowid FROM visits WHERE url = ?1)", [url.absoluteString])
        if !text.isEmpty { run("INSERT INTO words(rowid, text) SELECT rowid, ?2 FROM visits WHERE url = ?1", [url.absoluteString, text]) }
    }

    /// Best matches first.
    func find(_ typed: String, limit: Int) -> [FoundText] {
        guard let q = PageText.query(typed), let s = prepare("""
            SELECT v.url, v.title, v.count, v.last, f.place FROM (SELECT rowid AS id, snippet(words, 0, '', '', '…', 14) AS place, rank AS r FROM words WHERE words MATCH ?1 ORDER BY rank LIMIT ?2) f
            JOIN visits v ON v.rowid = f.id ORDER BY f.r
            """, [q, limit]) else { return [] }
        defer { sqlite3_finalize(s) }
        var out: [FoundText] = []
        while sqlite3_step(s) == SQLITE_ROW { if let v = visit(s) { out.append(FoundText(visit: v, place: sqlite3_column_text(s, 4).map { String(cString: $0) } ?? "")) } }
        return out
    }

    func forgetWords() {
        before = [:]
        exec("DELETE FROM words; DELETE FROM pages; PRAGMA wal_checkpoint(TRUNCATE);")
    }

    // MARK: What pages said

    struct Said { var lines: String, at: Date, restless: [UInt32: Int] = [:] }
    /// Pages kept line by line: 60,000 letters each at most, packed to a third or a quarter of that.
    static let said = 1000

    /// The visit before, of pages that changed since: loading one again is still the same visit. In memory only.
    var before: [String: Said] = [:]
    static func key(_ url: URL, _ profile: Profile.ID?) -> String { "\(profile?.uuidString ?? "") \(url.absoluteString)" }

    /// `lines` nil takes away what was kept before.
    func keep(_ page: Said?, of url: URL, in profile: Profile.ID?) {
        guard let page, let packed = try? (Data(page.lines.utf8) as NSData).compressed(using: .zlib) as Data else {
            return run("DELETE FROM pages WHERE visit = (SELECT rowid FROM visits WHERE url = ?1) AND profile = ?2", [url.absoluteString, profile?.uuidString ?? ""])
        }
        run("INSERT OR REPLACE INTO pages SELECT rowid, ?2, ?3, ?4, ?5 FROM visits WHERE url = ?1",
            [url.absoluteString, profile?.uuidString ?? "", page.at.timeIntervalSince1970, packed, page.restless.map { "\($0.key):\($0.value)" }.joined(separator: ",")])
        run("DELETE FROM pages WHERE at <= (SELECT at FROM pages ORDER BY at DESC LIMIT 1 OFFSET ?1)", [Self.said])
    }

    func said(_ url: URL, in profile: Profile.ID?) -> Said? {
        guard let s = prepare("SELECT at, lines, restless FROM pages WHERE visit = (SELECT rowid FROM visits WHERE url = ?1) AND profile = ?2", [url.absoluteString, profile?.uuidString ?? ""]) else { return nil }
        defer { sqlite3_finalize(s) }
        guard sqlite3_step(s) == SQLITE_ROW, let bytes = sqlite3_column_blob(s, 1),
              let lines = try? NSData(bytes: bytes, length: Int(sqlite3_column_bytes(s, 1))).decompressed(using: .zlib) as Data else { return nil }
        let restless = (sqlite3_column_text(s, 2).map { String(cString: $0) } ?? "").split(separator: ",").compactMap { p -> (UInt32, Int)? in
            let two = p.split(separator: ":")
            return two.count == 2 ? UInt32(two[0]).flatMap { a in Int(two[1]).map { (a, $0) } } : nil
        }
        return Said(lines: String(decoding: lines, as: UTF8.self), at: Date(timeIntervalSince1970: sqlite3_column_double(s, 0)), restless: Dictionary(restless) { max($0, $1) })
    }

    /// The page as it was last seen, for when it is gone. Of pages seen before lines were kept there are only the words, in one piece.
    func copy(of url: URL, in profile: Profile.ID?) -> PageCopy? {
        guard let s = prepare("SELECT v.title, v.last, (SELECT text FROM words WHERE rowid = v.rowid) FROM visits v WHERE v.url = ?1", [url.absoluteString]) else { return nil }
        defer { sqlite3_finalize(s) }
        guard sqlite3_step(s) == SQLITE_ROW else { return nil }
        let said = said(url, in: profile), words = sqlite3_column_text(s, 2).map { String(cString: $0) } ?? ""
        let copy = PageCopy(url: url, title: sqlite3_column_text(s, 0).map { String(cString: $0) } ?? "", lines: said?.lines ?? words, at: said?.at ?? Date(timeIntervalSince1970: sqlite3_column_double(s, 1)))
        return copy.lines.count < 200 ? nil : copy
    }

    var count: Int {
        guard let s = prepare("SELECT count(*) FROM visits", []) else { return 0 }
        defer { sqlite3_finalize(s) }
        return sqlite3_step(s) == SQLITE_ROW ? Int(sqlite3_column_int64(s, 0)) : 0
    }

    // MARK: What agents did (Journal)

    @discardableResult func add(_ s: AgentStep) -> Int64 {
        run("INSERT INTO steps VALUES (NULL, ?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11)",
            [s.date.timeIntervalSince1970, s.session, s.agent, s.task, s.tool, s.what, s.url, s.title, s.result, s.detail, [s.words, s.agent, s.task, s.title, s.url].joined(separator: " ").lowercased()])
        let id = sqlite3_last_insert_rowid(db)
        if !s.sentText.isEmpty { keep(s.sentText, of: id, s.date) }
        return id
    }

    /// What it sent, in a table of its own: an earlier version goes on writing steps. Not for a step deleted meanwhile (its number may be another's now).
    func keep(_ sent: String, of id: Int64, _ at: Date) {
        run("INSERT INTO steps_more (step, sent) SELECT id, ?2 FROM steps WHERE id = ?1 AND at = ?3 ON CONFLICT(step) DO UPDATE SET sent = ?2", [Int(id), sent, at.timeIntervalSince1970])
    }
    /// How to do it again (Repeat.swift).
    func keep(calls: String, of id: Int64, _ at: Date) {
        run("INSERT INTO steps_more (step, calls) SELECT id, ?2 FROM steps WHERE id = ?1 AND at = ?3 ON CONFLICT(step) DO UPDATE SET calls = ?2", [Int(id), calls, at.timeIntervalSince1970])
    }

    /// Newest first.
    func steps(matching q: String = "", limit: Int = 2000) -> [AgentStep] {
        guard let s = prepare("SELECT id, at, session, agent, task, tool, what, url, title, result, detail, sent, calls FROM steps LEFT JOIN steps_more ON step = id WHERE ?1 = '' OR instr(key, ?1) > 0 ORDER BY id DESC LIMIT ?2", [q.lowercased(), limit]) else { return [] }
        defer { sqlite3_finalize(s) }
        func text(_ i: Int32) -> String { sqlite3_column_text(s, i).map { String(cString: $0) } ?? "" }
        var out: [AgentStep] = []
        while sqlite3_step(s) == SQLITE_ROW {
            out.append(AgentStep(id: sqlite3_column_int64(s, 0), date: Date(timeIntervalSince1970: sqlite3_column_double(s, 1)), session: text(2), agent: text(3), task: text(4),
                                 tool: text(5), what: text(6), url: text(7), title: text(8), result: text(9), detail: text(10), sentText: text(11), callsText: text(12)))
        }
        return out
    }

    /// Without a date: all of them.
    func clearSteps(before: Date = .distantFuture) {
        run("DELETE FROM steps WHERE at < ?1", [before.timeIntervalSince1970])
        exec("PRAGMA wal_checkpoint(TRUNCATE)")
    }

    // MARK: SQLite

    private func exec(_ sql: String) { sqlite3_exec(db, sql, nil, nil, nil) }

    private func prepare(_ sql: String, _ args: [Any]) -> OpaquePointer? {
        var s: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &s, nil) == SQLITE_OK else { return nil }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (i, a) in args.enumerated() {
            let n = Int32(i + 1)
            switch a {
            case let v as String: sqlite3_bind_text(s, n, v, -1, transient)
            case let v as Int: sqlite3_bind_int64(s, n, Int64(v))
            case let v as Double: sqlite3_bind_double(s, n, v)
            case let v as Data: _ = v.withUnsafeBytes { sqlite3_bind_blob(s, n, $0.baseAddress, Int32(v.count), transient) }
            default: sqlite3_bind_null(s, n)
            }
        }
        return s
    }

    private func run(_ sql: String, _ args: [Any]) {
        let s = prepare(sql, args)
        sqlite3_step(s)
        sqlite3_finalize(s)
    }

    private func select(_ sql: String, _ args: [Any]) -> [Visit] {
        guard let s = prepare(sql, args) else { return [] }
        defer { sqlite3_finalize(s) }
        var out: [Visit] = []
        while sqlite3_step(s) == SQLITE_ROW { if let v = visit(s) { out.append(v) } }
        return out
    }

    /// The row's first four columns: url, title, count, last.
    private func visit(_ s: OpaquePointer) -> Visit? {
        guard let u = sqlite3_column_text(s, 0), let url = URL(string: String(cString: u)) else { return nil }
        return Visit(url: url, title: sqlite3_column_text(s, 1).map { String(cString: $0) } ?? "",
                     count: Int(sqlite3_column_int64(s, 2)), last: Date(timeIntervalSince1970: sqlite3_column_double(s, 3)))
    }
}
