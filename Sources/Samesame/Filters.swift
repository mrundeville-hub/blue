import Foundation

/// Adblock Plus / AdGuard filter lists → WebKit content rules. WebKit does the blocking itself, in the network
/// process and before layout, so pages get lighter and nothing of ours runs in them.
///
/// Left out, because WebKit can't express them: scriptlets, `:contains()`-style selectors, header and redirect
/// rules. (YouTube's in-video ads need those.)
enum Filters {
    struct Rule {
        var filter = ".*"
        var domains: [String] = [], notDomains: [String] = []
        var types: [String] = []
        var thirdParty: Bool?
        var caseSensitive = false
        var selector: String? // hides; nil blocks
        var exception = false

        var json: [String: Any] {
            var trigger: [String: Any] = ["url-filter": filter]
            if !domains.isEmpty { trigger["if-domain"] = domains } else if !notDomains.isEmpty { trigger["unless-domain"] = notDomains }
            if !types.isEmpty { trigger["resource-type"] = types }
            if let thirdParty { trigger["load-type"] = [thirdParty ? "third-party" : "first-party"] }
            if caseSensitive { trigger["url-filter-is-case-sensitive"] = true }
            let action: [String: Any] = if exception { ["type": "ignore-previous-rules"] } else if let selector { ["type": "css-display-none", "selector": selector] } else { ["type": "block"] }
            return ["trigger": trigger, "action": action]
        }
    }

    static func rules(_ lists: [String]) -> [Rule] { let s = sets(lists); return s.hide + s.block }

    /// WebKit takes no more than this in one set.
    static let limit = 150_000

