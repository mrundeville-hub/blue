import CFNetwork
import Foundation
import JavaScriptCore
import SwiftUI
import WebKit

// What keeps an agent harmless when a page talks it into something. None of it relies on the model behaving:
// - addresses: web pages only, so no local files and no javascript: URLs;
// - private tabs don't exist for it; the user's tabs open to it after a yes, or when the user brings them to the chat;
// - passwords, codes and card numbers leave the page as dots (`veil` in the page library, `hidingSecrets` for pictures);
// - a page with a wallet's recovery phrase or a private key is closed to it (`refuseKeys`);
// - paying, ordering and subscribing are refused, whatever the settings and without a question: they are the user's own (`refusePaying`);
// - files of the user's go to a page only after a yes, for the call or for the site, and private ones never (AgentFiles.swift);
// - sending and deleting is judged by what a control does, not only by its label, and asked until the user says "always" on that site;
// - an agent Blue starts runs in a macOS sandbox without the user's files, keys or other apps.

extension Agent {
    /// What to ask the user. `always`: the answer may be kept for the site. `detail`: the whole script or CSS.
    /// `works`: a yes lets it work in this tab of the user's until the task is over.
    /// `kind`: use, submit, send, delete, script, upload, download or carry; answers are kept for a site and a kind.
    struct Question { let what: String, host: String, always: Bool, detail: String?; var kind = "use", works = false }

    static let reads: Set = ["snapshot", "text", "screenshot", "wait", "hover", "scroll"], moves: Set = ["navigate", "back", "close"]
    static let acts: Set = ["click", "type", "fill", "press", "dialog", "eval", "boost", "upload", "download", "save", "drag"]

    static func place(_ t: Tab) -> String { t.url?.host() ?? L("this page") }

    /// What the controls an action touches say about money (`money` in the page library).
    struct Deed {
        var deeds: [String] = [], sends: [String] = [], plain: [String] = [], sum = false
        mutating func add(_ about: [String: Any]?) {
            deeds += about?["deeds"] as? [String] ?? []
            sends += about?["sends"] as? [String] ?? []
            if let p = about?["plain"] as? String, !p.isEmpty { plain.append(p) }
            sum = sum || about?["sum"] as? Bool == true
        }
    }

    /// Agents don't pay: no setting and no "yes" opens this. They may fill a cart; from the checkout on it is the user's.
    /// ponytail: judged by words, addresses and card fields, so a pay button that hides all three is only asked about like any other.
    static func refusePaying(_ t: Tab, _ tool: String, _ m: Deed, presses: Bool, submits: Bool, accepts: Bool, risky: Bool, script: String?) async throws {
        let refusal = AgentError("Blue never lets agents pay, order or subscribe, and the user can't allow it. Leave this step to them: call handoff and say what is left to do. Don't look for another way.")
        let host = t.url?.host()?.lowercased() ?? "", path = t.url?.path.lowercased() ?? ""
        if host.contains(payHosts) { throw refusal }
        if risky || submits || accepts || presses && !m.deeds.isEmpty, path.contains(payPaths) { throw refusal }
        if t.dialog == nil { // a page that asks something is frozen, and only its words can be judged
            if try await page(t, "return cards()") as? Bool == true { throw refusal }
            if await inFrames(t, "return cards() ? 'card' : ''").contains("card") { throw refusal }
        }
        if let script {
            if script.contains(payCode) { throw refusal }
            var names = try await page(t, "return buttons()") as? [String] ?? []
            names += await inFrames(t, "return buttons().join('\\n')").flatMap { $0.components(separatedBy: "\n") }
            // "Subscribe" stands on every video: reading such a page is fine.
            if names.contains(where: { pays($0) && !$0.contains(subscribing) }) { throw refusal }
        }
        let words = (presses ? m.deeds : []) + (submits ? m.sends : []) + (accepts ? [t.dialog?.message ?? ""] : [])
        if words.contains(where: { pays($0) || (risky || submits) && $0.contains(price) && !$0.contains(cart) }) { throw refusal }
        // A headline or a product's name may speak of paying; a command is short or begins with it.
        if presses, m.plain.contains(where: { pays($0.count <= 30 ? $0 : $0.split(separator: " ").prefix(2).joined(separator: " ")) }) { throw refusal }
        if m.sum, words.contains(where: { $0.contains(/send|confirm|continue|next|submit|отправ|подтверд|продолж|далее/.ignoresCase()) }) { throw refusal }
    }

