import CommonCrypto
import SQLite3
import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// Data from other browsers on this Mac: the Chromium family (Chrome, Brave, Edge, Arc, Dia, …),
/// Firefox/Zen and Safari. Bookmarks go to the Bookmarks page, history merges into ours, passwords go to the
/// Keychain, cookies into the web data store so sites stay signed in.
enum Importer {
    struct Source: Identifiable, Hashable {
        enum Kind: Hashable { case chromium, firefox, safari }
        var id: String { dir.path }
        let name: String
        let dir: URL
        let kind: Kind
        /// Keychain item holding the Chromium cookie/password encryption key ("Chrome Safe Storage").
        var safeStorage: String?
    }

    enum Part: Hashable, Sendable { case sidebar, boosts, bookmarks, history, passwords, cookies }

    struct Bookmark: Codable, Equatable {
        let folder: String
        let title: String
        let url: URL
    }

    struct Password: Sendable { let host, user, password: String }

    struct Cookie: Sendable {
        let domain, name, value, path: String
        let expires: Date?
        let secure, httpOnly: Bool
        /// Chromium: -1 unset, 0 none, 1 lax, 2 strict. Firefox: 0 none, 1 lax, 2 strict.
        let sameSite: Int

        var http: HTTPCookie? {
            var p: [HTTPCookiePropertyKey: Any] = [.domain: domain, .name: name, .value: value, .path: path.isEmpty ? "/" : path]
            if let expires { p[.expires] = expires }
            if secure { p[.secure] = "TRUE" }
            if httpOnly { p[HTTPCookiePropertyKey("HttpOnly")] = "TRUE" }
            if sameSite == 1 { p[.sameSitePolicy] = HTTPCookieStringPolicy.sameSiteLax }
            if sameSite == 2 { p[.sameSitePolicy] = HTTPCookieStringPolicy.sameSiteStrict }
            return HTTPCookie(properties: p)
        }
    }

    struct Result {
        var bookmarks: [Bookmark] = []
        var history: [Visit] = []
        var passwords: [Password] = []
        var cookies: [Cookie] = []
        /// Arc only (ImportArc.swift).
        var sidebar = ArcSidebar.Contents()
        var boosts: [String: Boost] = [:]
        var notes: [String] = []
    }

    struct ImportError: LocalizedError {
        let errorDescription: String?
    }

    /// (name, profiles directory under Application Support, Keychain "Safe Storage" item)
    static let chromiumBrowsers = [
        ("Google Chrome", "Google/Chrome", "Chrome"), ("Brave", "BraveSoftware/Brave-Browser", "Brave"),
        ("Microsoft Edge", "Microsoft Edge", "Microsoft Edge"), ("Arc", "Arc/User Data", "Arc"), ("Dia", "Dia/User Data", "Dia"),
        ("Aside", "Aside", "Aside"), ("Vivaldi", "Vivaldi", "Vivaldi"), ("Chromium", "Chromium", "Chromium"),
        ("Yandex Browser", "Yandex/YandexBrowser", "Yandex"), ("Opera", "com.operasoftware.Opera", "Opera"),
        ("Comet", "Comet", "Comet"), ("Helium", "net.imput.helium", "Helium"), ("Cra", "Cra/Chromium", "Cra"),
    ]

    static let firefoxBrowsers = [("Zen", "zen"), ("Firefox", "Firefox")]

