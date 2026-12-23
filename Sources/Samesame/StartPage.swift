import SwiftUI

// What a window shows without a tab: the field of ⌘T with the tabs used last, and under it the sites gone to most and the agent's
// tasks and routines. ⌘T opens it too, if the user likes (Settings → Field).

/// Puts the field on a page of its own instead of over one.
struct Home: ViewModifier {
    let on: Bool, room: CGFloat, below: Bool

    func body(content: Self.Content) -> some View {
        if on {
            ScrollView {
                VStack(spacing: 28) {
                    content
                    if below { StartPage() }
                }
                .padding(.horizontal, 24).padding(.bottom, 24)
                .padding(.top, max(24, room * 0.14))
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.never).scrollBounceBehavior(.basedOnSize)
        } else { content }
    }
}

struct StartPage: View {
    @Environment(Browser.self) private var browser
    @State private var sites: [Visit] = []
    @State private var routines = Routines.all
    @State private var idea: Routine?

    var body: some View {
        let tasks = browser.listedTasks.prefix(3), news = Routines.news(browser), ahead = routines.filter { $0.on && !$0.prompt.isEmpty }.prefix(3)
        VStack(spacing: 28) {
            if !sites.isEmpty {
                HStack(alignment: .top, spacing: 4) { ForEach(sites, id: \.url) { Site(visit: $0) } }
            }
            if AI.level != .off, !tasks.isEmpty || !news.isEmpty || !ahead.isEmpty || idea != nil {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Tasks and Routines").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary).padding(.horizontal, 8).padding(.bottom, 4)
                    ForEach(tasks, id: \.key) { TaskRow(task: $0, close: {}) }
                    ForEach(news) { n in line(n.title, "", AgentMark()) { n.action?() } }
                    ForEach(ahead) { r in line(r.prompt, RoutinesSettings.when(r), Icon("clock-countdown").foregroundStyle(.secondary)) { browser.openSettings(.routines) } }
                    if let idea {
                        line(idea.prompt, L("Add") + " · " + RoutinesSettings.when(idea), Icon("plus").foregroundStyle(.secondary)) {
                            var r = idea
                            r.last = .now
                            Routines.all.append(r)
                            (routines, self.idea) = (Routines.all, nil)
                        }
                    }
                }
                .font(.system(size: 13))
            }
        }
        .frame(maxWidth: 560)
        .onAppear {
            sites = Prefs.on(Prefs.fieldFrequent) ? Array(browser.historyStore.frequent(limit: 7)) : []
            routines = Routines.all
            if AI.level == .on, routines.isEmpty { idea = Routines.ideas(browser.frequentHosts).first }
        }
    }

    private func line(_ title: String, _ when: String, _ icon: some View, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            HStack(spacing: 8) {
                icon.frame(width: 16)
                Title(title)
                Spacer(minLength: 12)
                Text(when).foregroundStyle(.secondary).fixedSize()
            }
            .padding(.horizontal, 8).frame(height: 32).hoverRow()
        }
        .buttonStyle(.plain)
    }

    private struct Site: View {
        @Environment(Browser.self) private var browser
        let visit: Visit

        var body: some View {
            let host = visit.url.host() ?? ""
            Button {
                // A tab on that site is gone to; the page itself opens only when there is none.
                if let t = browser.tabs.filter({ $0.url?.host() == host && !$0.agent && !$0.isPrivate }).max(by: { $0.lastActive < $1.lastActive }) { browser.selectedID = t.id } else { browser.go(visit.url) }
            } label: {
                VStack(spacing: 8) {
                    Favicon(url: URL(string: "https://\(host)/favicon.ico"), size: 22).frame(width: 48, height: 48).background(.primary.opacity(0.06), in: .rect(cornerRadius: 12))
                    Title(Self.name(host)).font(.system(size: 12)).foregroundStyle(.secondary)
                }
                .padding(.vertical, 8).frame(maxWidth: .infinity).hoverRow()
            }
            .buttonStyle(.plain).help(host)
        }

        /// "www.github.com" → "github", "mail.google.com" → "mail.google".
        static func name(_ host: String) -> String {
            let parts = host.split(separator: ".").drop { $0 == "www" }
            return parts.count > 1 ? parts.dropLast().joined(separator: ".") : host
        }
    }
}