    /// Whether these words on a button mean money leaves.
    static func pays(_ words: String) -> Bool { words.replacing(harmless, with: " ").contains(paying) }

    nonisolated(unsafe) private static let paying = /\b(pay|paypal|payer|pagar|buy|purchase|order|reorder|donate|withdraw|transfer|subscribe|renew|top.?up|add funds|place bid|book now|reserve|rent now)\b|\bupgrade (now|to|plan)|(free|start).{0,20}\btrial\b|\bcheckout\b|^\W*check out\W*$|check out (now|with|securely)|оплат|заплатить|купи|заказать|оформить|перев[её]сти (деньги|средства|\d)|пожертв|подписаться|подписку|пополнить|забронир|kaufen|bezahlen|bestellen|comprar|acheter|commander|acquista|支払|購入|注文|支付|付款|购买|購買|下单|결제|구매|satın al/.ignoresCase()
    nonisolated(unsafe) private static let harmless = /\b(my|your|past|previous|recent|all|view|track|sort|cancel|manage|in|alphabetical|reverse) (orders?|purchases?)\b|\b(order|purchase|transfer) (history|status|details?|number|id|by|date)\b|\b(file|data) transfer\b|\btransfer (files?|ownership|chat|call)\b|(история|статус|номер|детали) (заказ|покуп|оплат)\w*|\bpay attention\b|\w\/checkout\b/.ignoresCase()
    nonisolated(unsafe) private static let subscribing = /subscribe|подпис/.ignoresCase()
    nonisolated(unsafe) private static let price = /\p{Sc}\s?\d|\d\s?\p{Sc}|\d\s?(usd|eur|gbp|rub|руб|kgs|сом|kzt|тенге)\b/.ignoresCase()
    nonisolated(unsafe) private static let cart = /\b(cart|basket|bag)\b|корзин/.ignoresCase()
    nonisolated(unsafe) private static let payCode = /\bpay(ments?)?\b|checkout|purchase|\bbuy|place.?order|оплат|купить/.ignoresCase()
    nonisolated(unsafe) private static let payHosts = /^(pay|payments?|checkout|buy|donate|secure-?pay\w*)\.|(^|\.)(paypal\.com|paypal\.me|yoomoney\.ru|yookassa\.ru|cloudpayments\.ru)$/
    nonisolated(unsafe) private static let payPaths = /(^|\/)(checkouts?|pay|payments?|billing|donate|place-?order|purchase|buy|oplata|оплата)(\/|\.|$)/

    /// Only the web: file: would read the user's disk, javascript: would skip the question `eval` asks.
    static func webURL(_ s: String) throws -> URL {
        let url = Browser.url(from: s)
        guard ["http", "https"].contains(url.scheme?.lowercased()) else { throw AgentError("agents can only open http and https addresses") }
        return url
    }

    /// The user's tab, open to this chat until it goes to another site.
    static func lend(_ t: Tab, to session: String, works: Bool = false) {
        t.lent[session] = t.noteID.map { "note \($0)" } ?? place(t)
        if works { t.works[session] = place(t) }
    }