    /// Browsers (and their profiles) that actually have data here.
    static func detect() -> [Source] {
        let support = URL.applicationSupportDirectory
        let fm = FileManager.default
        func size(_ dir: URL, _ file: String) -> Int {
            ((try? fm.attributesOfItem(atPath: dir.appending(path: file).path))?[.size] as? Int) ?? 0
        }
        var out: [Source] = []
        for (name, path, key) in chromiumBrowsers {
            let base = support.appending(path: path)
            let profiles = ((try? fm.contentsOfDirectory(atPath: base.path)) ?? [])
                .filter { $0 == "Default" || $0.hasPrefix("Profile ") }.sorted()
            for p in profiles {
                let dir = base.appending(path: p)
                let has = ["Bookmarks", "History"].contains { fm.fileExists(atPath: dir.appending(path: $0).path) }
                if has { out.append(Source(name: profiles.count > 1 ? "\(name) — \(p)" : name, dir: dir, kind: .chromium,
                                           safeStorage: "\(key) Safe Storage")) }
            }
        }
        // Richest history first, so the default choice is the browser actually used.
        out.sort { size($0.dir, "History") > size($1.dir, "History") }
        for (name, path) in firefoxBrowsers {
            let base = support.appending(path: path).appending(path: "Profiles")
            let profiles = ((try? fm.contentsOfDirectory(atPath: base.path)) ?? []).map { base.appending(path: $0) }
                .filter { fm.fileExists(atPath: $0.appending(path: "places.sqlite").path) }
                .sorted { size($0, "places.sqlite") > size($1, "places.sqlite") }
            for (i, dir) in profiles.enumerated() {
                out.append(Source(name: i == 0 ? name : "\(name) — \(dir.lastPathComponent)", dir: dir, kind: .firefox))
            }
        }
        let safari = URL.homeDirectory.appending(path: "Library/Safari")
        if fm.fileExists(atPath: safari.appending(path: "Bookmarks.plist").path) {
            out.append(Source(name: "Safari", dir: safari, kind: .safari))
        }
        return out
    }

    /// What each kind of source can give.
    static func parts(_ source: Source) -> Set<Part> {
        switch source.kind {
        case .chromium: Set([.bookmarks, .history, .passwords, .cookies] + (ArcSidebar.file(source) == nil ? [] : [.sidebar]) + (ArcSidebar.boostsFolder(source) == nil ? [] : [.boosts]))
        case .firefox: [.bookmarks, .history, .cookies]
        case .safari: [.bookmarks, .history]
        }
    }

    static func read(_ source: Source, _ want: Set<Part>) throws -> Result {
        var r = Result()
        switch source.kind {
        case .chromium:
            if want.contains(.sidebar), let file = ArcSidebar.file(source) {
                do { r.sidebar = try ArcSidebar.read(Data(contentsOf: file), profile: source.dir.lastPathComponent) }
                catch { r.notes.append(L("Arc's sidebar couldn't be read.")) }
            }
            if want.contains(.boosts), let folder = ArcSidebar.boostsFolder(source) { r.boosts = ArcSidebar.boosts(folder) }
            if want.contains(.bookmarks) {
                r.bookmarks = (try? chromiumBookmarks(source.dir.appending(path: "Bookmarks"), browser: source.name)) ?? []
            }
            if want.contains(.history) {
                r.history = (try? history(source.dir.appending(path: "History"), query: chromiumHistorySQL, epoch: .chromium)) ?? []
            }
            if want.contains(.passwords) || want.contains(.cookies), let service = source.safeStorage {
                do {
                    // macOS asks once whether Blue may read the other browser's key.
                    let key = try safeStorageKey(service)
                    // Each on its own: a browser that keeps its passwords elsewhere (Yandex) still gives its sign-ins.
                    if want.contains(.passwords) {
                        // The second file has those kept in the Google account rather than on this Mac.
                        let found = ["Login Data For Account", "Login Data"].compactMap { try? chromiumPasswords(source.dir.appending(path: $0), key: key) }
                        r.passwords = found.flatMap(\.self)
                        if r.passwords.isEmpty { r.notes.append(L("\(source.name) has no passwords Blue can read. Export them there to a CSV file, then Settings → Passwords → Import from CSV.")) }
                    }
                    if want.contains(.cookies) { r.cookies = try chromiumCookies(source.dir.appending(path: "Cookies"), key: key) }
                } catch {
                    r.notes.append(error.localizedDescription)
                }
            }
        case .firefox:
            let places = source.dir.appending(path: "places.sqlite")
            if want.contains(.bookmarks) { r.bookmarks = try firefoxBookmarks(places, browser: source.name) }
            if want.contains(.history) { r.history = try history(places, query: firefoxHistorySQL, epoch: .firefox) }
            if want.contains(.cookies) { r.cookies = try firefoxCookies(source.dir.appending(path: "cookies.sqlite")) }
        case .safari:
            let fda = L("Allow Full Disk Access for Blue in System Settings → Privacy & Security to import Safari")
            if want.contains(.bookmarks) {
                guard let marks = try? safariBookmarks(source.dir.appending(path: "Bookmarks.plist")) else {
                    throw ImportError(errorDescription: fda + ".")
                }
                r.bookmarks = marks
            }
            if want.contains(.history) {
                if let h = try? history(source.dir.appending(path: "History.db"), query: safariHistorySQL, epoch: .safari) { r.history = h }
                else { r.notes.append(fda + " history.") }
            }
        }
        return r
    }

