import SwiftUI
import WebKit

// Two more things an agent can't do on its own: come in from outside unannounced, and carry what it read on one site to another.

// MARK: Who is calling

/// The program at the other end of the socket, from the system's own list of processes: what it calls itself doesn't count.
/// Good against programs the user forgot about or never meant to let in. One running as the user that lies about its file
/// name could already read the browser's files, so nothing here tries to stop that.
struct Peer: Sendable, Equatable {
    /// Blue's own agent (its chat, its tasks), which it started itself.
    var own = false
    /// "Claude in Orca".
    var name = ""
    /// "Claude".
    var short = ""
    /// The files it runs from; "" when only a shell or Terminal is known, and then anything could be behind it.
    var path = ""
    /// Who signed the program itself (`team(of:)`), and its file.
    var team = "", file = ""
    var isKnown: Bool { !path.isEmpty }
    /// What an answer is kept for: the program and its maker, wherever it runs; without one the files, so another program with the same name is a new one.
    var key: String { team.isEmpty ? name + "\n" + path : short + "\n" + team }

    static func of(_ fd: Int32) -> Peer {
        var pid: pid_t = 0, size = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(fd, 0 /* SOL_LOCAL */, 2 /* LOCAL_PEERPID */, &pid, &size) == 0 else { return Peer(name: L("A program")) }
        var chain: [(path: String, pid: pid_t, binary: Bool)] = []
        for _ in 0..<40 where pid > 1 {
            if pid == getpid() { return Peer(own: true) }
            let (path, binary) = program(pid)
            chain.append((path, pid, binary))
            var info = proc_bsdinfo()
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 else { break }
            pid = pid_t(info.pbi_ppid)
        }
        let paths = chain.map(\.path), files = files(paths), own = own(paths), app = app(paths)
        let it = chain.first { own == nil ? app != nil && $0.path.hasPrefix(app! + ".app/") : $0.path == own }
        return Peer(name: name(paths), short: title(paths), path: files, team: !files.isEmpty && it?.binary == true ? team(of: it!.pid) : "", file: it?.path ?? "")
    }

    private static let shells: Set = ["blue", "sh", "zsh", "bash", "fish", "dash", "login", "env", "sudo", "tmux", "script", "node", "python", "python3", "bun", "deno", "npx", "npm", "npm-cli.js", "npx-cli.js", "uv", "make", "caffeinate", "perl", "ruby", "php", "osascript"]
    private static let known = ["claude": "Claude", "codex": "Codex", "codex-acp": "Codex", "commandcode": "Command Code", "command-code": "Command Code", "gemini": "Gemini", "gemini-cli": "Gemini", "cursor-agent": "Cursor"]

    /// What a file is called by people: "…/claude/versions/2.1.352" is claude, "…/foo-mcp/dist/index.js" is foo-mcp.
    private static func called(_ path: String) -> String {
        let plain: Set = ["versions", "bin", "dist", "build", "src", "lib", "out", "index.js", "index.mjs", "index.ts", "cli.js", "cli.mjs", "main.js", "server.js", "main.py", "server.py", "__main__.py", "cli.py"]
        return path.split(separator: "/").last { p in !p.allSatisfy { $0.isNumber || $0 == "." } && !plain.contains(String(p)) }.map(String.init) ?? ""
    }

    /// Paths from the caller up to the app it runs in.
    private static func app(_ chain: [String]) -> String? { chain.first { $0.contains(".app/") && !$0.hasSuffix("/MacOS/blue") }?.components(separatedBy: ".app/").first }
    private static func own(_ chain: [String]) -> String? { chain.first { !$0.contains(".app/") && !called($0).isEmpty && !shells.contains(called($0)) } }

    private static func title(_ chain: [String]) -> String {
        guard let own = own(chain).map(called) else { return app(chain)?.split(separator: "/").last.map(String.init) ?? "A program" }
        return known[own.lowercased()] ?? String(own.prefix(40))
    }

    static func name(_ chain: [String]) -> String {
        let app = app(chain)?.split(separator: "/").last.map(String.init), shown = title(chain)
        return app == nil || app == shown ? shown : L("\(shown) in \(app!)")
    }

