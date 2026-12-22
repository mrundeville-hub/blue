import SwiftUI

/// What an agent should know before working on a site, and what the user can ask for there with one click.
/// The text goes to an agent once, with the first page of that site it opens.
struct SiteSkill: Codable, Identifiable, Equatable {
    struct Action: Codable, Identifiable, Equatable {
        var id = UUID()
        var name = "", prompt = ""
        init(_ name: String = "", _ prompt: String = "") { (self.name, self.prompt) = (name, prompt) }
        static func == (a: Action, b: Action) -> Bool { a.name == b.name && a.prompt == b.prompt }
    }
    var host: String
    var text = ""
    var actions: [Action] = []
    var id: String { host }
}

@MainActor
enum SiteSkills {
    private static let key = "siteSkills", offKey = "siteSkillsOff"

    /// The user's, over the ones that come with Blue.
    static var own: [SiteSkill] {
        get { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([SiteSkill].self, from: $0) } ?? [] }
        set { UserDefaults.standard.set(newValue.isEmpty ? nil : try? JSONEncoder().encode(newValue), forKey: key) }
    }
    static var off: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: offKey) ?? []) }
        set { UserDefaults.standard.set(newValue.sorted(), forKey: offKey) }
    }
    static var all: [SiteSkill] { (own + standard.filter { s in !own.contains { $0.host == s.host } }).sorted { $0.host < $1.host } }

    /// The nearest one: mail.google.com before google.com.
    static func of(_ url: URL?) -> SiteSkill? {
        guard let host = url?.host()?.lowercased() else { return nil }
        let off = off
        return all.filter { (host == $0.host || host.hasSuffix("." + $0.host)) && !off.contains($0.host) }.max { $0.host.count < $1.host.count }
    }

    private static func a(_ name: String, _ prompt: String) -> SiteSkill.Action { .init(name, prompt) }
    static let standard: [SiteSkill] = [
        SiteSkill(host: "mail.google.com", text: "Search by address: https://mail.google.com/mail/u/0/#search/ and the query, percent-encoded (from:ana is:unread newer_than:7d has:attachment). Folders: #inbox, #starred, #sent, #drafts. A new letter with everything filled in: https://mail.google.com/mail/u/0/?view=cm&fs=1&to=…&su=…&body=… ; it stays a draft until Send. Rows in the list show sender, subject and the first words, often enough without opening the letter.",
                  actions: [a(L("What Needs a Reply?"), L("Which letters from the last few days need a reply from me? Say who, about what, and by when.")), a(L("Summarize This Letter"), L("Summarize this letter and what it wants from me.")), a(L("Draft a Reply"), L("Draft a reply to this letter in its language and tone. Leave it as a draft."))]),
        SiteSkill(host: "calendar.google.com", text: "Go to a date by address: https://calendar.google.com/calendar/u/0/r/day/2026/3/14 (also /week/, /month/, /agenda/). A new event filled in: https://calendar.google.com/calendar/u/0/r/eventedit?text=Title&dates=20260314T100000/20260314T110000&location=…&details=… ; it's saved with Save. The agenda view reads best as text.",
                  actions: [a(L("What's Today?"), L("What's on my calendar today? Point out overlaps and free time.")), a(L("Find a Free Hour"), L("Find three free hours for a meeting this week, within working hours."))]),
        SiteSkill(host: "docs.google.com", text: "The editor draws on a canvas, so its text is often missing. Read a document at https://docs.google.com/document/d/ID/mobilebasic and a sheet at https://docs.google.com/spreadsheets/d/ID/htmlview. In a sheet, go to a cell with the name box at the top left, then type.",
                  actions: [a(L("Summarize"), L("Summarize this document: its point, decisions and open questions.")), a(L("Find Mistakes"), L("Read this document and list mistakes and unclear places. Don't change anything."))]),
        SiteSkill(host: "github.com", text: "Addresses save clicks: /OWNER/REPO/pulls?q=is:open+review-requested:@me, /OWNER/REPO/issues?q=…, /pull/N/files for the changes, /blob/BRANCH/path?plain=1 for a file, /search?type=code&q=repo:OWNER/REPO+words, /commits/BRANCH, /releases. Long discussions hide comments behind “Load more”.",
                  actions: [a(L("Explain"), L("Explain what this is: what the repository, file, issue or pull request is about, for someone new to it.")), a(L("Review the Changes"), L("Review this pull request: what it changes, and bugs or risks with file and line. Don't post anything.")), a(L("What's New?"), L("What changed here recently? Releases, merged pull requests, notable issues."))]),
        SiteSkill(host: "linear.app", text: "Search and commands open with cmd+k. C starts a new issue, / searches. An issue's address is /TEAM/issue/ABC-123. Lists load as they're scrolled.",
                  actions: [a(L("My Week"), L("What's assigned to me, what's overdue, and what should I take first?")), a(L("Summarize"), L("Summarize this issue and its discussion: state, decisions, what's left."))]),
        SiteSkill(host: "slack.com", text: "cmd+k jumps to a channel or a person by name; cmd+g searches (from:@ana in:#general after:2026-01-01). Messages load upwards as the list is scrolled. Enter in the message box sends at once.",
                  actions: [a(L("What Did I Miss?"), L("What did I miss in this channel? Decisions, questions to me, and what I should answer.")), a(L("Draft a Reply"), L("Draft a reply to the last messages here. Show it to me, don't send it."))]),
        SiteSkill(host: "x.com", text: "Search by address: https://x.com/search?q=…&f=live for the newest, with from:name, since:2026-01-01, min_faves:100. The list keeps only what is near the screen: read as you scroll.",
                  actions: [a(L("Summarize the Thread"), L("Summarize this thread and the most useful replies.")), a(L("Is It True?"), L("Check the claims in this post against other sources, with links."))]),
        SiteSkill(host: "youtube.com", text: "Search: /results?search_query=… . The words of a video: open “…more” under it, then “Show transcript”; the transcript with its times appears at the side. Jump with &t=90s.",
                  actions: [a(L("Summarize"), L("Summarize this video from its transcript, with the times of the main parts.")), a(L("Key Moments"), L("List this video's key moments with links to their times."))]),
        SiteSkill(host: "amazon.com", text: "Search: /s?k=words, cheapest first with &s=price-asc-rank, best rated with &s=review-rank. A product is /dp/ID, its reviews /product-reviews/ID?sortBy=recent. “Sponsored” rows are ads. Delivery and price depend on the address at the top.",
                  actions: [a(L("Is It a Good Deal?"), L("Is this a good deal? Compare the price elsewhere and say what reviews complain about.")), a(L("Sum Up the Reviews"), L("Sum up the reviews: what people like, what breaks, who it isn't for.")), a(L("Find Alternatives"), L("Find three better or cheaper alternatives to this and compare them in a table."))]),
        SiteSkill(host: "notion.so", text: "cmd+p finds a page by name. Long pages load as they're scrolled, and toggles hide text until opened. Typing changes the page at once: there is no Save.",
                  actions: [a(L("Summarize"), L("Summarize this page: its point, decisions and what's left to do.")), a(L("Find Tasks"), L("List the tasks on this page with who and when."))]),
        SiteSkill(host: "reddit.com", text: "https://old.reddit.com shows the same threads as plain pages, easier to read. Search: /search?q=…&sort=top&t=year, in one subreddit with /r/NAME/search?q=…&restrict_sr=1.",
                  actions: [a(L("Sum Up the Thread"), L("Sum up this thread: the question, the best answers and where people disagree."))]),
    ]

    /// The text for the site a call has reached, the first time this conversation is there.
    private static var told: [String: Set<String>] = [:]
    static func introduction(_ t: Tab) -> String {
        guard let s = of(t.url), !s.text.isEmpty, told[Agent.session, default: []].insert(s.host).inserted else { return "" }
        return "\n\n[Blue's notes for \(s.host): \(s.text)]"
    }

    static func run(_ a: SiteSkill.Action, on tab: Tab, _ browser: Browser) {
        guard AI.level != .off else { return browser.show(AI.offText) }
        browser.selectedID = tab.id
        if browser.chat.running || !browser.chat.items.isEmpty { browser.newChat() }
        if !browser.chatShown { browser.toggleChat(floating: false) }
        browser.chat.send(a.prompt, tab: tab)
    }

    /// `blue skills [site]`
    static func command(_ args: [String]) -> Never {
        let shown = all.filter { args.isEmpty || $0.host.contains(args[0].lowercased()) }
        print(shown.map { "# \($0.host)\n\($0.text)" + $0.actions.map { "\n- \($0.name): \($0.prompt)" }.joined() }.joined(separator: "\n\n"))
        exit(shown.isEmpty ? 1 : 0)
    }
}

