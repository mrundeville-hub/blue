import SwiftUI
import UserNotifications

// Where an agent can't go on alone — a password, a code, a captcha — it hands its tab to the user and waits.
// The user does that one thing on the page; the agent goes on from there. It never sees what was typed.

/// One request for the user's hands. It outlives the agent's call: a client that gives up waiting can ask again.
@Observable @MainActor
final class Handoff: Identifiable {
    enum End { case done, declined }

    let id = UUID()
    let tab: Tab
    let agent: String, reason: String, session: String
    private(set) var end: End?
    /// When an agent last waited for it; nobody has for a long time = forgotten.
    @ObservationIgnored private var lastWait = Date.now
    var unheard: Bool { waiting.isEmpty }
    var forgotten: Bool { unheard && lastWait.timeIntervalSinceNow < -900 }
    /// The tab the user was on, to put them back there afterwards.
    @ObservationIgnored var cameFrom: Tab.ID?
    @ObservationIgnored weak var takenIn: Browser?
    @ObservationIgnored private var waiting: [UUID: CheckedContinuation<End?, Never>] = [:]

    init(tab: Tab, agent: String, reason: String, session: String) { (self.tab, self.agent, self.reason, self.session) = (tab, agent, reason, session) }

    func finish(_ e: End) {
        guard end == nil else { return }
        end = e
        for c in waiting.values { c.resume(returning: e) }
        waiting = [:]
    }

    /// nil = not yet.
    func wait(_ seconds: Double) async -> End? {
        if let end { return end }
        let me = UUID()
        return await withCheckedContinuation { c in
            waiting[me] = c
            Task { try? await Task.sleep(for: .seconds(seconds)); lastWait = .now; waiting.removeValue(forKey: me)?.resume(returning: nil) }
        }
    }
}

extension Agent {
    /// What the page wants that only the user has: "a password", "a code", "a captcha"; "" = nothing.
    static func needs(_ t: Tab) async -> String {
        guard t.dialog == nil, t.loadError == nil, let main = (try? await page(t, "return needs()")) as? String else { return "" }
        return main.isEmpty ? await inFrames(t, "return needs()").first ?? "" : main
    }

    static func needsLine(_ t: Tab) async -> String {
        let n = await needs(t)
        return n.isEmpty ? "" : "\n\nThe page asks for \(n), which only the user has. If the task needs to get past it, call "
            + (n == "a password" ? "sign_in" : "handoff") + " with tab \(t.num) and wait: don't guess it or ask for it in chat."
    }