    /// Without version numbers, so an update is still the same program.
    static func files(_ chain: [String]) -> String {
        let terminals = ["Terminal", "iTerm", "Ghostty", "kitty", "WezTerm", "Alacritty", "Warp", "Hyper"]
        let app = app(chain), own = own(chain)?.split(separator: "/").filter { !$0.allSatisfy { $0.isNumber || $0 == "." } }.joined(separator: "/")
        if own == nil, app == nil || terminals.contains(where: { app!.hasSuffix("/" + $0) }) { return "" }
        return [own.map { "/" + $0 }, app.map { $0 + ".app" }].compactMap(\.self).joined(separator: "\n")
    }

    /// A script's own file rather than the node or python that runs it.
    private static func program(_ pid: pid_t) -> (path: String, binary: Bool) {
        var buffer = [CChar](repeating: 0, count: 4096)
        let gone = proc_pidpath(pid, &buffer, UInt32(buffer.count)) <= 0 // its file was replaced by an update while it runs
        let path = String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
        guard gone || ["node", "bun", "deno"].contains((path as NSString).lastPathComponent) || path.contains("ython") else { return (path, true) }
        var mib = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return (path, true) }
        var raw = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &raw, &size, nil, 0) == 0 else { return (path, true) }
        // argc, the program, then the arguments, all ending in zeros.
        let words = raw[4..<size].split(separator: 0).prefix(4).map { String(decoding: $0, as: UTF8.self) }
        // What it was started as; a link there leads to the new file.
        if gone { return (words.first.map { URL(filePath: $0).resolvingSymlinksInPath().path } ?? "", true) }
        return words.dropFirst(2).first { !$0.hasPrefix("-") }.map { ($0, false) } ?? (path, true)
    }
}

extension Agent {
    // MARK: What it carries

    /// Sites with something of the user's that a conversation has read, and where it may take it.
    struct Carried {
        var from: Set<String> = [], to: Set<String> = []
        /// Those of `from` with letters, papers and money: after them even clicks on a strange site are asked.
        var deep: Set<String> = []
        mutating func add(_ o: Carried) { from.formUnion(o.from); deep.formUnion(o.deep) }
    }
    static var carried: [String: Carried] = [:]

    /// Mail, papers, chats and money, whatever the page looks like.
    private static let personal = #"(^|\.)(x|twitter|chatgpt|claude|perplexity|fastmail|hey|tuta|zoom|jira|dropbox|box|vk|ok|avito|kaspi|egov)\.|(^|\.)(outlook|office|office365|sharepoint|teams|onedrive|live|mail|e|inbox|webmail|calendar|docs|drive|contacts|photos|messages|account|accounts|my|lk|online|dashboard|admin)\.|bank|(^|\.)(slack|notion|linear|discord|telegram|whatsapp|messenger|facebook|instagram|linkedin|icloud|dropbox|figma|paypal|wise|revolut|stripe|gosuslugi|egov|airtable|trello|asana|atlassian|proton)\."#

