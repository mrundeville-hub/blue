import Foundation
import Security

// Which programs may use Blue and for what, and which sites no agent gets to see.

extension Peer {
    /// The company Apple vouches for (its team), asked of the kernel, which checked the signature when the program started.
    /// So neither a program's words, nor its file (Claude Code replaces its own while it runs), nor a made-up signature count.
    /// "" = nobody known, or a program that lets others put code into it.
    static func team(of pid: pid_t) -> String {
        typealias Ask = @convention(c) (pid_t, UInt32, UnsafeMutableRawPointer?, Int) -> Int32
        guard let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "csops") else { return "" }
        let ask = unsafeBitCast(f, to: Ask.self)
        var status: UInt32 = 0, category: UInt32 = 0, team = [UInt8](repeating: 0, count: 64)
        guard ask(pid, 0, &status, 4) == 0, status & 0x1_0001 == 0x1_0001, status & 0x1000_0000 == 0, // valid, hardened, not debugged
              ask(pid, 17, &category, 4) == 0, category == 4 || category == 6, // App Store, Developer ID
              ask(pid, 14, &team, team.count) == 0 else { return "" }
        return String(decoding: team.dropFirst(8).prefix { $0 != 0 }, as: UTF8.self)
    }

    /// "Anthropic PBC", from the certificate in the program's file; the team's number when that can't be read.
    static func company(_ team: String, _ path: String) -> String {
        var code: SecStaticCode?, rule: SecRequirement?, info: CFDictionary?
        guard SecStaticCodeCreateWithPath(URL(filePath: path) as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString("anchor apple generic and certificate leaf[subject.OU] = \"\(team)\"" as CFString, [], &rule) == errSecSuccess,
              SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSDoNotValidateExecutable | kSecCSDoNotValidateResources), rule) == errSecSuccess,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let leaf = ((info as? [String: Any])?[kSecCodeInfoCertificates as String] as? [SecCertificate])?.first,
              let name = SecCertificateCopySubjectSummary(leaf) as String? else { return team }
        return name.replacing(#/^[^:]*:\s/#, with: "").replacing(#/\s\(\w+\)$/#, with: "")
    }
}

extension Agent {
    // MARK: Programs

    /// Off; reading in tabs of its own, and yours after a yes; everything the settings allow.
    enum Level: String, Codable { case off, look, work }

    struct Grant: Codable, Equatable {
        let name: String, path: String
        /// Who signed it, "" = nobody.
        let by: String
        var level: Level
        var used = Date.now
        /// Forgotten after so many days without coming: a yes from long ago is nobody's wish any more.
        var days: Int { by.isEmpty ? 7 : 30 }
    }

