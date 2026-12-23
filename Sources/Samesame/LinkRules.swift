import SwiftUI
import WebKit

// Settings → Profiles → Links: which site opens in which profile. A rule is followed by what the user clicks and by what other
// apps send, never by an address typed, a redirect, a form, Back, or a page's own script: a sign-in that goes through another
// site has to stay in its tab. A rule only ever opens a new tab, and that tab follows none until it is clicked in: no loops.

struct LinkRule: Codable, Hashable, Identifiable {
    var id: String { site }
    /// "github.com/company": a host with its subdomains, then the beginning of a path or nothing.
    let site: String
    /// nil = Personal.
    let profile: Profile.ID?

    /// What someone typed, or a page's address, as a rule has it. nil: not a site.
    static func site(_ text: String, path: Bool = true) -> String? {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.contains(where: \.isWhitespace), let url = URL(string: s.contains("://") ? s : "https://" + s.trimmingPrefix("*.")), ["http", "https"].contains(url.scheme?.lowercased()),
              let host = Browser.boostHost(url)?.lowercased(), host.contains(".") || host == "localhost" else { return nil }
        return host + (path ? String(url.path().lowercased().reversed().drop { "/*".contains($0) }.reversed()) : "")
    }

    private var parts: (host: Substring, path: Substring) { let end = site.firstIndex(of: "/") ?? site.endIndex; return (site[..<end], site[end...]) }

    func covers(_ url: URL) -> Bool {
        guard let host = url.host()?.lowercased() else { return false }
        let path = url.path().lowercased(), own = parts
        return (host == own.host || host.hasSuffix("." + own.host)) && (own.path.isEmpty || path == own.path || path.hasPrefix(own.path + "/"))
    }

    /// The longer host, then the longer path: both hosts end the same address, so the longer one is inside the other.
    static func isWider(_ a: LinkRule, than b: LinkRule) -> Bool { (a.parts.host.count, a.parts.path.count) < (b.parts.host.count, b.parts.path.count) }

    /// Cyrillic names as they are written.
    @MainActor var shown: String {
        let name = AddressBar.parts(URL(string: "https://" + parts.host))
        return name.0 + name.1 + (parts.path.removingPercentEncoding ?? String(parts.path))
    }

    /// Mail and chats send every link through a page of theirs that passes it on: the rule is for where it leads.
    static func destination(_ url: URL) -> URL {
        guard let host = url.host()?.lowercased(), let names = switch (host, url.path()) {
        case ("www.google.com", "/url"): ["q", "url"]
        case ("slack-redir.net", "/link"): ["url"]
        case _ where host.hasSuffix(".safelinks.protection.outlook.com"): ["url"]
        default: nil
        } as [String]?, let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return url }
        return items.first { names.contains($0.name) && $0.value?.hasPrefix("http") == true }.flatMap { URL(string: $0.value!) } ?? url
    }

    /// On the way through a sign-in: by its look, or by what sites hand each other to come back.
    static func isSignIn(_ url: URL?) -> Bool {
        guard let url else { return false }
        return Agent.isSignIn(url) || url.query()?.range(of: #"(^|&)(redirect_ur[il]|client_id|response_type|SAMLRequest|SAMLResponse|RelayState|openid\.[a-z_]+|return_?to)="#, options: [.regularExpression, .caseInsensitive]) != nil
    }
}

extension Browser {
    var linkRules: [LinkRule] { get { store.linkRules } set { store.linkRules = newValue } }

    /// The most specific one. A rule whose profile is gone counts for nothing.
    func rule(for url: URL?) -> LinkRule? {
        guard !linkRules.isEmpty, let url = url.map(LinkRule.destination) else { return nil }
        return linkRules.filter { $0.covers(url) && ($0.profile == nil || profile($0.profile) != nil) }.max { LinkRule.isWider($0, than: $1) }
    }

    func always(_ site: String, in profile: Profile.ID?) {
        let rule = LinkRule(site: site, profile: profile)
        if let i = linkRules.firstIndex(where: { $0.site == site }) { linkRules[i] = rule } else { linkRules.append(rule) }
        write(linkRules, to: "links.json")
    }

    func forgetRules(_ which: (LinkRule) -> Bool) {
        guard linkRules.contains(where: which) else { return }
        linkRules.removeAll(where: which)
        write(linkRules, to: "links.json")
    }

    /// A link from another app that has a rule gets its tab at once. False: there is none.
    func openByRule(_ url: URL) -> Bool {
        guard let rule = rule(for: url) else { return false }
        store.front.add(Tab(url: url, profile: rule.profile), select: true)
        return true
    }

    /// Personal first.
    var allProfiles: [(id: Profile.ID?, name: String)] { [(nil, L("Personal"))] + profiles.map { ($0.id, $0.name) } }
}

extension Tab {
    /// The rule that takes this link of the page to another profile. Never out of a private tab, and never for an agent, in its own tab
    /// or in one of the user's: it stays in the profile it was let into.
    private func rule(for link: URL) -> LinkRule? {
        guard let browser, !browser.linkRules.isEmpty, !isPrivate, !agent, agentDoing == nil, let rule = browser.rule(for: link), rule.profile != profile else { return nil }
        let here = webView.backForwardList.currentItem?.url ?? webView.url
        // Already on that site here, because the user went there: its own links stay.
        guard browser.rule(for: here)?.site != rule.site, !LinkRule.isSignIn(here), !LinkRule.isSignIn(link) else { return nil }
        return rule
    }

