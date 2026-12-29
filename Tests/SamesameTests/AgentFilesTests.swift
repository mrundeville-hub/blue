import AppKit
import Foundation
import Testing
import WebKit
@testable import Samesame

/// Files between the user's Mac and a page: nothing goes without a yes to that very file, and private ones not at all.
extension AgentReachTests {
    /// A folder of its own, gone after the test.
    private func folder(_ files: [String: String]) throws -> URL {
        let dir = URL(filePath: String(cString: realpath(FileManager.default.temporaryDirectory.path, nil))).appending(path: "blue-files-\(UUID())")
        for (name, text) in files {
            let f = dir.appending(path: name)
            try FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: f)
        }
        return dir
    }

    /// Runs a call, answers what it asks (`meanwhile` first), and says what the user saw and how it ended.
    private func answered(_ answers: [ChatSession.Answer], meanwhile: @MainActor () async -> Void = {}, _ work: @escaping @MainActor () async throws -> String) async -> (asked: [ChatSession.Approval], said: String) {
        var asked: [ChatSession.Approval] = []
        let r = Task { @MainActor in do { return try await work() } catch { return "\(error)" } }
        for a in answers {
            for _ in 0..<150 where b.agentApprovals.isEmpty { try? await Task.sleep(for: .milliseconds(20)) }
            guard let q = b.agentApproval else { break }
            asked.append(q)
            await meanwhile()
            q.answer(a)
            for _ in 0..<50 where b.agentApproval?.id == q.id { try? await Task.sleep(for: .milliseconds(10)) }
        }
        return (asked, await r.value)
    }

    @Test func pagesAreKeptAfterAYes() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "save-\(UUID())"), old = UserDefaults.standard.string(forKey: Prefs.downloadsPath)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        UserDefaults.standard.set(dir.path(percentEncoded: false), forKey: Prefs.downloadsPath)
        defer { UserDefaults.standard.set(old, forKey: Prefs.downloadsPath); try? FileManager.default.removeItem(at: dir) }
        let (_, call) = try await open("<title>My: page/one</title><p style='height:3000px'>top</p><p>end</p>")
        func files() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).sorted() }
        let no = await answered([.deny]) { try await call("save", [:]) }
        #expect(no.asked.count == 1 && files().isEmpty)
        let yes = await answered([.once]) { try await call("save", [:]) }.said
        #expect(yes.hasPrefix("saved My page one.pdf ("), "\(yes)")
        #expect(await answered([.once]) { try await call("save", ["as": "pdf"]) }.said.hasPrefix("saved My page one 2.pdf ("))
        #expect(await answered([.once]) { try await call("save", ["as": "png"]) }.said.hasPrefix("saved My page one.png ("))
        #expect(files() == ["My page one 2.pdf", "My page one.pdf", "My page one.png"])
        let image = try #require(NSBitmapImageRep(data: Data(contentsOf: dir.appending(path: "My page one.png"))))
        #expect(image.pixelsHigh > 3000) // all of it, not only what fits the window
        await #expect(throws: AgentError.self) { try await call("save", ["as": "exe"]) }
    }

    @Test func filesReachThePageAfterAYes() async throws {
        let dir = try folder(["Report.pdf": "one", "Photo.png": "two"])
        defer { try? FileManager.default.removeItem(at: dir); UserDefaults.standard.removeObject(forKey: Agent.modeKey); b.agentAllowedHosts = []; Agent.carried = [:] }
        let pdf = dir.appending(path: "Report.pdf"), png = dir.appending(path: "Photo.png")
        let (t, call) = try await open("""
            <input type=file id=a style="display:none"><button onclick="a.click()">Attach</button><button onclick="const i = document.createElement('input'); i.type = 'file'; i.onchange = tell; i.click()">Import</button>
            <label>Pictures <input type=file id=m multiple accept="image/*,.pdf" hidden></label><input type=file id=s accept=".png" aria-label=Avatar><button>Details</button>
            <div id=z style="height:80px">Drop files here</div><div style="height:40px">Nothing here</div><p id=r></p>
            <iframe srcdoc="<input type=file aria-label=Inner onchange='this.files[0].text().then(x => p.textContent = `inner ` + x)'><p id=p></p>"></iframe>
            <script>const show = async (w, l, ok) => { r.textContent = w + ' ' + ok + ' ' + (await Promise.all([...l].map(async f => f.name + '=' + await f.text()))).join(' ') };
            const tell = e => show('chosen', e.target.files, e.isTrusted); for (const i of [a, m, s]) i.onchange = tell;
            z.ondragover = e => e.preventDefault(); z.ondrop = e => { e.preventDefault(); show('dropped', e.dataTransfer.files, e.isTrusted) }</script>
            """)
        b.agentAllowedHosts = ["this page", "this page|send"] // another "always" doesn't cover it
        for mode in Agent.Mode.allCases {
            UserDefaults.standard.set(mode.rawValue, forKey: Agent.modeKey)
            let no = await answered([.deny]) { try await call("upload", ["ref": "Attach", "files": [pdf.path]]) }
            #expect(no.asked.count == 1 && no.asked[0].canAlways && no.said.contains("declined"), "\(mode)")
            #expect(no.asked.first?.detail?.hasPrefix("Report.pdf — 3 bytes — /") == true && no.asked[0].text.contains("“Attach”"))
        }
        UserDefaults.standard.removeObject(forKey: Agent.modeKey)
        #expect(try await t.webView.evaluateJavaScript("r.textContent") as? String == "")
        // What the user saw is what goes, whatever becomes of the file meanwhile.
        let yes = await answered([.once], meanwhile: { try? Data("changed".utf8).write(to: pdf) }) { try await call("upload", ["ref": "Attach", "files": [pdf.path]]) }
        #expect(yes.said.contains("gave Report.pdf") && yes.said.contains("chosen true Report.pdf=one"), "\(yes.said)")
        #expect(await answered([.once]) { try await call("upload", ["ref": "Import", "files": pdf.path]) }.said.contains("chosen true Report.pdf=changed")) // a field the page never shows
        #expect(await answered([.once]) { try await call("upload", ["ref": "Pictures", "files": [pdf.path, png.path]]) }.said.contains("Report.pdf=changed Photo.png=two"))
        #expect(await answered([.once]) { try await call("upload", ["ref": "Drop files here", "files": [png.path, pdf.path]]) }.said.contains("dropped true Photo.png=two"))
        #expect(await answered([.once]) { try await call("upload", ["ref": "Inner", "files": [png.path]]) }.said.contains("inner two"))
        #expect(await answered([.once]) { try await call("upload", ["ref": "Nothing here", "files": [png.path]]) }.said.contains("doesn't take files"))
        #expect(await answered([.once]) { try await call("upload", ["ref": "Details", "files": [png.path]]) }.said.contains("didn't ask for a file"))
        // In a script, and its question stops the script's clock like any other.
        #expect(await answered([.once]) { try await Exec.run("return await upload({ref: 'Avatar', files: ['\(png.path)'], tab: \(t.num)})", timeout: 5) }.said.contains(#"file "Avatar" value="Photo.png""#))
        // What can't be is said before anybody is asked.
        for (ref, files, why) in [("Avatar", [pdf.path], "takes .png"), ("Avatar", [png.path, png.path], "one file"), ("Attach", [dir.path], "is a folder"), ("Attach", [dir.path + "/none.txt"], "there is no file"), ("Attach", ["Report.pdf"], "full path")] {
            let r = await answered([]) { try await call("upload", ["ref": ref, "files": files]) }
            #expect(r.said.contains(why) && b.agentApprovals.isEmpty, "\(r.said)")
        }
        // A file field isn't clicked any more by hand.
        await #expect { try await call("click", ["ref": "Avatar"]) } throws: { "\($0)".contains("use upload") }
        // The copies go with the tab.
        let copies = t.given.map(\.dir)
        #expect(copies.count == 6 && copies.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
        t.unload()
        #expect(copies.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) })
    }

    @Test func privateFilesNeverLeave() async throws {
        let dir = try folder(["Notes.txt": "a", ".env": "KEY=1", "sub/.hidden/x.txt": "a", "server.pem": "a", "talk.key": "PK\u{3}\u{4}", "real.key": "abc", "id_ed25519": "a", "Vault.kdbx": "a",
                              "plan.txt": "-----BEGIN OPENSSH PRIVATE KEY-----", "Users/ann/Library/Mail/m.txt": "a"])
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createSymbolicLink(at: dir.appending(path: "Innocent.txt"), withDestinationURL: dir.appending(path: ".env"))
        try FileManager.default.createSymbolicLink(at: dir.appending(path: "docs"), withDestinationURL: dir.appending(path: "sub/.hidden"))
        let (_, call) = try await open("<input type=file aria-label=File>")
        let home = NSHomeDirectory(), data = URL.applicationSupportDirectory.appending(path: "Samesame/session.json").path
        for p in [".env", "sub/.hidden/x.txt", "server.pem", "real.key", "id_ed25519", "Vault.kdbx", "plan.txt", "Innocent.txt", "docs/x.txt", "Users/ann/Library/Mail/m.txt", "sub/../.env"].map({ dir.path + "/" + $0 })
            + [data, home + "/Library/none.txt", home + "/library/none.txt", "~/.ssh/config", "/System/Volumes/Data" + home + "/Library/none.txt", "/etc/hosts", "/Library/Preferences/x.plist"] {
            await #expect("\(p)") { try await call("upload", ["ref": "File", "files": [dir.path + "/Notes.txt", p]]) } throws: { "\($0)".contains("never gives") }
        }
        #expect(b.agentApprovals.isEmpty)
        #expect(try Agent.copies([dir.path + "/talk.key"]).about.hasPrefix("talk.key — 4 bytes")) // a Keynote deck isn't a key
        #expect(Agent.plain("bill\u{202E}fdp.exe\n") == "bill·fdp.exe·")
    }

    /// A file is no way around the other rules.
    @Test func uploadIsNoWayAround() async throws {
        let dir = try folder(["a.txt": "a"]), file = dir.appending(path: "a.txt").path
        defer { try? FileManager.default.removeItem(at: dir); b.agentAllowedHosts = [] }
        let (t, call) = try await open("""
            <form method=post onsubmit="document.title='PAID'; return false"><input type=file aria-label=Print onchange="this.form.requestSubmit()"><button>Place order</button></form>
            <button onclick="document.title='PAID'">Buy</button><button onclick="document.title='SENT'">Send all</button>
            <form method=post><textarea aria-label=Words>dear Ana</textarea><input type=file aria-label=Enclosure><button>Go</button></form>
            """)
        for ref in ["Print", "Buy"] { await #expect("\(ref)") { try await call("upload", ["ref": ref, "files": [file]]) } throws: { "\($0)".contains("never lets agents pay") } }
        #expect(b.agentApprovals.isEmpty)
        // A button that sends is asked about as such, after the file.
        let r = await answered([.once, .deny]) { try await call("upload", ["ref": "Send all", "files": [file]]) }
        #expect(r.asked.count == 2 && r.asked[1].text.contains("click “Send all”") && r.said.contains("declined") && t.webView.title == "")
        // One that only takes files is part of the same question, and "always" on the site is kept.
        let (_, plain) = try await open("<button onclick='f.click()'>Upload</button><input type=file id=f hidden>")
        let once = await answered([.always]) { try await plain("upload", ["ref": "Upload", "files": [file]]) }
        #expect(once.asked.count == 1 && once.said.contains("gave a.txt"), "\(once.said)")
        #expect(try await plain("upload", ["ref": "Upload", "files": [file]]).contains("gave a.txt") && b.agentApprovals.isEmpty)
        b.agentAllowedHosts = []
        // What the page may send off along with the file is shown.
        #expect(await answered([.deny]) { try await call("upload", ["ref": "Enclosure", "files": [file]]) }.asked.first?.detail?.contains("Words: dear Ana") == true)
        // The control changed while the user was thinking.
        let swapped = await answered([.once], meanwhile: { _ = try? await t.webView.evaluateJavaScript("document.querySelector('[aria-label=Enclosure]').setAttribute('aria-label', 'Other')") }) { try await call("upload", ["ref": "Enclosure", "files": [file]]) }
        #expect(swapped.said.contains("page changed"))
        // Not on a closed site, and not for who only looks.
        t.url = URL(string: "https://online.mybank.kz/")
        await #expect { try await call("upload", ["ref": "Other", "files": [file]]) } throws: { "\($0)".contains("closed to agents") }
        t.url = nil
        Agent.programs["looker"] = .init(name: "X", path: "", by: "M", level: .look)
        defer { Agent.forget("looker") }
        await #expect { try await Agent.$program.withValue("looker") { try await call("upload", ["ref": "Other", "files": [file]]) } } throws: { "\($0)".contains("only look") }
        #expect(t.given.isEmpty && b.agentApprovals.isEmpty)
    }

    @Test func filesFromThePage() async throws {
        let p = Process(), out = Pipe(), dir = try folder(["x": ""])
        p.executableURL = URL(filePath: "/usr/bin/env")
        p.arguments = ["python3", "-I", URL(filePath: #filePath).deletingLastPathComponent().appending(path: "slow-server.py").path]
        p.standardOutput = out
        try p.run()
        let before = UserDefaults.standard.string(forKey: Prefs.downloadsPath)
        UserDefaults.standard.set(dir.path, forKey: Prefs.downloadsPath)
        defer { p.terminate(); UserDefaults.standard.set(before, forKey: Prefs.downloadsPath); try? FileManager.default.removeItem(at: dir); b.downloads = []; b.agentAllowedHosts = []; Agent.carried = [:] }
        let site = "http://127.0.0.1:" + String(decoding: out.fileHandleForReading.availableData, as: UTF8.self).split(separator: "\n")[0]
        let html = """
            <a href="\(site)/file">Report</a><a href="\(site)/gone">Lost</a><a href="https://online.mybank.kz/s.pdf">Statement</a><a href="\(site)/file">Delete old report</a>
            <button onclick="setTimeout(() => location.href = '\(site)/plain', 300)">Export</button><button onclick="1">Nothing</button>
            <button onclick="const a = document.createElement('a'); a.href = window.URL.createObjectURL(new Blob(['made here'])); a.download = 'made.txt'; a.click()">Make</button>
            """
        let (t, call) = try await open(html)
        func have(_ name: String) -> Int? { (try? Data(contentsOf: dir.appending(path: name)))?.count }
        // A link: asked under the file's own name, waited for, and told where it is.
        let link = await answered([.once]) { try await call("download", ["ref": "Report"]) }
        #expect(link.asked.first?.text.contains("save the file “big.bin”") == true && link.said.hasPrefix("saved big.bin (4") && link.said.hasSuffix(dir.path + "/big.bin"), "\(link.said)")
        #expect(have("big.bin") == 1 << 22)
        #expect(await answered([.once]) { try await call("download", ["ref": "Export"]) }.said.contains(dir.path + "/big 2.bin"))
        #expect(await answered([.once]) { try await call("download", ["ref": "Make"]) }.said.contains("saved made.txt (9 bytes)"))
        #expect(await answered([.deny]) { try await call("download", ["ref": "Make"]) }.said.contains("declined to save"))
        #expect(await answered([]) { try await call("download", ["ref": "Lost"]) }.said.contains("answered 404"))
        #expect(await answered([]) { try await call("download", ["ref": "Statement"]) }.said.contains("closed to agents"))
        #expect(await answered([.deny]) { try await call("download", ["ref": "Delete old report"]) }.asked.first?.text.contains("click “Delete old report”") == true) // the address may do what it says
        #expect(b.downloads.count == 3 && have("made 2.txt") == nil && b.agentApprovals.isEmpty)

        // One that takes long: how far it is, and the same call again waits on.
        b.agentAllowedHosts = ["this page|download"]
        let s = Saving(by: "x")
        await t.webView.fetch(URLRequest(url: URL(string: site + "/file")!)) { d in
            (s.download, t.saving) = (d, s)
            d.delegate = t
        }
        #expect(try await until { s.item != nil })
        #expect(try await Agent.saved(s, t, wait: 0.3).contains("“big 3.bin” is still coming: "))
        #expect(try await call("download", [:]).contains("saved big 3.bin"))
        // A click that turns out to give a file says so, and what became of it.
        #expect(try await call("click", ["ref": "Make"]).contains("call download with tab \(t.num)"))
        #expect(try await call("download", [:]).contains("saved made 2.txt"))
        b.agentAllowedHosts = []
        // In the user's own tab the file is asked about just the same.
        t.agent = false
        Agent.lend(t, to: Agent.session)
        #expect(await answered([.once, .deny]) { try await call("click", ["ref": "Make"]) }.asked.last?.text.contains("save the file “made.txt”") == true)
        #expect(have("made 3.txt") == nil)
    }
}