    static let programsKey = "agentPrograms"
    /// Kept answers, by `Peer.key`.
    static var programs: [String: Grant] {
        get { UserDefaults.standard.data(forKey: programsKey).flatMap { try? JSONDecoder().decode([String: Grant].self, from: $0) } ?? [:] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: programsKey) }
    }
    /// Answers for this run of Blue, and questions still open.
    private(set) static var visitors: [String: Grant] = [:]
    private static var asking: [String: Task<Void, Never>] = [:]

    /// The program a call came from ("" = Blue's own agents).
    @TaskLocal static var program = ""

    /// nil = not asked yet, or so long ago that it is asked again.
    static func level(of key: String) -> Level? {
        guard !key.isEmpty else { return .work }
        guard var g = programs[key] else { return visitors[key]?.level }
        let idle = Date.now.timeIntervalSince(g.used) / 86400
        if g.level != .off, idle > Double(g.days) { programs[key] = nil; return nil }
        if idle > 0.5 { g.used = .now; programs[key] = g }
        return g.level
    }

    static func set(_ level: Level, for key: String) {
        if programs[key] != nil { programs[key]?.level = level } else { visitors[key]?.level = level }
    }
    static func forget(_ key: String) { programs[key] = nil; visitors[key] = nil }

    /// The first time a program comes, the user says whether it may use the browser, and for what.
    static func letsIn(_ peer: Peer) async -> Bool {
        if peer.own { return true }
        if let known = level(of: peer.key) { return known != .off }
        guard let browser else { return false }
        let ask = asking[peer.key] ?? Task {
            let by = peer.team.isEmpty ? "" : Peer.company(peer.team, peer.file)
            var words = [L("It works in tabs of its own, signed in as you. It asks before it sends or deletes anything, and it can never pay.")]
            words.append(!by.isEmpty ? L("Signed by \(by).") : peer.isKnown ? L("Nobody Apple knows has signed it, so make sure you know this program.") : L("Blue can't tell what runs behind it, so a yes holds until Blue quits."))
            if by.isEmpty, let real = programs.values.first(where: { $0.name == peer.short && !$0.by.isEmpty }) {
                words.append(L("Careful: the \(peer.short) you let in before is signed by \(real.by), and this one isn't."))
            }
            await $caller.withValue(peer.short.isEmpty ? peer.name : peer.short) {
                let a = await browser.ask(words.joined(separator: "\n"), host: "", always: peer.isKnown, detail: by.isEmpty && peer.isKnown ? peer.path : nil, program: true)
                let g = Grant(name: peer.short, path: peer.path, by: by, level: a == .look ? .look : a == .once || a == .always ? .work : .off)
                if peer.isKnown, a == .always || a == .look { programs[peer.key] = g } else { visitors[peer.key] = g }
            }
        }
        asking[peer.key] = ask
        await ask.value
        asking[peer.key] = nil
        return level(of: peer.key).map { $0 != .off } ?? false
    }

    /// What a program that only looks may call; whatever is new here has to be let in by name.
    private static let looking: Set = ["tabs", "open", "navigate", "back", "close", "show", "snapshot", "text", "screenshot", "wait", "run", "handoff", "session_list"]

    /// Asked at every call, those inside a `run` too: a change in Settings counts at once.
    static func checkLevel(_ tool: String, on t: Tab? = nil) throws {
        switch level(of: program) {
        case .work: return
        case .look where looking.contains(tool) && (t?.agent != false || !moves.contains(tool)): return
        case .look: throw AgentError("The user lets \(caller) only look: open pages by their address and read them. Say what is to be done, or call handoff so they do it. They can change this in Blue → Settings → Agents.")
        case .off, nil: throw AgentError("The user hasn't let \(caller) use Blue. They can in Settings → Agents.")
        }
    }

    /// Settings → Agents: whether agents may ask to run scripts at all.
    static let scriptsKey = "agentScripts"
    static var scripts: Bool { UserDefaults.standard.object(forKey: scriptsKey) as? Bool ?? true }

    // MARK: Closed sites

    /// Banks, wallets and exchanges, government accounts, medical records and password stores.
    /// ponytail: a list of names and habits, not every bank there is; the rest the user closes with ⌘E.
    static func isSensitive(_ host: String) -> Bool { bare(host).contains(sensitive) }

    nonisolated(unsafe) private static let sensitive = {
        let end = #"(\.(com|co|net|org|gov))?\.[a-z]{2,12}$"#
        let names = "chase|wellsfargo|citi|capitalone|americanexpress|hsbc|barclays|natwest|lloyds|santander|bbva|ing|commerzbank|sparkasse|postfinance|ubs|revolut|wise|monzo|n26|paypal|venmo|payoneer|skrill|sber|sberbank|tinkoff|vtb|gazprombank|raiffeisen|kaspi|jusan|homecredit|yoomoney|coinbase|binance|kraken|bybit|okx|bitget|kucoin|robinhood|schwab|fidelity|vanguard|etrade|interactivebrokers|doctolib|zocdoc|damumed|gosuslugi|nalog|lastpass"
        let own = #"login\.gov|id\.me|nalog\.gov\.ru|emias\.info|egov\.kz|tunduk\.kg|salyk\.kg|diia\.gov\.ua|accounts?\.gov\.uk|passwords\.google\.com|vault\.bitwarden\.(com|eu)|(my|start)\.1password\.(com|eu|ca)|app\.dashlane\.com|pass\.proton\.me|lk\.mos\.ru"#
        return try! Regex(#"\.bank$|(^|\.)(?!(world|data|food|blood|power)-?bank)([a-z0-9-]*bank|bank-?of[a-z0-9-]*)"# + end + "|(^|\\.)(\(names))" + end + "|(^|\\.)(\(own))$"
            + #"|(^|\.)(login|secure|sign-?in|accounts?|my|id|sa)\.([a-z0-9-]+\.)*gov(\.[a-z]{2})?$|(^|\.)(mychart[a-z0-9-]*|patient-?portal|my-?health[a-z0-9-]*)\."#)
    }()

    private static func bare(_ host: String) -> String {
        let h = host.lowercased().trimmingCharacters(in: ["."])
        return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
    }
    private static func rules(_ list: Set<String>?, _ kind: String, over host: String) -> Set<String> {
        let h = bare(host)
        return (list ?? []).filter { $0.hasSuffix("|" + kind) && (h == $0.dropLast(kind.count + 1) || h.hasSuffix("." + $0.dropLast(kind.count + 1))) }
    }

    /// Closed by the user, with everything under it.
    static func isShut(_ host: String) -> Bool { !rules(browser?.agentNever, "all", over: host).isEmpty }
    /// Closed to agents altogether: by the user, or for what it is until the user opens it.
    static func isClosed(_ host: String) -> Bool { isShut(host) || isSensitive(host) && rules(browser?.agentAllowedHosts, "open", over: host).isEmpty }

    static func setClosed(_ closed: Bool, _ host: String) {
        guard let browser else { return }
        browser.agentNever.subtract(rules(browser.agentNever, "all", over: host))
        browser.agentAllowedHosts.subtract(rules(browser.agentAllowedHosts, "open", over: host))
        if closed {
            browser.agentAllowedHosts.remove(bare(host))
            if !isSensitive(host) { browser.agentNever.insert(bare(host) + "|all") }
        } else if isSensitive(host) { browser.agentAllowedHosts.insert(registrable(bare(host)) + "|open") } // its sign-in lives next door
    }

    /// `t`: a tab the user brought to this chat themselves is theirs to show, unless they closed the site.
    static func refuseClosed(_ host: String, _ t: Tab? = nil) throws {
        if isShut(host) { throw AgentError("The user has closed \(host) to agents.") }
        if isClosed(host), t.map({ !$0.agent && $0.lent[session] == place($0) }) != true {
            throw AgentError("\(host) is closed to agents: it looks like a bank, wallet, government account, medical or password site. Only the user can open it, with ⌘E on the site or in Blue → Settings → Agents. Leave this part to them and don't look for another way.")
        }
    }
}