    /// A new tab for a link of this page: in the profile its rule names, else in this one's.
    func linked(_ url: URL) -> Tab { rule(for: url).map { Tab(url: url, profile: $0.profile) } ?? sibling(url) }

    /// A plain click on a link that belongs to another profile opens it there, in a new tab. A window a script opened keeps its
    /// links: its opener may be waiting for it.
    func followsRule(_ action: WKNavigationAction, _ url: URL) -> Bool {
        func says(_ key: String) -> Bool? { action.responds(to: NSSelectorFromString(key)) ? action.value(forKey: key) as? Bool : nil }
        guard let browser, !browser.linkRules.isEmpty, commits > 0, !scripted, let at = clicked, at.timeIntervalSinceNow > -30,
              says("_isUserInitiated") == true, says("_isRedirect") == false, rule(for: url) != nil else { return false }
        clicked = nil // one click, one tab
        let tab = linked(url)
        if browser.peek === self { browser.openPeek(tab); return true }
        nest(tab)
        (Little.all.first { $0.tab === self }?.browser ?? browser).add(tab, select: true)
        return true
    }
}

/// "Always Open This Site In", in a tab's menu. Only for those who have profiles.
struct RuleMenu: View {
    @Environment(Browser.self) private var browser
    let tab: Tab

    var body: some View {
        if !browser.profiles.isEmpty, !tab.isPrivate, !tab.agent, let url = tab.url, let site = LinkRule.site(url.absoluteString, path: false) {
            Menu("Always Open This Site In") {
                ForEach(browser.allProfiles, id: \.id) { p in
                    RuleToggle(title: p.name, site: site, profile: p.id) { if tab.profile != p.id { browser.add(Tab(url: url, profile: p.id), select: true) } }
                }
            }
        }
    }
}

private struct RuleToggle: View {
    @Environment(Browser.self) private var browser
    let title: String, site: String, profile: Profile.ID?
    var then: () -> Void = {}

    var body: some View {
        Toggle(title, isOn: Binding(get: { browser.linkRules.contains(LinkRule(site: site, profile: profile)) }, set: { on in
            guard on else { return browser.forgetRules { $0.site == site } }
            browser.always(site, in: profile)
            then()
        }))
    }
}

/// In the little window: the profile its page is in, another one, and "always".
struct LittleProfile: View {
    @Environment(Browser.self) private var browser
    let tab: Tab
    let move: (Profile.ID?) -> Void

    var body: some View {
        if !browser.profiles.isEmpty {
            let name = browser.profile(tab.profile)?.name ?? L("Personal")
            Menu {
                ForEach(browser.allProfiles, id: \.id) { p in
                    Toggle(p.name, isOn: Binding(get: { tab.profile == p.id }, set: { _ in if tab.profile != p.id { move(p.id) } }))
                }
                if let url = tab.url, let site = LinkRule.site(url.absoluteString, path: false) {
                    Divider()
                    RuleToggle(title: L("Always Open \(LinkRule(site: site, profile: nil).shown) in “\(name)”"), site: site, profile: tab.profile)
                }
            } label: {
                HStack(spacing: 4) {
                    Circle().fill(browser.profile(tab.profile).flatMap { Color(hex: $0.color) } ?? .gray.opacity(0.4)).frame(width: 7, height: 7)
                    Text(name).lineLimit(1)
                    Icon("caret-down", size: 11)
                }
                .font(.callout).foregroundStyle(.secondary).contentShape(.rect)
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .tip(L("Profile"))
        }
    }
}

/// Settings → Profiles, once there are two.
struct LinkRulesSection: View {
    @Environment(Browser.self) private var browser
    @State private var text = ""
    @State private var chosen: Profile.ID?

    var body: some View {
        Section {
            ForEach(browser.linkRules) { r in
                HStack {
                    Text(r.shown).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    picker(Binding(get: { r.profile }, set: { browser.always(r.site, in: $0) }))
                    Button { browser.forgetRules { $0.site == r.site } } label: { Icon("trash", size: 14) }.buttonStyle(.plain).tip(L("Delete"))
                }
            }
            HStack {
                TextField("Site", text: $text, prompt: Text(verbatim: "github.com/company")).labelsHidden().textFieldStyle(.plain).onSubmit(add)
                picker($chosen)
                Button("Add", action: add).disabled(LinkRule.site(text) == nil)
            }
        } header: {
            Text("Links")
        } footer: {
            Text("Links to a site here open in its profile, in a new tab: from other apps and from pages in another profile. Signing in through another site stays in its tab.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .onAppear { chosen = browser.profiles.first?.id }
    }

    private func picker(_ choice: Binding<Profile.ID?>) -> some View {
        Picker("Profile", selection: choice) { ForEach(browser.allProfiles, id: \.id) { Text($0.name).tag($0.id) } }.labelsHidden().fixedSize()
    }

    private func add() {
        guard let site = LinkRule.site(text) else { return }
        browser.always(site, in: chosen)
        text = ""
    }
}