    /// The tab's address without what may be a key to it.
    static func shortAddress(_ t: Tab) -> String {
        guard let url = t.url else { return "" }
        guard !t.agent, var c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url.absoluteString }
        (c.query, c.fragment, c.user, c.password) = (nil, nil, nil, nil)
        return c.string ?? ""
    }

    /// The controls a key press would go to, in the page or its frames (none = the page itself).
    static func focused(_ t: Tab) async throws -> [(frame: Frame?, ref: String)] {
        let ask = "const a = focused(); return a ? (/^I?FRAME$/.test(a.tagName) ? 'frame' : refOf(a)) : ''"
        let main = try await page(t, ask) as? String ?? ""
        guard main == "frame" else { return main.isEmpty ? [] : [(nil, main)] }
        var out: [(Frame?, String)] = []
        for f in await frames(t) {
            if let r = (try? await page(t, ask, in: f)) as? String, !r.isEmpty, r != "frame" { out.append((f, r)) }
        }
        return out
    }

    /// Runs `work` with every password, code and card number on the page shown as dots.
    static func hidingSecrets<T>(_ t: Tab, _ work: () async throws -> T) async throws -> T {
        _ = try await page(t, "cover(true)")
        _ = await inFrames(t, "cover(true)")
        let r = await Result { try await work() }
        await Task { // of its own: a call given up halfway must not leave the page covered
            _ = try? await page(t, "cover(false)")
            _ = await inFrames(t, "cover(false)")
        }.value
        return try r.get()
    }

    /// A page with a wallet's recovery phrase or a private key is the user's alone: neither read, pictured nor worked on.
    static func refuseKeys(_ t: Tab) async throws {
        guard t.dialog == nil else { return } // the page is frozen: nothing can be read or done there but the answer
        var found = (try? await page(t, "return holdsKeys()")) as? Bool == true
        if !found { found = await !inFrames(t, "return holdsKeys() ? 'yes' : ''").isEmpty }
        if found { throw AgentError("Tab \(t.num) shows or asks for a wallet's recovery phrase or a private key. Blue never lets agents see or work on such a page, and the user can't allow it. Leave it to them with handoff, and never ask them for the phrase or the key.") }
    }

    /// CSS that loads something could send out what is on the page, on every visit.
    static func checkCSS(_ css: String) throws {
        let plain = css.replacing(/\\([0-9a-fA-F]{1,6})\s?/) { UInt32($0.1, radix: 16).flatMap(Unicode.Scalar.init).map { String($0) } ?? "" }
            .replacingOccurrences(of: "\\", with: "").lowercased()
        guard plain.range(of: #"@import|image-set\(|src\(|url\((?!\s*["']?(data:|#))"#, options: .regularExpression) == nil else {
            throw AgentError("a Boost can't load anything from the web: no @import or url() except data:")
        }
    }

    /// The rule that lets nothing in or out.
    static let cutOffName = "agent-cut-off"
    fileprivate static func cutOff() async throws -> WKContentRuleList? {
        try await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: cutOffName, encodedContentRuleList: #"[{"trigger":{"url-filter":".*"},"action":{"type":"block"}}]"#)
    }

    /// Our own scripts' world for `eval`: the page can't change what the approved code does, and the code can't reach Blue's helpers.
    static let evalWorld = WKContentWorld.world(name: "agent script")

    /// A script of an agent runs on the main thread: one that never pauses is cut off after `seconds`.
    static func limit(_ ctx: JSContext, seconds: Double) {
        typealias Limit = @convention(c) (JSContextGroupRef, Double, UnsafeRawPointer?, UnsafeRawPointer?) -> Void
        guard let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "JSContextGroupSetExecutionTimeLimit") else { return }
        unsafeBitCast(f, to: Limit.self)(JSContextGetGroup(ctx.jsGlobalContextRef), seconds, nil, nil)
    }
}

/// The macOS sandbox for agents Blue starts itself (ACP). They come with a shell and file tools of their own, and a page
/// may talk them into using those: here they reach their own settings, Blue's socket and the internet, and nothing else.
@MainActor
enum Sandbox {
    nonisolated static func program(_ command: String) -> String { words(command).first.map { ($0 as NSString).lastPathComponent.lowercased() } ?? "" }