    // MARK: Chromium

    /// Top-level bookmark-bar folders become folders; loose bar items go to "<Browser> Bookmarks".
    /// Deeper nesting is flattened into its top-level folder.
    static func chromiumBookmarks(_ file: URL, browser: String) throws -> [Bookmark] {
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
        let roots = json?["roots"] as? [String: Any] ?? [:]
        var out: [Bookmark] = []
        func walk(_ node: [String: Any], folder: String) {
            if node["type"] as? String == "url", let s = node["url"] as? String, let url = URL(string: s), url.scheme?.hasPrefix("http") == true {
                out.append(Bookmark(folder: folder, title: node["name"] as? String ?? "", url: url))
            }
            for child in node["children"] as? [[String: Any]] ?? [] { walk(child, folder: folder) }
        }
        for (key, fallback) in [("bookmark_bar", "\(browser) Bookmarks"), ("other", "\(browser) — Other")] {
            for child in (roots[key] as? [String: Any])?["children"] as? [[String: Any]] ?? [] {
                walk(child, folder: child["type"] as? String == "folder" ? child["name"] as? String ?? fallback : fallback)
            }
        }
        return out
    }

    static let chromiumHistorySQL = "SELECT url, title, visit_count, last_visit_time FROM urls WHERE hidden = 0 ORDER BY last_visit_time DESC LIMIT 5000"