    /// Things on this Mac or its network.
    static func isLocal(_ host: String) -> Bool {
        host.range(of: #"^(localhost|127\.|0\.|10\.|169\.254\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.|\[|[^.]+$)|:|\.(local|localhost|internal|lan|home|ts\.net|corp|intranet)$"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Large sites where an address or a search tells nobody but them.
    private static let harmless: Set = ["google.com", "bing.com", "duckduckgo.com", "yandex.ru", "ya.ru", "brave.com", "kagi.com", "wikipedia.org", "youtube.com", "github.com", "stackoverflow.com",
                                        "amazon.com", "apple.com", "microsoft.com", "mozilla.org", "reddit.com", "npmjs.com", "pypi.org", "openstreetmap.org", "booking.com", "imdb.com"]

    /// After a call that showed the agent a page.
    static func noteRead(_ tool: String, _ t: Tab) async {
        guard !["tabs", "close", "task", "session_list", "session_stop", "run"].contains(tool), let host = t.url?.host() else { return }
        let site = registrable(host)
        if carried[session]?.deep.contains(site) == true || t.agent && isHarmless(host, t.url) { return }
        let kept = browser?.tabs.contains { !$0.agent && $0.kind != .today && $0.url?.host().map(registrable) == site } == true // a favorite or a pinned tab
        if !t.agent || isLocal(host) || host.range(of: personal, options: [.regularExpression, .caseInsensitive]) != nil {
            carried[session, default: .init()].deep.insert(site)
            carried[session, default: .init()].from.insert(site)
        } else if carried[session]?.from.contains(site) == true { return } else if kept { carried[session, default: .init()].from.insert(site) }
        else if (try? await page(t, "return signedIn()")) as? Bool == true { carried[session, default: .init()].from.insert(site) }
    }

    /// Only a search there: the same sites also have redirects, and pages anyone can put up (script.google.com).
    private static func isHarmless(_ host: String, _ url: URL? = nil) -> Bool {
        let bare = host.replacing(/^(www|m)\./, with: "")
        guard harmless.contains(bare) || bare.hasSuffix(".wikipedia.org") else { return false }
        guard let url else { return true }
        return url.path.range(of: #"^/(\w\w/)?(search|find|results|s|wiki|w|html|maps|searchresults[^/]*)?(/|$)"#, options: .regularExpression) != nil
            && url.query(percentEncoded: false)?.contains(/(^|&)q=\s*[!\\]/) != true // a DuckDuckGo bang goes on elsewhere
    }

    /// A site the user goes to by themselves. Its own pages may still show strangers' words, so what is typed there is asked all the same.
    private static func isVisited(_ site: String) -> Bool {
        guard let browser else { return false }
        return browser.tabs.contains { !$0.agent && !$0.isPrivate && $0.url?.host().map(registrable) == site } || browser.bookmarks.contains { $0.url.host().map(registrable) == site }
    }

    /// An address the agent didn't make up can't have been made to carry something: one from a page of another site, or the user's own words.
    /// The site's own links don't count: a page can list one for every letter.
    private static func isGiven(_ url: URL) async -> Bool {
        let bare = url.host().map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 } ?? ""
        if bare == registrable(bare), url.path.count < 2, url.query == nil, url.fragment == nil, url.user == nil { return true }
        guard let browser else { return false }
        let s = url.absoluteString, chat = (browser.tasks + browser.store.windows.map(\.chat)).first { $0.id.uuidString == session && $0.givenBy == nil }
        if chat?.items.contains(where: { $0.role == .user && $0.text.contains(s.replacing(/^https?:\/\//, with: "")) }) == true { return true }
        let site = registrable(url.host() ?? "")
        for t in browser.tabs where t.isLoaded && !t.isPrivate && registrable(place(t)) != site && (t.agent || t.lent[session] == place(t)) {
            if (try? await page(t, "return [...document.links].some(a => a.href === u)", ["u": s])) as? Bool == true { return true }
        }
        return false
    }

    /// The question before something this conversation read could leave for another site; nil = nothing to ask.
    static func carries(_ tool: String, _ args: [String: Any]) async throws -> (Question, to: String)? {
        guard let c = carried[session], !c.from.isEmpty else { return nil }
        let to: String, what: String
        var payload: String
        switch tool {
        case "open", "navigate":
            let url = try webURL(args["url"] as? String ?? "")
            (to, payload, what) = (registrable(url.host() ?? ""), url.absoluteString, L("open this address"))
        case "type", "fill":
            let t = try target(args)
            payload = tool == "type" ? args["text"] as? String ?? "" : try fields(args).sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: "\n")
            (to, what) = (registrable(place(t)), L("type this into tab \(t.num)"))
        case "dialog":
            let t = try target(args)
            (to, payload, what) = (registrable(place(t)), args["text"] as? String ?? "", L("answer the page in tab \(t.num)"))
        case "click", "press", "hover", "download", "scroll", "drag": // letter by letter, or a link for each: slow, but it adds up
            let t = try target(args)
            (to, payload, what) = (registrable(place(t)), tool == "scroll" ? "down" : args[tool == "press" ? "key" : tool == "drag" ? "from" : "ref"] as? String ?? "", L("work on this page in tab \(t.num)"))
        default: return nil
        }
        let opens = tool == "open" || tool == "navigate", types = tool == "type" || tool == "fill" || tool == "dialog"
        let from = (opens || types ? c.from : c.deep).subtracting([to]).sorted()
        guard !from.isEmpty, !to.isEmpty, !payload.isEmpty, !c.to.contains(to), types || !isVisited(to) else { return nil }
        if opens { if let url = URL(string: payload), isHarmless(url.host() ?? "", url) { return nil } } else if isHarmless(try place(target(args))) { return nil }
        if opens, let url = URL(string: payload), await isGiven(url) { return nil }
        if !opens, !types { payload = "" }
        return (Question(what: L("\(what). It has read \(from.prefix(3).joined(separator: ", ")), and could be passing something of yours on. A yes is for this site until the conversation ends"), host: to, always: false, detail: payload.isEmpty ? nil : payload, kind: "carry"), to)
    }
}

// MARK: Settings → Agents

struct AgentsSettings: View {
    @Environment(Browser.self) private var browser
    @AppStorage(Agent.modeKey) private var mode = Agent.mode
    @AppStorage(Agent.enabledKey) private var enabled = true
    @AppStorage(Prefs.agentSound) private var sound = true
    @AppStorage(ChatHistory.daysKey) private var days = 0
    @AppStorage(Journal.daysKey) private var journal = 90
    @AppStorage(Agent.scriptsKey) private var scripts = true
    @State private var programs = Self.listed
    @State private var site = ""

    var body: some View {
        Form {
            Section {
                Picker("Agents", selection: $mode) {
                    Text("Ask").tag(Agent.Mode.ask)
                    Text("Auto").tag(Agent.Mode.auto)
                    Text("Rarely").tag(Agent.Mode.rarely)
                }
                .pickerStyle(.segmented)
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text(modeText)
                    Text("Never done by an agent, and there is nothing to allow: paying, ordering, subscribing. It stops there and leaves the step to you. Asked in all three: running scripts, pasting your clipboard, saving files, giving a site a file of yours, signing in, and taking what it read on a site of yours to another site. Never shown to it: private tabs, passwords, one-time codes, card numbers, and pages with a wallet’s recovery phrase or a private key. Never given to a site: keys, hidden files and what is in Library.")
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                let rules = (browser.agentAllowedHosts.map { ($0, true) } + browser.agentNever.map { ($0, false) }).sorted { $0.0 < $1.0 }
                ForEach(rules, id: \.0) { rule, allowed in
                    Removable(help: L("Ask again"), remove: { if allowed { browser.agentAllowedHosts.remove(rule) } else { browser.agentNever.remove(rule) } }) {
                        let parts = rule.split(separator: "|", maxSplits: 1).map(String.init)
                        Text(parts[0])
                        Text(Self.what(parts.count > 1 ? parts[1] : "use")).foregroundStyle(.secondary)
                        Spacer()
                        Text(rule.hasSuffix("|open") ? "Opened" : allowed ? "Without asking" : "Never").foregroundStyle(allowed ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
                    }
                }
                HStack {
                    TextField("Site", text: $site, prompt: Text("bank.example").foregroundStyle(.tertiary)).labelsHidden().onSubmit(never)
                    if let host, Agent.isClosed(host) { Button("Open to Agents") { Agent.setClosed(false, host); site = "" } } else { Button("Never Here", action: never).disabled(host == nil) }
                }
            } header: { Text("Sites") } footer: {
                Text("“Always” and “Never” from the questions are kept here. Hold ⌥ in a question for Never. A site added here is closed to agents altogether. Closed from the start: banks, wallets and exchanges, government accounts, medical records and password stores. To open one, enter it here or press ⌘E on the site.").font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle(isOn: $enabled) { Named(L("Let agents from other programs use Blue"), L("Through MCP and the blue command. The chat works either way.")) }
                ForEach(programs, id: \.key) { key, grant in
                    Removable(help: L("Ask when it comes again"), remove: { Agent.forget(key); programs = Self.listed }) {
                        Picker(selection: Binding(get: { grant.level }, set: { Agent.set($0, for: key); programs = Self.listed })) {
                            Text("Works").tag(Agent.Level.work)
                            Text("Only Looks").tag(Agent.Level.look)
                            Text("Off").tag(Agent.Level.off)
                        } label: { Named(grant.name, Self.about(key, grant)) }
                    }
                    .disabled(!enabled)
                }
            } header: { Text("Programs") } footer: {
                Text("A program is asked about when it first comes, and known by its maker’s signature, not by the name it gives. One that only looks opens and reads pages, but presses and types nothing. A program that stops coming is forgotten: after 30 days, or 7 if nobody signed it.").font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle(isOn: $scripts) { Named(L("Agents may ask to run scripts"), L("Each one is shown to you first, and its page is cut off from the internet. Off: not even asked.")) }
                Toggle(isOn: $sound) { Named(L("Sound when it needs you"), L("Beside a notification, when another app is in front.")) }
                Picker("Keep chats", selection: $days) {
                    Text("The Last \(ChatHistory.keep)").tag(0)
                    Text("For a Month").tag(30)
                    Text("For a Week").tag(7)
                    Text("For a Day").tag(1)
                }
                .onChange(of: days) { ChatHistory.tidy() }
            }
            Section {
                Picker("Keep the journal", selection: $journal) {
                    Text("For a Year").tag(365)
                    Text("For 3 Months").tag(90)
                    Text("For a Month").tag(30)
                    Text("Off").tag(0)
                }
                .onChange(of: journal) { browser.tidyJournal() }
                LabeledContent("Journal") { Button("Show") { browser.openJournal(); browser.raise() } }
            } footer: {
                Text("Pages agents opened, what they pressed and sent, where they signed in, and your answers. Only on this Mac.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var modeText: String {
        switch mode {
        case .ask: L("Every click and every word typed is asked, in the agent's own tabs too.")
        case .auto: L("Its own tabs are its own. Your tabs, and sending, submitting or deleting anything, are asked.")
        case .rarely: L("It reads your tabs and works in them freely. Sending, submitting or deleting anything is still asked.")
        }
    }

    private var host: String? {
        let s = site.trimmingCharacters(in: .whitespaces).lowercased()
        return (URL(string: s.contains("://") ? s : "https://" + s)?.host()).flatMap { $0.contains(".") ? ($0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0) : nil }
    }
    private func never() {
        guard let host else { return }
        Agent.setClosed(true, host)
        site = ""
    }

    private static var listed: [(key: String, grant: Agent.Grant)] {
        Agent.programs.merging(Agent.visitors) { kept, _ in kept }.map { ($0.key, $0.value) }.sorted { ($0.grant.name, $0.key) < ($1.grant.name, $1.key) }
    }
    private static func about(_ key: String, _ g: Agent.Grant) -> String {
        let who = !g.by.isEmpty ? L("Signed by \(g.by)") : g.path.isEmpty ? L("Unknown program") : g.path.replacingOccurrences(of: NSHomeDirectory(), with: "~").replacingOccurrences(of: "\n", with: ", ")
        return who + " · " + (Agent.programs[key] == nil ? L("until Blue quits") : L("last came \(g.used.formatted(date: .abbreviated, time: .omitted))"))
    }

    static func what(_ kind: String) -> String {
        switch kind {
        case "use": L("reading and using your tab")
        case "all": L("everything")
        case "open": L("closed from the start, opened by you")
        case "submit": L("submitting forms")
        case "send": L("sending")
        case "delete": L("deleting")
        case "pay": L("paying")
        case "script": L("running scripts")
        case "download": L("saving files")
        case "arrange": L("rearranging")
        case "drawing": L("clicking in its drawings")
        case "upload": L("giving it files from your Mac")
        case "paste": L("pasting your clipboard")
        case "carry": L("bringing things from other sites")
        case "sign in": L("signing in with your passwords")
        case "access": L("letting apps into your account")
        default: L("buttons it can't name")
        }
    }
}