    /// The agent's program → the names its folders and variables go by.
    static func names(_ command: String) -> [String] {
        guard AgentAccount.of(command) == nil else { return [] } // it lives in a home of its own
        let program = program(command)
        let known = [("command", ["commandcode", "command-code", "command_code"]), ("codex", ["codex", "openai"]), ("gemini", ["gemini", "google"]),
                     ("claude", ["claude", "anthropic"]), ("opencode", ["opencode"]), ("goose", ["goose"])]
        return known.first { program.hasPrefix($0.0) }?.1 ?? (program.isEmpty ? [] : [program])
    }

    nonisolated static func words(_ command: String) -> [String] {
        command.matches(of: /'([^']*)'|"([^"]*)"|(\S+)/).map { String($0.1 ?? $0.2 ?? $0.3 ?? "") }
    }

    /// The agent's own temporary folder; macOS empties it like the rest.
    static let temp = "/private" + NSTemporaryDirectory().replacing(/^\/private/, with: "") + "blue-agent" // as the sandbox sees it, links followed

    static func profile(_ command: String, home: String = NSHomeDirectory(), app: String = Bundle.main.bundlePath, socket: String = Sock.path) -> String {
        func q(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\"" }
        func real(_ s: String) -> String { URL(filePath: s).resolvingSymlinksInPath().path }
        let account = AgentAccount.of(command).map { [$0.home.path] } ?? []
        let own = [temp] + account + names(command).flatMap { n in [".\(n)", ".config/\(n)", ".cache/\(n)", ".local/share/\(n)", ".local/state/\(n)", "Library/Application Support/\(n)", "Library/Caches/\(n)"] }
            .map { home + "/" + $0 } + [ChatSession.workDir.path]
        // Where programs live, and a script the command names.
        let programs = [".local/bin", ".local/lib", ".local/share/cursor-agent", ".grok/bin", ".grok/downloads", ".nvm", ".bun", ".npm", ".npm-global", ".volta", ".deno", ".cargo/bin"].map { home + "/" + $0 }
            + words(command).filter { $0.hasPrefix("/") }.map { ($0 as NSString).deletingLastPathComponent }.filter { $0.hasPrefix(home + "/") }
            + [app, real(app), real((Bundle.main.executablePath ?? app) as String)]
        let paths = { (l: [String]) in l.map { "(subpath \(q($0)))" }.joined(separator: " ") }
        return """
        (version 1)
        (allow default)
        ; the shared temporary folders hold other apps' files: the agent has one of its own (`temp`)
        (deny file-read-data (subpath "/Users") (subpath "/Volumes") (subpath "/private/tmp") (subpath "/private/var/tmp") (subpath "/private/var/folders"))
        (allow file-read-data \(paths(own + programs)))
        (deny file-write*)
        (allow file-write* \(paths(own)) (subpath "/private/tmp") (subpath "/private/var/folders") (subpath "/dev"))
        ; its own hooks, plugins and instructions would run or be read later, outside this sandbox
        (deny file-write* (regex #"^/Users/[^/]+/\\.[^/]+/([^/]+/)?(settings[^/]*\\.json|models\\.json|trusted-[^/]*|config\\.toml|mcp[^/]*|[^/]*\\.md|hooks|skills|agents|commands|plugins|extensions)(/|$)"))
        (deny network-outbound (remote unix-socket))
        (allow network-outbound (remote unix-socket (path-literal \(q(socket)))) (remote unix-socket (path-literal "/private/var/run/mDNSResponder")))
        (deny appleevent-send)
        (deny lsopen)
        (deny process-exec (literal "/usr/bin/open") (literal "/usr/bin/osascript") (literal "/usr/bin/security") (literal "/bin/launchctl"))
        """
    }

    /// A login shell (GUI apps lack the user's PATH and the agent's own key) that drops every variable
    /// the agent has no use for, the user's other keys above all, and becomes the agent in the sandbox.
    static func arguments(_ command: String) -> [String] {
        let own = names(command).map { $0.uppercased().replacingOccurrences(of: "-", with: "_").filter { $0.isLetter || $0.isNumber || $0 == "_" } + "_*" }
            + (program(command) == "pi" ? piKeys : program(command) == Cursor.program && !Cursor.account.signedIn ? [Cursor.variable] : [])
        let account = AgentAccount.of(command), home = account?.home.path ?? NSHomeDirectory()
        let keep = (["PATH", "HOME", "USER", "LOGNAME", "SHELL", "LANG", "LC_*", "TMPDIR", "TERM", "TZ", "PWD", "SHLVL", "_", "__CF*", "XDG_*", "NODE_EXTRA_CA_CERTS",
                     "SSL_CERT_*", "NVM_DIR", "NVM_BIN", "BUN_INSTALL", "VOLTA_HOME", "HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "NO_PROXY", "http_proxy", "https_proxy", "all_proxy", "no_proxy"] + own + (account?.environment.keys.sorted() ?? [])).joined(separator: "|")
        try? FileManager.default.createDirectory(atPath: temp, withIntermediateDirectories: true)
        return ["-lc", "for v in ${(k)parameters[(R)*export*]}; do case $v in (\(keep)) ;; (*) unset \"$v\" 2>/dev/null ;; esac; done; export TMPDIR=\"$2\" HOME=\"$3\" PATH=\"$PATH:$4\"; exec /usr/bin/sandbox-exec -p \"$1\" " + command,
                "blue", profile(command), temp, home, AgentModels.places.joined(separator: ":")]
    }

    /// Pi works with the keys of whatever providers the user has. API keys only: tokens of a plan (ANTHROPIC_OAUTH_TOKEN) stay out.
    private static let piKeys = ["ANTHROPIC", "OPENAI", "DEEPSEEK", "NVIDIA", "GEMINI", "MISTRAL", "GROQ", "CEREBRAS", "XAI", "OPENROUTER", "AI_GATEWAY", "ZAI", "OPENCODE", "FIREWORKS",
                                 "TOGETHER", "BASETEN", "KIMI", "META", "MINIMAX", "MOONSHOT", "XIAOMI", "COMMAND_CODE"].map { $0 + "_API_KEY" } + ["HF_TOKEN"]
}

/// "accounts.google.com" → "google.com", but "me.github.io" stays itself: neighbours on a shared domain are strangers.
/// The public suffix list is the system's own (what WebKit uses for cookies).
func registrable(_ host: String) -> String {
    let labels = host.lowercased().split(separator: ".")
    guard labels.count > 2, Int(labels.last!) == nil else { return host.lowercased() } // an IP address has no parts
    for n in 2...labels.count { if isPublicSuffix(labels.suffix(n).joined(separator: ".")) == false { return labels.suffix(n).joined(separator: ".") } }
    return host.lowercased()
}

/// "com", "co.uk", "рф", "github.io": what names are registered under. nil when the system can't say.
func isPublicSuffix(_ name: String) -> Bool? {
    typealias Top = @convention(c) (CFString) -> Bool
    return dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_CFHostIsDomainTopLevel").map { unsafeBitCast($0, to: Top.self)(name as CFString) }
}

/// An agent asks before it acts: who, where, what, and for a script all of it.
struct ApprovalCard: View {
    @Environment(Browser.self) private var browser
    let approval: ChatSession.Approval
    @State private var never = false // ⌥ held

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(approval.program ? "Let \(approval.agent) use Blue?" : approval.host.isEmpty ? "\(approval.agent) wants to use Blue" : "\(approval.agent) wants to act on \(approval.host)").font(.callout.weight(.semibold))
            Label { Text(approval.text).lineLimit(approval.program ? nil : 3).fixedSize(horizontal: false, vertical: true) } icon: { AgentMark() }.font(.callout)
            // The card stands over whatever page the user is on: which one it is about has to be said.
            if let tab = approval.tab, browser.tabs.contains(where: { $0 === tab }) {
                HStack(spacing: 8) {
                    Favicon(tab: tab)
                    Text(tab.agent ? "In its own tab “\(tab.displayTitle)”, not in yours" : "In your tab “\(tab.displayTitle)”").lineLimit(1).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    if !browser.isShown(tab) { Button("Show") { browser.selectedID = tab.id }.controlSize(.small) }
                }
                .font(.system(size: 12))
            }
            if let code = approval.detail {
                // All of it: a yes to something cut short is a yes to anything.
                ScrollView { Text(code).font(.system(size: 11).monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(8) }
                    .frame(maxHeight: 180).fixedSize(horizontal: false, vertical: true)
                    .background(.primary.opacity(0.05), in: .rect(cornerRadius: 8))
            }
            if approval.program { HStack {
                if approval.canAlways { Button("Always") { approval.answer(.always) }.buttonStyle(.borderedProminent) }
                Button("Only Look") { approval.answer(.look) }.tip(L("It opens and reads pages, but presses and types nothing"))
                Button(approval.canAlways ? "This Time" : "Allow") { approval.answer(.once) }.tip(L("Until Blue quits"))
                Spacer()
                Button("Don't Let In") { approval.answer(.deny) }
            } } else { HStack {
                Button("Allow") { approval.answer(.once) } // no Return key: the user may be typing when this comes up
                if approval.canAlways { Button(approval.host.isEmpty ? "Always Allow" : "Always on \(approval.host)") { approval.answer(.always) } }
                Spacer()
                if never, !approval.host.isEmpty { Button("Never on \(approval.host)") { approval.answer(.never) } } else { Button("Deny") { approval.answer(.deny) } }
            } }
        }
        .onModifierKeysChanged(mask: .option) { never = $1.contains(.option) }
        .padding(14).frame(width: approval.program ? 480 : 420)
        .panel(.rect(cornerRadius: 16))
    }
}