    static func safeStorageKey(_ service: String) throws -> Data {
        let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecReturnData: true]
        var out: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &out)
        guard status == errSecSuccess, let password = out as? Data else {
            throw ImportError(errorDescription: status == errSecUserCanceled || status == errSecAuthFailed
                ? L("Keychain access to “\(service)” was denied — passwords and sign-ins weren't imported.")
                : L("“\(service)” isn't in the Keychain — open that browser once, then try again."))
        }
        return chromiumKey(password)
    }

    /// PBKDF2-SHA1("saltysalt", 1003 rounds) → AES-128 key, as Chromium does on macOS.
    static func chromiumKey(_ password: Data) -> Data {
        var key = Data(count: 16)
        let salt = Array("saltysalt".utf8)
        _ = key.withUnsafeMutableBytes { k in
            password.withUnsafeBytes { p in
                CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), p.baseAddress?.assumingMemoryBound(to: CChar.self), password.count,
                                     salt, salt.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1), 1003,
                                     k.baseAddress?.assumingMemoryBound(to: UInt8.self), 16)
            }
        }
        return key
    }

    /// "v10" + AES-128-CBC with a 16-space IV. Anything without the prefix is stored in the clear.
    static func chromiumDecrypt(_ blob: Data, key: Data) -> Data? {
        guard blob.starts(with: Array("v10".utf8)) else { return blob }
        let body = blob.dropFirst(3)
        var out = Data(count: body.count + kCCBlockSizeAES128)
        var moved = 0
        let iv = [UInt8](repeating: 0x20, count: 16)
        let outCount = out.count
        let status = out.withUnsafeMutableBytes { o in
            body.withUnsafeBytes { b in
                key.withUnsafeBytes { k in
                    CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                            k.baseAddress, k.count, iv, b.baseAddress, b.count, o.baseAddress, outCount, &moved)
                }
            }
        }
        guard status == kCCSuccess else { return nil }
        return out.prefix(moved)
    }

    static func chromiumPasswords(_ file: URL, key: Data) throws -> [Password] {
        var out: [Password] = []
        try query(file, "SELECT origin_url, username_value, password_value FROM logins WHERE blacklisted_by_user = 0") { s in
            guard let host = URL(string: text(s, 0))?.host(), let plain = chromiumDecrypt(blob(s, 2), key: key),
                  let password = String(data: plain, encoding: .utf8), !password.isEmpty else { return }
            out.append(Password(host: host, user: text(s, 1), password: password))
        }
        return out
    }

    static func chromiumCookies(_ file: URL, key: Data) throws -> [Cookie] {
        var out: [Cookie] = []
        var version = 0
        try query(file, "SELECT value FROM meta WHERE key = 'version'") { version = Int(text($0, 0)) ?? 0 }
        let now = Date()
        // The ordinary cookie comes after one of the same name kept for a single site, so it's the one that stays.
        try query(file, """
            SELECT host_key, name, value, encrypted_value, path, expires_utc, is_secure, is_httponly, samesite, top_frame_site_key
            FROM cookies ORDER BY top_frame_site_key DESC
            """) { s in
            // Kept for this site inside another one: here it would take the place of the site's own.
            if let top = URL(string: text(s, 9))?.host(), registrable(top) != registrable(text(s, 0).trimmingCharacters(in: ["."])) { return }
            let raw = sqlite3_column_int64(s, 5)
            // "Until the browser quits": the others bring those back with their tabs, WebKit would drop the sign-in.
            let expires = raw == 0 ? now.addingTimeInterval(30 * 86400) : Epoch.chromium.date(Double(raw))
            if expires < now { return }
            var value = text(s, 2)
            let enc = blob(s, 3)
            if !enc.isEmpty {
                // Since cookie DB version 24 the plaintext starts with SHA-256(host_key).
                guard var plain = chromiumDecrypt(enc, key: key) else { return }
                if version >= 24 { plain = plain.dropFirst(32) }
                guard let v = String(data: plain, encoding: .utf8) else { return }
                value = v
            }
            out.append(Cookie(domain: text(s, 0), name: text(s, 1), value: value, path: text(s, 4), expires: expires,
                              secure: sqlite3_column_int(s, 6) != 0, httpOnly: sqlite3_column_int(s, 7) != 0,
                              sameSite: Int(sqlite3_column_int(s, 8))))
        }
        return out
    }

    // MARK: Firefox / Zen

    /// Each bookmark goes to its parent folder; ones directly in toolbar/menu/other go to "<Browser> Bookmarks".
    static func firefoxBookmarks(_ places: URL, browser: String) throws -> [Bookmark] {
        var out: [Bookmark] = []
        try query(places, """
            SELECT p.url, b.title, f.title, f.guid FROM moz_bookmarks b
            JOIN moz_places p ON p.id = b.fk JOIN moz_bookmarks f ON f.id = b.parent WHERE b.type = 1 ORDER BY b.parent, b.position
            """) { s in
            guard let url = URL(string: text(s, 0)), url.scheme?.hasPrefix("http") == true else { return }
            let parent = text(s, 2)
            let isRoot = text(s, 3).hasSuffix("_____") || parent.isEmpty
            out.append(Bookmark(folder: isRoot ? "\(browser) Bookmarks" : parent, title: text(s, 1), url: url))
        }
        return out
    }

    static let firefoxHistorySQL = """
        SELECT url, title, visit_count, last_visit_date FROM moz_places
        WHERE visit_count > 0 AND hidden = 0 ORDER BY last_visit_date DESC LIMIT 5000
        """

    static func firefoxCookies(_ file: URL) throws -> [Cookie] {
        var out: [Cookie] = []
        let now = Date()
        try query(file, "SELECT host, name, value, path, expiry, isSecure, isHttpOnly, sameSite FROM moz_cookies") { s in
            let raw = Double(sqlite3_column_int64(s, 4))
            // Newer Firefox stores milliseconds, older seconds.
            let expires = Date(timeIntervalSince1970: raw > 100_000_000_000 ? raw / 1000 : raw)
            guard expires > now else { return }
            out.append(Cookie(domain: text(s, 0), name: text(s, 1), value: text(s, 2), path: text(s, 3), expires: expires,
                              secure: sqlite3_column_int(s, 5) != 0, httpOnly: sqlite3_column_int(s, 6) != 0,
                              sameSite: Int(sqlite3_column_int(s, 7))))
        }
        return out
    }

    // MARK: Safari

    static func safariBookmarks(_ file: URL) throws -> [Bookmark] {
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as? [String: Any]
        var out: [Bookmark] = []
        func walk(_ node: [String: Any], folder: String) {
            if node["WebBookmarkType"] as? String == "WebBookmarkTypeLeaf",
               let s = node["URLString"] as? String, let url = URL(string: s), url.scheme?.hasPrefix("http") == true {
                let title = (node["URIDictionary"] as? [String: Any])?["title"] as? String ?? ""
                out.append(Bookmark(folder: folder, title: title, url: url))
            }
            for child in node["Children"] as? [[String: Any]] ?? [] { walk(child, folder: folder) }
        }
        for top in plist?["Children"] as? [[String: Any]] ?? [] where top["Title"] as? String != "com.apple.ReadingList" {
            let topName = top["Title"] as? String == "BookmarksBar" ? "Safari Bookmarks" : "Safari — Menu"
            for child in top["Children"] as? [[String: Any]] ?? [] {
                let isFolder = child["WebBookmarkType"] as? String == "WebBookmarkTypeList"
                walk(child, folder: isFolder ? child["Title"] as? String ?? topName : topName)
            }
        }
        return out
    }

    static let safariHistorySQL = """
        SELECT i.url, v.title, i.visit_count, MAX(v.visit_time) FROM history_items i
        JOIN history_visits v ON v.history_item = i.id GROUP BY i.id ORDER BY 4 DESC LIMIT 5000
        """

    // MARK: SQLite

    enum Epoch {
        case chromium // microseconds since 1601-01-01
        case firefox // microseconds since 1970
        case safari // seconds since 2001-01-01

        func date(_ v: Double) -> Date {
            switch self {
            case .chromium: Date(timeIntervalSince1970: v / 1_000_000 - 11_644_473_600)
            case .firefox: Date(timeIntervalSince1970: v / 1_000_000)
            case .safari: Date(timeIntervalSinceReferenceDate: v)
            }
        }
    }

    static func history(_ file: URL, query sql: String, epoch: Epoch) throws -> [Visit] {
        var out: [Visit] = []
        try query(file, sql) { s in
            guard let url = URL(string: text(s, 0)), url.scheme?.hasPrefix("http") == true else { return }
            out.append(Visit(url: url, title: text(s, 1), count: Int(sqlite3_column_int(s, 2)), last: epoch.date(sqlite3_column_double(s, 3))))
        }
        return out
    }

    /// Runs `sql` over a copy (with its WAL): the owning browser keeps its database locked while running.
    static func query(_ file: URL, _ sql: String, row: (OpaquePointer) -> Void) throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "samesame-import-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let tmp = dir.appending(path: "db")
        try FileManager.default.copyItem(at: file, to: tmp)
        for suffix in ["-wal", "-shm"] {
            try? FileManager.default.copyItem(at: URL(filePath: file.path + suffix), to: URL(filePath: tmp.path + suffix))
        }
        var db: OpaquePointer?
        guard sqlite3_open_v2(tmp.path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else { throw ImportError(errorDescription: "can't open \(file.lastPathComponent)") }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw ImportError(errorDescription: "unexpected \(file.lastPathComponent) format")
        }
        defer { sqlite3_finalize(stmt) }
        while sqlite3_step(stmt) == SQLITE_ROW { row(stmt) }
    }

    static func text(_ s: OpaquePointer, _ i: Int32) -> String { sqlite3_column_text(s, i).map { String(cString: $0) } ?? "" }

    static func blob(_ s: OpaquePointer, _ i: Int32) -> Data {
        guard let p = sqlite3_column_blob(s, i) else { return Data() }
        return Data(bytes: p, count: Int(sqlite3_column_bytes(s, i)))
    }
}

