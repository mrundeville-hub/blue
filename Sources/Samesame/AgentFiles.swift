import AppKit
import UniformTypeIdentifiers
import WebKit

// Files between the user's Mac and a page an agent works on.
// Down (`download`): through Blue's own downloads, asked like any file an agent's tab gives, and never opened.
// Up (`upload`): a page can talk an agent into sending out private files, so the user is asked, whatever the mode, until they say "always" on that site, and sees the files
// as Blue found them, not as the agent calls them. What goes is a copy made before the question: a yes is for what was in it then.

/// Copies of the user's files for one page. It may read them much later, when its form goes off, so they stay as long as the tab does.
final class GivenFiles: Sendable {
    let dir: URL, files: [URL]
    /// A line for each: name, size and folder.
    let about: String

    init(dir: URL, files: [URL], about: String) { (self.dir, self.files, self.about) = (dir, files, about) }
    deinit { try? FileManager.default.removeItem(at: dir) }
}

extension Agent {
    /// In all, for one call. What sites take at most is about that much, and a copy from another disk still ends soon; on the same disk a copy takes no room.
    nonisolated static let uploadLimit: Int64 = 2 << 30

    /// Copies the files if they may leave at all. Off the main thread: a file in iCloud has to come first, and macOS may ask about its folder.
    nonisolated static func copies(_ paths: [String]) throws -> GivenFiles {
        guard !paths.isEmpty else { throw AgentError("missing 'files': the full path of each") }
        guard paths.count <= 20 else { throw AgentError("20 files at most in one call") }
        let base = FileManager.default.temporaryDirectory.appending(path: "Blue Uploads"), dir = base.appending(path: "\(getpid())/\(UUID().uuidString)")
        // Left by a Blue that is gone.
        for old in (try? FileManager.default.contentsOfDirectory(atPath: base.path)) ?? [] { if let pid = pid_t(old), kill(pid, 0) != 0, errno == ESRCH { try? FileManager.default.removeItem(at: base.appending(path: old)) } }
        var files: [URL] = [], lines: [String] = [], total: Int64 = 0
        do {
            for (i, given) in paths.enumerated() {
                let path = ((given as NSString).expandingTildeInPath as NSString).standardizingPath
                guard path.hasPrefix("/") else { throw AgentError("the full path is needed, not “\(given)”") }
                func refuse() throws -> Never { throw AgentError("Blue never gives “\(given)” to a page: it is in a private or hidden folder, or a key. The user can't allow it here. If they want it there, they choose it themselves: call handoff.") }
                // Judged by its name, by where its links lead, and once more by what was really opened.
                if isPrivateFile(path) { try refuse() }
                guard let real = realpath(path, nil) else { throw AgentError(errno == ENOENT ? "there is no file “\(given)”" : "Blue can't read “\(given)”") }
                defer { free(real) }
                if isPrivateFile(String(cString: real)) { try refuse() }
                let fd = open(real, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
                guard fd >= 0 else { throw AgentError("Blue can't read “\(given)”") }
                defer { close(fd) }
                var about = stat(), place = [CChar](repeating: 0, count: Int(MAXPATHLEN))
                guard fstat(fd, &about) == 0, about.st_mode & S_IFMT == S_IFREG else { throw AgentError("“\(given)” is a folder, or no file at all: name the files") }
                guard fcntl(fd, F_GETPATH, &place) == 0 else { throw AgentError("Blue can't read “\(given)”") }
                let source = String(cString: place), name = (source as NSString).lastPathComponent
                if isPrivateFile(source) || about.st_flags & UInt32(UF_HIDDEN) != 0 { try refuse() }
                total += about.st_size
                guard total <= uploadLimit else { throw AgentError("too much for one call: \(uploadLimit.formatted(.byteCount(style: .file))) at most") }

                let copy = dir.appending(path: "\(i)/\(name)")
                try FileManager.default.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                if fclonefileat(fd, AT_FDCWD, copy.path, 0) != 0 { // another disk
                    let out = open(copy.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
                    guard out >= 0 else { throw AgentError("Blue can't copy “\(given)”") }
                    defer { close(out) }
                    guard fcopyfile(fd, out, nil, copyfile_flags_t(COPYFILE_DATA)) == 0 else { throw AgentError("Blue can't copy “\(given)”") }
                }
                // From here on only the copy counts.
                let read = try FileHandle(forReadingFrom: copy)
                defer { try? read.close() }
                if isKey(name, try read.read(upToCount: 1 << 20) ?? Data()) { try refuse() }
                files.append(copy)
                lines.append("\(plain(name)) — \(Int64(try read.seekToEnd()).formatted(.byteCount(style: .file))) — \(plain(((source as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath))")
            }
        } catch {
            try? FileManager.default.removeItem(at: dir)
            throw error
        }
        return GivenFiles(dir: dir, files: files, about: lines.joined(separator: "\n"))
    }

    /// Without characters that would show another name than the file has.
    nonisolated static func plain(_ s: String) -> String {
        String(String.UnicodeScalarView(s.unicodeScalars.map { [.control, .format, .lineSeparator, .paragraphSeparator].contains($0.properties.generalCategory) ? "·" : $0 }))
    }

    /// Hidden files and folders, every Library (apps keep mail, cookies and passwords there, Blue its own data), and the system's own.
    nonisolated static func isPrivateFile(_ path: String) -> Bool {
        let p = path.lowercased().split(separator: "/").map(String.init), own = (NSHomeDirectory() + "/Library").lowercased()
        if p.contains(where: { $0.hasPrefix(".") }) || path.lowercased() == own || path.lowercased().hasPrefix(own + "/") { return true }
        if p.indices.contains(where: { p[$0] == "users" && $0 + 2 < p.count && p[$0 + 2] == "library" }) { return true } // another user's, a backup's
        if ["library", "system", "etc", "dev"].contains(p.first) || p.first == "private" && p.count > 1 && (p[1] == "etc" || p[1] == "var" && p.dropFirst(2).first != "folders") { return true }
        return isKey(p.last ?? "", nil)
    }

    /// Keys, keychains and password stores, by name and by what they begin with (nil = not read yet).
    nonisolated static func isKey(_ name: String, _ start: Data?) -> Bool {
        let name = name.lowercased()
        if name.contains(/\.(pem|p12|pfx|p8|pk8|ppk|jks|keystore|kdbx?|keychain(-db)?|gpg|pgp|ovpn|agilekeychain|opvault|1pux|env|netrc|wallet)$|^(id_(rsa|dsa|ecdsa|ed25519).*|wallet\.dat|credentials(\.(json|csv|ini|txt))?|authorized_keys)$/) { return true }
        guard let start else { return false }
        if name.hasSuffix(".key"), !start.starts(with: Data("PK".utf8)) { return true } // a Keynote deck is a zip
        return start.range(of: Data("-----BEGIN".utf8)) != nil && start.range(of: Data("PRIVATE KEY".utf8)) != nil || ["PuTTY-User-Key-File", "aws_secret_access_key"].contains { start.range(of: Data($0.utf8)) != nil }
    }

    /// Puts files into a page's file field, by the button that opens its file chooser, or by dropping them where the page takes files.
    static func upload(_ t: Tab, _ ref: String, _ paths: [String]) async throws -> String {
        guard let browser else { throw AgentError("browser not ready") }
        guard !t.offline else { throw AgentError("this page is offline since your script ran on it: navigate to its address first") }
        let at = try await locate(t, ref, anything: true), commits = t.commits
        func look() async throws -> [String: Any] { try await page(t, "return intake(find(ref))", ["ref": at.ref], in: at.frame) as? [String: Any] ?? [:] }
        let spot = try await look(), how = spot["how"] as? String ?? "", label = spot["name"] as? String ?? ""
        if let why = spot["refuse"] as? String { throw AgentError(why) }
        // Some pages send the form off by themselves once there is a file: where that would be an order, there is nothing to ask.
        var money = Deed()
        money.deeds = spot["sends"] as? [String] ?? []
        try await refusePaying(t, "upload", money, presses: true, submits: false, accepts: false, risky: false, script: nil)
        // A button may do something else than open a file chooser.
        let press = how == "button" ? try await approvalNeeded("click", ["ref": at.ref, "tab": t.num]) : nil

        let given = try await Task.detached { try copies(paths) }.value
        if how == "field", given.files.count > 1, spot["multiple"] as? Bool != true { throw AgentError("this field takes one file") }
        let accept = spot["accept"] as? String ?? ""
        for f in given.files where !Self.accepts(accept, f) { throw AgentError("this field takes \(accept), not “\(f.lastPathComponent)”") }
        // Whoever asks gets the file: in a frame that is another site than the page's.
        let own = place(t), inner = at.frame?.info.securityOrigin.host ?? "", host = inner.isEmpty ? own : inner, into = label.isEmpty ? L("a field without a name") : "“\(label)”"
        let what = given.files.count == 1 ? L("give this site a file from your Mac, through \(into) in tab \(t.num)") : L("give this site \(given.files.count) files from your Mac, through \(into) in tab \(t.num)")
        let filled = spot["form"] as? String ?? ""
        let detail = given.about + (host == own ? "" : "\n\n" + L("The site is part of a page of \(own).")) + (filled.isEmpty ? "" : "\n\n" + L("Already filled in there:") + "\n" + filled)
        // Pressing the button is part of the yes to the files, unless its words say that it does more than take them.
        let more = press.flatMap { q in q.kind == "use" || q.kind == "submit" && label.range(of: riskyWords, options: [.regularExpression, .caseInsensitive]) == nil ? nil : q }
        for q in [Question(what: what, host: host, always: !repeating, detail: detail, kind: "upload")] + [more].compactMap(\.self) {
            guard await showing(L("Waiting for your OK"), on: t, { await browser.askAgent(q.what, host: q.host, always: q.always && !repeating, detail: q.detail, kind: q.kind, tab: t) }) else {
                throw AgentError("The user declined: \(q.what). Ask them what to do instead.")
            }
        }
        let now = try await look(), pressNow = how == "button" ? try await approvalNeeded("click", ["ref": at.ref, "tab": t.num]) : nil
        guard t.commits == commits, place(t) == own, now["name"] as? String == label, now["how"] as? String == how, now["form"] as? String ?? "" == filled, pressNow?.what == press?.what else {
            throw AgentError("The page changed while the user was asked. Look at it again.")
        }
        if !t.agent { lend(t, to: session) }

        let before = mark(t)
        await remember(t)
        if how == "area" {
            guard try await point(t, .drop(given.files), at.frame, at.ref) else { throw AgentError("“\(label)” doesn't take files: give the ref of the file field, or of the button that opens the file chooser") }
        } else {
            var gave = false, why = ""
            t.chooser = { asked, frame in
                if (frame.isMainFrame ? nil : frame.securityOrigin.host) != at.frame?.info.securityOrigin.host { why = "another part of the page asked for the file" }
                else if asked.allowsDirectories { why = "it wants a whole folder: that is up to the user" }
                else if given.files.count > 1, !asked.allowsMultipleSelection { why = "it takes one file" }
                else { gave = true }
                return gave ? given.files : nil
            }
            defer { t.chooser = nil }
            // WebKit's own way: the page asks for a file, and gets these instead of a panel.
            if how == "field" { _ = try await page(t, "find(ref).click()", ["ref": spot["field"] as? String ?? at.ref], in: at.frame) } else { try await point(t, .click(), at.frame, at.ref) }
            for _ in 0..<60 where !gave && why.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
            guard gave else { throw AgentError(why.isEmpty ? "“\(label)” didn't ask for a file: give the ref of the file field, or of the area files are dropped on" : why) }
        }
        t.given.append(given)
        return await outcome(t, "gave \(given.files.map(\.lastPathComponent).joined(separator: ", ")).", since: before, grace: 0.6, in: at.frame)
    }

    /// A file field's `accept`: "image/*,.pdf". It is only the page's wish, but what doesn't fit comes back as an error of its own.
    nonisolated static func accepts(_ accept: String, _ file: URL) -> Bool {
        let wants = accept.lowercased().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let ext = file.pathExtension.lowercased(), type = UTType(filenameExtension: ext)?.preferredMIMEType?.lowercased()
        return wants.isEmpty || wants.contains { $0 == "*/*" || $0 == "." + ext || type == nil && !$0.hasPrefix(".") || $0 == type || $0.hasSuffix("/*") && type?.hasPrefix($0.dropLast()) == true }
    }
}

/// A file on its way because of an agent: from the first sign of it to the user's answer and the end.
@MainActor
final class Saving {
    /// Who asked for it.
    let by: String
    var download: WKDownload?, item: DownloadItem?
    /// The question is on screen.
    var asking = false
    /// The page it came from, by the tab's count.
    var commits = 0
    /// Why there will be no file.
    var end: String?

    init(by: String) { self.by = by }
}

extension Tab {
    /// Something on the page turned out to be a file.
    func began(_ download: WKDownload) {
        download.delegate = self
        if agent, saving == nil || saving?.download != nil || saving?.end != nil {
            saving = Saving(by: agentName.isEmpty ? "Agent" : agentName)
            notes.append("That is a file, and the user is asked before it is saved: call download with tab \(num) and no ref to hear how it goes.")
        }
        if let saving, saving.download == nil { (saving.download, saving.commits) = (download, commits) }
    }
}

extension Agent {
    /// Saves a link's file, the one a button gives, or without `ref` what the tab shows; one already on its way is waited for.
    static func download(_ t: Tab, _ ref: String) async throws -> String {
        if ref.isEmpty, let s = t.saving, s.download != nil, s.item?.running != false || s.commits == t.commits { return try await saved(s, t) }
        guard !t.offline else { throw AgentError("this page is offline since your script ran on it: navigate to its address first") }
        let s = Saving(by: caller), before = mark(t)
        var link = t.webView.url?.absoluteString ?? "", at: (frame: Frame?, ref: String)?
        if !ref.isEmpty {
            let spot = try await locate(t, ref)
            // Following a link may only show the file, so it is fetched; one that names its file or belongs to a script is pressed.
            link = try await page(t, "const a = find(ref).closest('a[href]'); return a && !a.hasAttribute('download') && !/^#/.test(a.getAttribute('href')) ? a.href : ''", ["ref": spot.ref], in: spot.frame) as? String ?? ""
            at = spot
        }
        if let url = URL(string: link), ["http", "https"].contains(url.scheme?.lowercased()) {
            try refuseClosed(url.host() ?? "")
            await t.webView.fetch(URLRequest(url: url)) { d in
                (s.download, s.commits, t.saving) = (d, t.commits, s)
                d.delegate = t
            }
        } else {
            guard let at else { throw AgentError("this tab shows no file: give the ref of a link or a button") }
            await remember(t)
            t.saving = s
            func over() { if s.download == nil { s.end = "it gave no file"; t.saving = nil } }
            defer { over() }
            try await point(t, .click(), at.frame, at.ref)
            for _ in 0..<200 where s.download == nil && t.commits == before.commits && t.dialog == nil && t.loadError == nil { try await Task.sleep(for: .milliseconds(50)) }
            guard s.download != nil else {
                over()
                return await outcome(t, "clicked, but it gave no file.", since: before, in: at.frame)
            }
        }
        return try await saved(s, t)
    }

    /// Waits for the file, but not longer than a client waits for an answer; the user's time to think doesn't count.
    static func saved(_ s: Saving, _ t: Tab, wait: Double = 25) async throws -> String {
        func size(_ n: Int64) -> String { n.formatted(.byteCount(style: .file)) }
        var since = Date.now
        while Date.now.timeIntervalSince(since) < wait {
            if s.asking { since = .now }
            if let why = s.end { t.saving = nil; throw AgentError(why) }
            if let i = s.item, !i.running {
                if i.paused { return "The user paused “\(i.name)” at \(size(i.got))." }
                t.saving = nil
                guard i.done else { throw AgentError("The download of “\(i.name)” stopped at \(size(i.got)).") }
                let bytes = (try? FileManager.default.attributesOfItem(atPath: i.file.path))?[.size] as? Int64 ?? i.got
                return "saved \(i.file.lastPathComponent) (\(size(bytes))): \(i.file.path)"
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        let far = s.item.map { "“\($0.name)” is still coming: \(size($0.got))" + ($0.size > 0 ? " of \(size($0.size))" : "") } ?? "The site hasn't begun to send it"
        return far + ". It goes on by itself; call download with tab \(t.num) and no ref to wait for it."
    }

    /// The whole page as a file in the user's downloads, with passwords and cards as dots: the agent may be able to open it there.
    static func save(_ t: Tab, _ kind: String) async throws -> String {
        guard ["pdf", "png"].contains(kind) else { throw AgentError("as: pdf or png") }
        guard let browser, t.isLoaded else { throw AgentError("the page isn't loaded") }
        var data = try await hidingSecrets(t) { try await t.webView.pdf() }
        if kind == "png" {
            guard let page = CGDataProvider(data: data as CFData).flatMap(CGPDFDocument.init)?.page(at: 1) else { throw AgentError("the page gave no picture") }
            let box = page.getBoxRect(.mediaBox)
            guard let image = Capture.raster(page, box, CGRect(origin: .zero, size: box.size)), let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { throw AgentError("the page gave no picture") }
            data = png
        }
        let title = t.displayTitle.replacing(/\s*[\/:\\\p{Cc}]+\s*/, with: " ").trimmingCharacters(in: CharacterSet(charactersIn: " .")).prefix(80), name = title.isEmpty ? place(t) : String(title), dir = Prefs.downloadsDir
        guard await browser.askAgent(L("save the file “\(name + "." + kind)” in \(dir.lastPathComponent)"), host: place(t), kind: "download", tab: t) else { throw AgentError("The user declined to save the page. Ask them what to do instead.") }
        var file = dir.appending(path: "\(name).\(kind)"), n = 1
        while FileManager.default.fileExists(atPath: file.path) { n += 1; file = dir.appending(path: "\(name) \(n).\(kind)") }
        try data.write(to: file, options: .withoutOverwriting)
        return "saved \(file.lastPathComponent) (\(Int64(data.count).formatted(.byteCount(style: .file)))): \(file.path)"
    }
}