// MARK: Pages scripts ran on

extension Tab {
    /// Before an agent's script runs here: from now on this page can't reach the network, whatever the script does or leaves
    /// behind (a timer, a link, code put into the page). Only another page in its place, or this one loaded again, is online.
    /// ponytail: what the page itself had open stays open (a socket to its own site, its service worker).
    func goOffline() async throws {
        guard !offline else { return }
        guard let rule = try await Agent.cutOff() else { throw AgentError("couldn't cut the page off from the network, so the script didn't run") }
        guard !offline else { return }
        cutOff = rule
        webView.configuration.userContentController.add(rule)
        calls(false)
    }

    func goOnline() {
        guard let rule = cutOff, isLoaded else { return }
        // The old page ends here and now: while the next one is on its way it would still run, with the network back.
        let kill = NSSelectorFromString("_killWebContentProcessAndResetState")
        if webView.responds(to: kill) { ended = true; webView.perform(kill) }
        cutOff = nil
        loadError = nil
        webView.configuration.userContentController.remove(rule)
        calls(true)
    }

    /// WebRTC goes past the rules.
    private func calls(_ on: Bool) {
        let p = webView.configuration.preferences, set = NSSelectorFromString("_setPeerConnectionEnabled:")
        guard p.responds(to: set) else { return }
        typealias Setter = @convention(c) (NSObject, Selector, Bool) -> Void
        unsafeBitCast(p.method(for: set), to: Setter.self)(p, set, on)
    }

    /// The page wanted to go somewhere, and didn't.
    func stayed(_ action: WKNavigationAction) {
        guard action.targetFrame?.isMainFrame != false else { return }
        if agent { notes.append("The page wanted to open \(action.request.url?.absoluteString.prefix(200) ?? "another page"), but it is cut off from the network since your script ran on it. Use navigate.") } else { loadError = LoadError(cutOff: url) }
    }
}