// MARK: UI (File → Import from Another Browser…, and a step of the welcome)

// MARK: Bookmarks as a file (the "Netscape" HTML every browser reads and writes)

extension Importer {
    /// Folders are flat here, so a bookmark goes to the innermost one around it.
    static func bookmarks(html: String) -> [Bookmark] {
        var out: [Bookmark] = [], folders: [String] = [], next = "Bookmarks"
        for m in html.matches(of: /(?is)<h3[^>]*>(.*?)<\/h3>|<dl[^>]*>|<\/dl>|<a\s[^>]*?href\s*=\s*"([^"]*)"[^>]*>(.*?)<\/a>/) {
            if let name = m.1 { next = plain(String(name)) }
            else if let href = m.2, let title = m.3 {
                guard let url = URL(string: plain(String(href))), url.scheme?.hasPrefix("http") == true else { continue }
                out.append(Bookmark(folder: folders.last ?? next, title: plain(String(title)), url: url))
            } else if m.0.hasPrefix("</") { folders = folders.dropLast() } else { folders.append(next) }
        }
        return out
    }

    static func html(_ marks: [Bookmark]) -> String {
        var order: [String] = []
        for b in marks where !order.contains(b.folder) { order.append(b.folder) }
        return "<!DOCTYPE NETSCAPE-Bookmark-file-1>\n<META HTTP-EQUIV=\"Content-Type\" CONTENT=\"text/html; charset=UTF-8\">\n<TITLE>Bookmarks</TITLE>\n<H1>Bookmarks</H1>\n<DL><p>\n"
            + order.map { f in
                "    <DT><H3>\(escaped(f))</H3>\n    <DL><p>\n"
                    + marks.filter { $0.folder == f }.map { "        <DT><A HREF=\"\(escaped($0.url.absoluteString))\">\(escaped($0.title))</A>\n" }.joined() + "    </DL><p>\n"
            }.joined() + "</DL><p>\n"
    }

    private static let entities = [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&amp;", "&")]
    static func plain(_ s: String) -> String { entities.reduce(s) { $0.replacingOccurrences(of: $1.0, with: $1.1) } }
    private static func escaped(_ s: String) -> String { entities.reversed().reduce(s) { $0.replacingOccurrences(of: $1.1, with: $1.0) } }
}