struct SkillsSettings: View {
    @State private var skills = Routines.skills
    @State private var open: Skill.ID?
    @State private var sites = SiteSkills.all
    @State private var off = SiteSkills.off
    @State private var openSite: String?
    @State private var site = ""

    var body: some View {
        Form {
            Section {
                ForEach($skills) { $s in
                    Removable(remove: { skills.removeAll { $0.id == s.id } }) {
                        Text("/" + s.name).font(.body.monospaced())
                        Text(s.prompt).foregroundStyle(.secondary).lineLimit(1)
                        Spacer()
                        Button(open == s.id ? "Done" : "Edit") { open = open == s.id ? nil : s.id }
                    }
                    if open == s.id {
                        TextField("Name", text: Binding(get: { s.name }, set: { s.name = Snippets.clean($0.replacingOccurrences(of: "/", with: "")) }), prompt: Text("prices").foregroundStyle(.tertiary))
                        TextField("What to do", text: $s.prompt, axis: .vertical).lineLimit(2...10)
                    }
                }
                Button("New Skill") {
                    let s = Skill()
                    skills.append(s)
                    open = s.id
                }
            } header: { Text("Prompts") } footer: {
                Text("Type / and its name in the chat. What you add after it goes along.").font(.caption).foregroundStyle(.secondary)
            }
            Section {
                ForEach($sites) { $s in
                    HStack {
                        Named(s.host, s.actions.map(\.name).joined(separator: " · "))
                        Spacer()
                        if let own = SiteSkills.own.first(where: { $0.host == s.host }) {
                            let standard = SiteSkills.standard.first { $0.host == own.host }
                            Button(standard == nil ? "Delete" : "Reset") { SiteSkills.own.removeAll { $0.host == own.host }; openSite = nil; sites = SiteSkills.all }
                        }
                        Button(openSite == s.host ? "Done" : "Edit") { openSite = openSite == s.host ? nil : s.host }
                        Toggle("On", isOn: Binding(get: { !off.contains(s.host) }, set: { if $0 { off.remove(s.host) } else { off.insert(s.host) } })).labelsHidden().toggleStyle(.switch).controlSize(.mini)
                    }
                    if openSite == s.host {
                        TextField("What to know", text: $s.text, prompt: Text("Where things are, addresses that save clicks, what to be careful with").foregroundStyle(.tertiary), axis: .vertical).lineLimit(3...10)
                        ForEach($s.actions) { $a in
                            Removable(remove: { s.actions.removeAll { $0.id == a.id } }) {
                                TextField("Button", text: $a.name, prompt: Text("Name").foregroundStyle(.tertiary)).labelsHidden().frame(width: 150)
                                TextField("Prompt", text: $a.prompt, prompt: Text("What to do").foregroundStyle(.tertiary), axis: .vertical).labelsHidden().lineLimit(1...4)
                            }
                        }
                        Button("New Button") { s.actions.append(.init()) }
                    }
                }
                HStack {
                    TextField("Site", text: $site, prompt: Text("site.example").foregroundStyle(.tertiary)).labelsHidden().onSubmit(add)
                    Button("New Site", action: add).disabled(host == nil)
                }
            } header: { Text("Sites") } footer: {
                Text("Agents get the text when they first open the site, and the buttons ask for what they say. Yours take the place of Blue's.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onChange(of: skills) { Routines.skills = skills.filter { !$0.name.isEmpty && !$0.prompt.isEmpty } }
        .onChange(of: off) { SiteSkills.off = off }
        .onChange(of: sites) { SiteSkills.own = sites.filter { s in SiteSkills.standard.first { $0.host == s.host } != s && !(s.text.isEmpty && s.actions.isEmpty) } }
    }

    private var host: String? {
        let s = site.trimmingCharacters(in: .whitespaces).lowercased()
        return (URL(string: s.contains("://") ? s : "https://" + s)?.host()).flatMap { $0.contains(".") ? $0.replacing(/^www\./, with: "") : nil }
    }
    private func add() {
        guard let host else { return }
        if !sites.contains(where: { $0.host == host }) { sites.insert(SiteSkill(host: host), at: 0) }
        (openSite, site) = (host, "")
    }
}