    /// Sign-in pages: past them means signed in, whatever steps came between.
    nonisolated static func isSignIn(_ url: URL?) -> Bool {
        guard let url, let host = url.host()?.lowercased() else { return false }
        return host.range(of: #"^(accounts?|login|auth|sso|id|passport|signin|oauth)\."#, options: .regularExpression) != nil
            || url.path.lowercased().range(of: #"/(log-?in|sign-?in|sign_in|auth|oauth2?|sso|challenge|two[-_]?factor|2fa|mfa|verify|checkpoint|sessions?)(/|$|\.)"#, options: .regularExpression) != nil
    }

    static func handoff(_ t: Tab, _ reason: String, wait: Double = 300) async throws -> String {
        guard let browser else { throw AgentError("browser not ready") }
        try Task.checkCancellation()
        let before = mark(t)
        // Done while the agent wasn't listening: its next call hears of it instead of asking again.
        let h = browser.unclaimed.removeValue(forKey: t.id) ?? browser.handoffs.first { $0.tab === t } ?? browser.hand(over: t, agent: caller, reason: reason, session: session)
        let end = await showing(L("Waiting for you"), on: t) { await h.wait(wait) }
        guard let end else {
            return "The user hasn't finished yet; the page is still with them. Call handoff with tab \(t.num) again to go on waiting."
        }
        browser.handoffs.removeAll { $0 === h }
        guard end == .done else { throw AgentError("The user didn't do it: \(h.reason). Ask them how to go on.") }
        return await outcome(t, "the user is done.", since: before)
    }

    /// Uses a password saved in Blue after the user's OK and Touch ID; without one, or when it isn't enough, the user signs in.
    static func signIn(_ t: Tab, user: String?) async throws -> String {
        let host = t.url?.host() ?? ""
        let reason = host.isEmpty ? L("Sign in to this page") : L("Sign in to \(host.replacingOccurrences(of: "www.", with: ""))")
        func plain(_ h: String) -> String { h.hasPrefix("www.") ? String(h.dropFirst(4)) : h }
        // This very host only: a look-alike or a neighbour on a shared domain gets nothing.
        let saved = t.isPrivate || t.url?.scheme != "https" ? [] : Passwords.all().filter { plain($0.host) == plain(host) && !$0.user.isEmpty }
        guard let login = saved.first(where: { user == nil || $0.user.localizedCaseInsensitiveContains(user!) }), let browser,
              browser.handoffs.first(where: { $0.tab === t }) == nil,
              await showing(L("Waiting for your OK"), on: t, { await browser.askAgent(L("sign in as \(login.user) with your saved password"), host: host, always: false, kind: "sign in") }),
              await Passwords.unlock(), let password = Passwords.password(login), plain(t.url?.host() ?? "") == plain(host)
        else { return try await handoff(t, reason) }

        let before = mark(t)
        /// Fills what is on the page now: the name, the password or both. Says whether the password went in.
        func step() async -> Bool? {
            let r = (try? await page(t, """
                const seen = every('input').filter(shown), pw = seen.find(e => e.type === 'password');
                const name = seen.find(e => /^(text|email|tel|)$/.test(e.type) && !isSearch(e) && (!pw || e.compareDocumentPosition(pw) & 4));
                if (!pw && !name) return null;
                if (name && name.value !== user) put(name, user);
                if (pw) put(pw, password);
                return { password: !!pw, enter: send(pw || name) };
                """, ["user": login.user, "password": password])) as? [String: Any]
            guard let r else { return nil }
            if r["enter"] as? Bool == true { try? Input.press("Enter", t.webView) }
            return r["password"] as? Bool
        }
        await showing(L("Signing in"), on: t) {
            let start = mark(t)
            guard await step() == false else { return await settle(t, since: start, grace: 1.5) }
            await settle(t, since: start, grace: 1.5) // the name was asked first; the password comes next
            guard plain(t.url?.host() ?? "") == plain(host), await needs(t) == "a password" else { return }
            let second = mark(t)
            _ = await step()
            await settle(t, since: second, grace: 1.5)
        }
        // A wrong password, a code, a captcha: the rest is the user's.
        if await !needs(t).isEmpty || isSignIn(t.url) { return try await handoff(t, reason) }
        return await outcome(t, "signed in as \(login.user).", since: before)
    }
}

extension Browser {
    func hand(over tab: Tab, agent: String, reason: String, session: String) -> Handoff {
        let h = Handoff(tab: tab, agent: agent, reason: reason, session: session)
        handoffs.append(h)
        if !isShown(tab) || !NSApp.isActive { notifyUser(h) }
        Task { await watch(h) }
        return h
    }

    /// Goes on by itself once what was asked for is gone and the page has moved past signing in.
    private func watch(_ h: Handoff) async {
        let commits = h.tab.commits
        var asked = false, clear = 0
        while h.end == nil {
            try? await Task.sleep(for: .seconds(1))
            guard tabs.contains(where: { $0 === h.tab }) else { return finish(h, .declined) } // the user closed it
            if h.forgotten { return finish(h, .declined) }
            let need = await Agent.needs(h.tab)
            if !need.isEmpty || Agent.isSignIn(h.tab.url) { asked = true; clear = 0; continue }
            clear = asked && !h.tab.webView.isLoading ? clear + 1 : 0
            if clear >= (h.tab.commits != commits ? 2 : 5) { finish(h, .done) } // without a new page it may be the pause between two steps
        }
    }

    /// The user takes the tab: it comes on screen with a bar saying what is asked.
    func take(_ h: Handoff) {
        if !isShown(h.tab) { (h.cameFrom, h.takenIn) = (selectedID, self) }
        selectedID = h.tab.id
        NSApp.activate()
    }

    func finish(_ h: Handoff, _ end: Handoff.End) {
        if h.unheard, end == .done { unclaimed[h.tab.id] = h }
        h.finish(end)
        handoffs.removeAll { $0 === h }
        if let w = h.takenIn, w.selectedID == h.tab.id, let back = h.cameFrom, tabs.contains(where: { $0.id == back }) {
            Stage.leave(h.tab)
            w.selectedID = back
        }
    }

    /// An agent needs an answer: a bounce, a sound, and a notification when Blue isn't in front.
    func callUser(_ text: String) {
        NSApp?.requestUserAttention(.informationalRequest)
        guard Bundle.main.bundleIdentifier == "app.samesame.browser" else { return }
        if Prefs.on(Prefs.agentSound) { NSSound(named: "Glass")?.play() }
        guard !NSApp.isActive else { return }
        Task {
            guard (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) == true else { return }
            let c = UNMutableNotificationContent()
            (c.title, c.body) = ("Blue", String(text.prefix(200)))
            try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "agent question", content: c, trigger: nil))
        }
    }

    private func notifyUser(_ h: Handoff) {
        NSApp.requestUserAttention(.informationalRequest)
        guard !NSApp.isActive, Bundle.main.bundleIdentifier == "app.samesame.browser" else { return }
        Task {
            guard (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) == true else { return }
            let c = UNMutableNotificationContent()
            c.title = L("\(h.agent) needs you")
            c.body = "\(Agent.place(h.tab)): \(h.reason)"
            c.userInfo = ["handoff": h.id.uuidString]
            try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: h.id.uuidString, content: c, trigger: nil))
        }
    }
}

/// At the bottom of the window: what an agent waits for. On the tab itself it stays out of the page's way.
struct HandoffCard: View {
    @Environment(Browser.self) private var browser
    let handoff: Handoff

    var body: some View {
        let here = browser.selectedID == handoff.tab.id
        HStack(spacing: 10) {
            AgentMark(working: true)
            VStack(alignment: .leading, spacing: 1) {
                Text(handoff.reason).fontWeight(.medium).lineLimit(2)
                // The reason is the agent's own words; the site isn't.
                Text("\(Agent.place(handoff.tab)) · " + (here ? L("\(handoff.agent) goes on when you're done") : L("\(handoff.agent) is waiting for you"))).lineLimit(1).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            Button("Not Now") { browser.finish(handoff, .declined) }
            if here {
                Button("Done") { browser.finish(handoff, .done) }.buttonStyle(.borderedProminent).tint(AgentMark.blue)
            } else {
                Button("Open Page") { browser.take(handoff) }.buttonStyle(.borderedProminent).tint(AgentMark.blue)
            }
        }
        .font(.system(size: 13))
        .padding(.leading, 14).padding(.trailing, 10).padding(.vertical, 9)
        .frame(maxWidth: 440)
        .panel(.rect(cornerRadius: 16))
        .shadow(color: .black.opacity(0.12), radius: 10, y: 3)
        .padding(.bottom, 20)
    }
}