    /// The rules of all lists, as one set that hides and one that blocks, in the order WebKit needs: an exception
    /// undoes only what stands before it in its own set.
    static func sets(_ lists: [String]) -> (hide: [Rule], block: [Rule]) {
        var generic: [String: [String]] = [:] // selector → sites where it must not apply
        var specific: [String: (on: [String], off: [String], selectors: [String])] = [:]
        var unhide: [String: [String]] = [:]
        var genericOff: [Rule] = [], hideOff: [Rule] = [], block: [Rule] = [], allow: [Rule] = [], important: [Rule] = [], allOff: [Rule] = []
        var disabled = Set<String>()
        var seen = Set<String>()
        let lines = lists.flatMap { active($0) }.filter { seen.insert($0).inserted } // the lists overlap
        for l in lines where l.contains("badfilter") {
            if let r = l.range(of: #"[$,]badfilter"#, options: .regularExpression) { disabled.insert(l.replacingCharacters(in: r, with: l[r].first == "$" && r.upperBound != l.endIndex ? "$" : "").replacingOccurrences(of: "$,", with: "$")) }
        }
        for line in lines where !disabled.contains(line) {
            if let (at, mark) = cosmetic(line) {
                let named = String(line[..<at.lowerBound]), sites = named == "*" ? "" : named, selector = String(line[at.upperBound...]).trimmingCharacters(in: .whitespaces)
                guard mark == "##" || mark == "#@#", usable(selector) else { continue }
                let (on, off) = domainList(sites, separator: ",")
                if mark == "#@#" { unhide[selector, default: []] += on; continue }
                if on.isEmpty {
                    guard sites.isEmpty || !off.isEmpty else { continue } // named only sites we can't express
                    generic[selector, default: []] += off
                } else { specific[sites, default: (on, off, [])].selectors.append(selector) }
            } else if let n = network(line) {
                switch n.kind {
                case .block: if n.important { important.append(n.rule) } else { block.append(n.rule) }
                case .allow: allow.append(n.rule)
                case .genericHide: genericOff.append(n.rule)
                case .hide: hideOff.append(n.rule)
                case .everything: allOff.append(n.rule)
                }
            }
        }
        // Selectors without exceptions share rules, a hundred at a time.
        for (s, sites) in unhide where generic[s] != nil { generic[s]! += sites }
        let plain = generic.filter { $0.value.isEmpty }.keys.sorted()
        var out = stride(from: 0, to: plain.count, by: 100).map { i in Rule(selector: plain[i..<min(i + 100, plain.count)].joined(separator: ", ")) }
        for (s, off) in generic.sorted(by: { $0.key < $1.key }) where !off.isEmpty { out.append(Rule(notDomains: Array(Set(off)).sorted(), selector: s)) }
        out += genericOff
        for (_, v) in specific.sorted(by: { $0.key < $1.key }) {
            // An exception for one site of several: that site leaves the rule.
            var shared: [String] = []
            for s in v.selectors {
                if let sites = unhide[s] {
                    let on = v.on.filter { !sites.contains($0) }
                    if !on.isEmpty { out.append(Rule(domains: on, selector: s)) }
                } else { shared.append(s) }
            }
            if !shared.isEmpty { out.append(Rule(domains: v.on, selector: shared.joined(separator: ", "))) }
        }
        // Over the limit the last lists lose filters, never the exceptions.
        let after = allow + important + allOff
        return (out.prefix(limit - hideOff.count - allOff.count) + hideOff + allOff, block.prefix(max(0, limit - after.count)) + after)
    }

    static func json(_ rules: [Rule]) -> String {
        String(decoding: (try? JSONSerialization.data(withJSONObject: rules.map(\.json))) ?? Data("[]".utf8), as: UTF8.self)
    }

    /// Filter lines, without comments and the parts of `!#if` blocks meant for others.
    static func active(_ list: String) -> [String] {
        var out: [String] = [], open: [Bool] = [] // the !#if blocks we are in
        for raw in list.split(whereSeparator: \.isNewline) {
            let l = raw.trimmingCharacters(in: .whitespaces)
            if l.hasPrefix("!#if") { open.append(holds(l.dropFirst(4))); continue }
            if l.hasPrefix("!#else") { if let last = open.popLast() { open.append(!last) }; continue }
            if l.hasPrefix("!#endif") { _ = open.popLast(); continue }
            if open.contains(false) || l.isEmpty || l.hasPrefix("!") || l.hasPrefix("[Adblock") || l.hasPrefix("[AdGuard") { continue }
            out.append(l)
        }
        return out
    }

    /// What a list may ask about the blocker reading it, as "a && !b || c": we are nearest to those for Safari.
    private static func holds(_ condition: Substring) -> Bool {
        let c = condition.filter { !" ()".contains($0) }
        return c.components(separatedBy: "||").contains { $0.components(separatedBy: "&&").allSatisfy { t in
            t.hasPrefix("!") != ["adguard_ext_safari", "env_safari", "env_mv3", "ext_ubol", "true"].contains(t.drop { $0 == "!" })
        } }
    }

    // MARK: Hiding

    private static func cosmetic(_ l: String) -> (Range<String.Index>, String)? {
        guard let r = l.range(of: #"#@?[$%?]*@?#|\$\$"#, options: .regularExpression) else { return nil }
        let mark = String(l[r])
        // "$$" also ends some addresses; as a mark it is followed by a tag name.
        if mark == "$$" { return l[r.upperBound...].first?.isLetter == true && !l.hasPrefix("||") ? (r, mark) : nil }
        // An address may contain "##" too, but only after a "/" or in a query.
        return l[..<r.lowerBound].contains("/") ? nil : (r, mark)
    }

    private static let foreign = [":contains(", ":has-text(", "-abp-", ":matches-", ":xpath(", ":upward(", ":remove", ":style(", ":nth-ancestor(", ":if(", ":if-not(",
                                  ":min-text-length", ":watch-attr", "[-ext-", ":others(", "+js(", ":matches(", "{"]

    /// One bad selector would void the hundred it is grouped with.
    private static func usable(_ s: String) -> Bool {
        guard !s.isEmpty, !s.hasPrefix("^"), !foreign.contains(where: s.contains) else { return false }
        var depth: [Character] = [], quote: Character?, escaped = false
        for c in s {
            if escaped { escaped = false; continue }
            if c == "\\" { escaped = true; continue }
            if let q = quote { if c == q { quote = nil }; continue }
            switch c {
            case "\"", "'": quote = c
            case "(", "[": depth.append(c)
            case ")": guard depth.popLast() == "(" else { return false }
            case "]": guard depth.popLast() == "[" else { return false }
            default: break
            }
        }
        return depth.isEmpty && quote == nil && !escaped
    }

    // MARK: Addresses

    private enum Kind { case block, allow, genericHide, hide, everything }

    private static let typeNames = ["script": "script", "image": "image", "stylesheet": "style-sheet", "font": "font", "media": "media", "xmlhttprequest": "raw", "xhr": "raw", "css": "style-sheet", "frame": "document", "popunder": "popup", "websocket": "raw",
                                    "ping": "raw", "other": "raw", "object": "media", "subdocument": "document", "popup": "popup"]
    /// Everything but the page itself: a filter without a type must not stop you from opening an address.
    private static let anyType = ["font", "image", "media", "raw", "script", "style-sheet", "svg-document"]

    private static func network(_ line: String) -> (kind: Kind, rule: Rule, important: Bool)? {
        var l = Substring(line), rule = Rule(), kind = Kind.block, important = false
        if l.contains("##") || l.contains("#@#") { return nil } // hides on sites given by a regular expression
        if l.hasPrefix("@@") { l = l.dropFirst(2); kind = .allow; rule.exception = true }
        if l.hasPrefix("/"), l.dropFirst().range(of: #"/(\$|$)"#, options: .regularExpression) != nil, l.contains("\\") || l.hasSuffix("/") && l.contains("[") { return nil } // regular expressions
        var types: [String] = [], notTypes: [String] = [], frame = false
        if let at = l.range(of: #"\$~?[a-z0-9-]+(=[^$]*)?(,~?[a-z0-9_-]+(=[^$]*)?)*$"#, options: .regularExpression) {
            for o in l[at].dropFirst().split(separator: ",") {
                let not = o.hasPrefix("~"), parts = o.drop { $0 == "~" }.split(separator: "=", maxSplits: 1), name = String(parts[0])
                switch name {
                case "third-party", "3p", "strict3p": rule.thirdParty = !not
                case "first-party", "1p", "strict1p": rule.thirdParty = not
                case "reason", "_": break
                case "domain", "from":
                    let (on, off) = domainList(String(parts.count > 1 ? parts[1] : ""), separator: "|")
                    if on.isEmpty, off.isEmpty { return nil }
                    (rule.domains, rule.notDomains) = (on, off)
                case "important": important = true
                case "match-case": rule.caseSensitive = true
                case "all": types += anyType + ["document", "popup"]
                case "document", "doc": if kind == .allow || rule.exception { kind = .everything } else { types.append("document") }
                case "elemhide", "ehide", "content": kind = .hide
                case "generichide", "ghide", "specifichide", "shide": kind = name.hasPrefix("g") ? .genericHide : .hide
                case "urlblock", "genericblock", "jsinject", "extension", "stealth": return nil
                case _ where typeNames[name] != nil:
                    if name == "subdocument" || name == "frame" { frame = true }
                    if not { notTypes.append(typeNames[name]!) } else { types.append(typeNames[name]!) }
                default: return nil // csp, redirect, removeparam, header, method…: not ours to express
                }
            }
            l = l[..<at.lowerBound]
        }
        guard rule.exception || (kind == .block) else { return nil }
        guard let filter = expression(String(l)) else { return nil }
        rule.filter = filter
        if kind == .genericHide || kind == .hide || kind == .everything {
            // About a whole page, so the condition is the page's site, not the address being loaded.
            if let host = pureHost(l) { rule.domains = ["*" + host]; rule.filter = ".*" } else if l.isEmpty || l == "*" { rule.filter = ".*" }
            if rule.filter == ".*", rule.domains.isEmpty { return nil }
            return (kind, rule, false)
        }
        if !types.isEmpty { rule.types = Array(Set(types)).sorted() } else if !notTypes.isEmpty { rule.types = anyType.filter { !notTypes.contains($0) } } else if kind == .block {
            // A bare ad domain: as a third party it is blocked in frames too, and never as the page itself.
            if pureHost(l) != nil, rule.thirdParty == nil { rule.thirdParty = true } else if rule.thirdParty != true { rule.types = anyType }
        }
        // "document" is also the page itself; a frame filter means other sites' frames, or a named site's own.
        if frame, rule.types.contains("document"), rule.thirdParty == nil, rule.domains.isEmpty { rule.thirdParty = kind == .block ? true : nil }
        if rule.filter == ".*", rule.domains.isEmpty { return nil }
        return (kind, rule, important)
    }

    private static func pureHost(_ l: Substring) -> String? {
        guard l.hasPrefix("||") else { return nil }
        let h = l.dropFirst(2).drop { $0 == "*" || $0 == "." }.prefix { $0 != "^" && $0 != "/" && $0 != "|" }
        guard l.hasSuffix("||" + h) || l.hasSuffix(h + "^") || l.hasSuffix(h + "/") || l.hasSuffix(h + "^|"), h.contains("."), !h.contains("*") else { return nil }
        return ascii(String(h))
    }

    /// "||ads.com^*/x|" → a regular expression in the small dialect WebKit accepts.
    static func expression(_ pattern: String) -> String? {
        var p = Substring(pattern), out = ""
        guard p.allSatisfy(\.isASCII) else { return pureHost(p).map { "^[^:]+://+([^:/]+\\.)?" + escape($0) + "[:/]" } }
        if p.hasPrefix("||") { out = "^[^:]+://+([^:/]+\\.)?"; p = p.dropFirst(2) } else if p.hasPrefix("|") { out = "^"; p = p.dropFirst() }
        let end = p.hasSuffix("|")
        if end { p = p.dropLast() }
        while p.hasSuffix("*") { p = p.dropLast() }
        if out.isEmpty { while p.hasPrefix("*") { p = p.dropFirst() } }
        guard !p.isEmpty else { return out.isEmpty ? ".*" : nil }
        guard !out.isEmpty || p.count >= 3 else { return nil }
        var last: Character?
        for (i, c) in p.enumerated() {
            switch c {
            case "*": if last != "*" { out += ".*" }
            case "^": out += i == p.count - 1 && p.dropLast().contains(where: { $0 == "/" }) ? "[^a-zA-Z0-9_.%-]?" : "[^a-zA-Z0-9_.%-]"
            default: out += escape(String(c))
            }
            last = c
        }
        return end ? out + "$" : out
    }

    private static func escape(_ s: String) -> String { s.reduce(into: "") { if #"\.+?()[]{}$^|*/"#.contains($1), $1 != "/" { $0 += "\\" }; $0.append($1) } }

    // MARK: Sites

    private static let anyEnding = ["com", "ru", "net", "org", "co.uk", "de", "fr", "es", "it", "pl", "nl", "ca", "com.au", "co.jp", "com.br", "com.tr", "ge", "kz", "by", "ua", "com.ua"]

    /// "a.com,~b.a.com" → sites it is for and not for, in WebKit's "*site" form (the site and its subdomains).
    static func domainList(_ s: String, separator: Character) -> (on: [String], off: [String]) {
        var on: [String] = [], off: [String] = []
        for part in s.split(separator: separator) {
            let not = part.hasPrefix("~"), d = part.drop { $0 == "~" }.lowercased().trimmingCharacters(in: .whitespaces)
            let names = d.hasSuffix(".*") ? anyEnding.map { d.dropLast(1) + $0 } : [d]
            for n in names { if let a = ascii(n) { if not { off.append("*" + a) } else { on.append("*" + a) } } }
        }
        return (on, off)
    }

    /// Lower-case ASCII host (пример.рф → xn--…), or nil if it isn't one.
    private static func ascii(_ h: String) -> String? {
        let l = h.lowercased()
        let a = l.allSatisfy(\.isASCII) ? l : URLComponents(string: "https://" + l)?.encodedHost?.lowercased() ?? ""
        return !a.isEmpty && a.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "_") } && a.first != "." && a.last != "." ? a : nil
    }
}