struct ImportView: View {
    static let offeredKey = "importOffered"
    /// In the welcome: what follows, instead of closing.
    var next: (() -> Void)?

    @Environment(Browser.self) private var browser
    @Environment(\.dismiss) private var dismiss
    @State private var sources = Importer.detect()
    @State private var selected: Importer.Source?
    @State private var want: Set<Importer.Part> = [.sidebar, .boosts, .bookmarks, .history, .passwords, .cookies]
    @State private var status: String?
    @State private var working = false

    private var available: Set<Importer.Part> { selected.map(Importer.parts) ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Import from Another Browser").font(.headline)
            if sources.isEmpty {
                Text("No other browsers with bookmarks or history were found.").foregroundStyle(.secondary)
            } else {
                Picker("From", selection: $selected) {
                    ForEach(sources) { Text($0.name).tag(Optional($0)) }
                }
                if available.contains(.sidebar) { toggle(.sidebar, L("Favorites, tabs and folders")) }
                if available.contains(.boosts) { toggle(.boosts, L("Boosts")) }
                toggle(.bookmarks, L("Bookmarks"))
                toggle(.history, L("History"))
                toggle(.passwords, L("Passwords"))
                toggle(.cookies, L("Sign-ins (cookies)"))
                if !available.isDisjoint(with: [.passwords, .cookies]), selected?.kind == .chromium {
                    Text("macOS will ask to let Blue read “\(selected?.safeStorage ?? "")” — click Allow.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if selected?.kind == .firefox {
                    Text("Passwords: export them from about:logins, then Settings → Passwords → Import from CSV.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if let status { Text(status).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Button("From Arc's Export File…", action: openExport).disabled(working)
                Spacer()
                if let next { Button(status == nil ? "Skip" : "Continue", action: next).disabled(working) }
                else { Button("Close") { dismiss() }.keyboardShortcut(.cancelAction) }
                Button("Import") { run() }.keyboardShortcut(.defaultAction)
                    .disabled(selected == nil || working || want.isDisjoint(with: available))
            }
        }
        .padding(18)
        .frame(width: 440)
        .onAppear {
            selected = sources.first
            UserDefaults.standard.set(true, forKey: Self.offeredKey)
        }
    }

    private func toggle(_ part: Importer.Part, _ label: String) -> some View {
        Toggle(label, isOn: Binding(get: { want.contains(part) && available.contains(part) },
                                    set: { if $0 { want.insert(part) } else { want.remove(part) } }))
            .disabled(!available.contains(part))
    }

    /// "Arc Data Export.md", for someone who has only that left of Arc.
    private func openExport() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "md"), .plainText].compactMap(\.self)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let n = browser.importSidebar(try ArcSidebar.read(export: String(contentsOf: url, encoding: .utf8)), mixed: true)
            status = L("Imported \(L("\(n) sidebar tabs")) from \(url.lastPathComponent).")
        } catch { status = error.localizedDescription }
    }

    private func run() {
        guard let source = selected else { return }
        working = true
        status = L("Importing…")
        let parts = want.intersection(available)
        Task {
            // File parsing (and the Keychain prompt) off the main thread; applying to the browser on it.
            let result = await Task.detached { Result { try Importer.read(source, parts) } }.value
            switch result {
            case .success(let r):
                var done: [String] = []
                if parts.contains(.sidebar) {
                    done.append(L("\(browser.importSidebar(r.sidebar)) sidebar tabs"))
                    let open = browser.importOpen(r.sidebar.open)
                    if open.tabs > 0 { done.append(L("\(open.tabs) open tabs")) }
                    if open.archived > 0 { done.append(L("\(open.archived) older ones into the archive")) }
                }
                if parts.contains(.boosts) { done.append(L("\(browser.importBoosts(r.boosts)) boosts")) }
                if parts.contains(.bookmarks) { done.append(L("\(browser.importBookmarks(r.bookmarks)) bookmarks")) }
                if parts.contains(.history) { done.append(L("\(browser.importHistory(r.history)) history items")) }
                if parts.contains(.passwords) {
                    for p in r.passwords { Passwords.save(Passwords.Login(host: p.host, user: p.user), p.password) }
                    done.append(L("\(r.passwords.count) passwords"))
                }
                if parts.contains(.cookies) {
                    let store = Web.store(profile: nil, isPrivate: false).httpCookieStore
                    var n = 0
                    for c in r.cookies { if let h = c.http { await store.setCookie(h); n += 1 } }
                    done.append(L("\(n) sign-in cookies"))
                }
                status = L("Imported \(done.joined(separator: ", ")) from \(source.name).") + r.notes.map { " " + $0 }.joined()
            case .failure(let e):
                status = e.localizedDescription
            }
            working = false
        }
    }
}
