import AppKit
import EventKit
import SwiftUI
import WebKit

// Favorites that say what is new without being opened: a calendar's icon counts down to the next meeting and its card has the day,
// Gmail's card has the new letters. Meetings come from macOS's calendars, letters from the feed Gmail keeps for its inbox, asked for
// with the tab's own cookies, so the tab may sleep. In memory only; agents never hear of it. Off until switched on in Settings → Tabs.

@MainActor @Observable
final class Glance {
    static let shared = Glance()
    static let key = "liveFavorites"

    enum Kind { case calendar, mail }

    static func kind(_ tab: Tab) -> Kind? {
        guard UserDefaults.standard.bool(forKey: key), tab.kind == .favorite, !tab.isPrivate, let host = (tab.homeURL ?? tab.url)?.host() else { return nil }
        return host == "mail.google.com" ? .mail : host.hasPrefix("calendar.") ? .calendar : nil
    }

    // MARK: Meetings

    struct Meeting: Equatable, Identifiable {
        let id: String, title: String, start: Date, end: Date
        var place = "", join: URL?
        func minutes(_ now: Date) -> Int { Int((start.timeIntervalSince(now) / 60).rounded(.up)) }
    }

    private(set) var meetings: [Meeting] = []
    private(set) var now = Date.now
    private(set) var access = EKEventStore.authorizationStatus(for: .event)
    @ObservationIgnored private lazy var store = EKEventStore()

    /// macOS asks once; after a refusal only its own settings can change it.
    func allow() async {
        if access == .notDetermined { _ = try? await store.requestFullAccessToEvents() }
        else if access != .fullAccess { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!) }
        readMeetings()
    }

    func readMeetings() {
        (now, access) = (.now, EKEventStore.authorizationStatus(for: .event))
        guard access == .fullAccess else { return meetings = [] }
        let midnight = Calendar.current.startOfDay(for: now).addingTimeInterval(86_400 + 7200) // what begins right after midnight too
        meetings = store.events(matching: store.predicateForEvents(withStart: now, end: midnight, calendars: nil)).filter { e in
            !e.isAllDay && e.status != .canceled && e.attendees?.contains { $0.isCurrentUser && $0.participantStatus == .declined } != true
        }.sorted { $0.startDate < $1.startDate }.map { e in
            Meeting(id: "\(e.eventIdentifier ?? "")\(e.startDate.timeIntervalSince1970)", title: e.title ?? "", start: e.startDate, end: e.endDate,
                    place: e.location ?? "", join: Self.call(in: [e.url?.absoluteString, e.location, e.notes].compactMap(\.self).joined(separator: "\n")))
        }
    }

    /// The address of the call in what an invitation says.
    nonisolated static func call(in text: String) -> URL? {
        text.firstMatch(of: /https:\/\/(?:meet\.google\.com\/[a-z]|(?:[\w-]+\.)?zoom\.us\/(?:j|my|w)\/|teams\.(?:microsoft|live)\.com\/(?:l\/meetup-join|meet)\/|telemost\.yandex\.ru\/j\/)[^\s<>"')\]]*/)
            .flatMap { URL(string: $0.0.replacingOccurrences(of: "&amp;", with: "&")) }
    }

    /// What stands on the calendar's icon: within the hour before a meeting, and as it begins.
    nonisolated static func badge(_ meetings: [Meeting], _ now: Date) -> String? {
        meetings.first { $0.start.timeIntervalSince(now) > -300 && $0.end > now }.flatMap { m in
            let left = m.minutes(now)
            return left > 60 ? nil : left > 0 ? L("\(left)m") : L("Now")
        }
    }

    // MARK: Letters

    struct Letter: Equatable, Identifiable { var id = "", from = "", title = "", summary = "", date = Date.distantPast }

    /// Nil: not signed in, or no answer.
    private(set) var mail: [Tab.ID: [Letter]] = [:]
    @ObservationIgnored private var asked: [Tab.ID: Date] = [:]

    /// "https://mail.google.com/mail/u/1/": the account the favorite is for.
    static func inbox(_ tab: Tab) -> String {
        "https://mail.google.com/mail/u/\((tab.url ?? tab.homeURL)?.path().firstMatch(of: /^\/mail\/u\/(\d+)/).map { String($0.1) } ?? "0")/"
    }

    func readMail(_ tab: Tab, after: TimeInterval) async {
        guard Date.now.timeIntervalSince(asked[tab.id] ?? .distantPast) >= after, let url = URL(string: Self.inbox(tab) + "feed/atom") else { return }
        asked[tab.id] = .now
        let cookies = await Web.store(profile: tab.profile, isPrivate: false).httpCookieStore.allCookies().filter { c in
            let domain = c.domain.hasPrefix(".") ? String(c.domain.dropFirst()) : c.domain
            return (domain == "mail.google.com" || c.domain.hasPrefix(".") && domain == "google.com") && url.path().hasPrefix(c.path)
        }
        guard !cookies.isEmpty else { return mail[tab.id] = nil }
        var ask = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        ask.httpShouldHandleCookies = false
        for (field, value) in HTTPCookie.requestHeaderFields(with: cookies) { ask.setValue(value, forHTTPHeaderField: field) }
        // Not a step further: the cookies are for this address only.
        let answer = try? await URLSession(configuration: .ephemeral).data(for: ask, delegate: StayHere())
        guard let (data, response) = answer else { return } // no network: what was known stays
        mail[tab.id] = (response as? HTTPURLResponse)?.statusCode == 200 ? Self.letters(data) : nil
    }

    private final class StayHere: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? { nil }
    }

    nonisolated static func letters(_ data: Data) -> [Letter]? {
        guard let feed = try? XMLDocument(data: data, options: .nodeLoadExternalEntitiesNever).rootElement(), feed.name == "feed" else { return nil }
        func text(_ e: XMLElement?, _ name: String) -> String { e?.elements(forName: name).first?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        return feed.elements(forName: "entry").map { e in
            let author = e.elements(forName: "author").first, link = e.elements(forName: "link").first?.attribute(forName: "href")?.stringValue ?? ""
            return Letter(id: link.firstMatch(of: /[?&]message_id=([0-9a-f]+)/).map { String($0.1) } ?? text(e, "id"),
                          from: text(author, "name").isEmpty ? text(author, "email") : text(author, "name"),
                          title: text(e, "title"), summary: text(e, "summary"), date: (try? Date(text(e, "issued"), strategy: .iso8601)) ?? .distantPast)
        }
    }

    /// Something came since the tab was last looked at.
    func isNews(_ tab: Tab) -> Bool { Self.kind(tab) == .mail && mail[tab.id]?.contains { $0.date > tab.lastActive } == true }

    // MARK: When

    /// From the minute timer, and when it is switched on.
    func look(_ browser: Browser) {
        let live = browser.favorites.compactMap { t in Self.kind(t).map { (t, $0) } }
        if live.contains(where: { $0.1 == .calendar }) { readMeetings() }
        guard !EnergySaver.active else { return }
        for (tab, kind) in live where kind == .mail { Task { await readMail(tab, after: 290) } }
    }
}

// MARK: On the icon

/// "12m" on a calendar, a dot on mail.
struct GlanceMark: View {
    @Environment(Browser.self) private var browser
    @AppStorage(Glance.key) private var on = false
    let tab: Tab

    var body: some View {
        if on, !browser.hides(tab) {
            if Glance.kind(tab) == .calendar, let badge = Glance.badge(Glance.shared.meetings, Glance.shared.now) {
                Text(badge).font(.system(size: 9, weight: .semibold)).monospacedDigit().foregroundStyle(.white)
                    .padding(.horizontal, 4).frame(height: 13).background(.red, in: .capsule).offset(x: 13, y: 11)
            } else if Glance.shared.isNews(tab), !browser.isShown(tab) {
                Circle().fill(.red).frame(width: 7, height: 7).overlay { Circle().stroke(.white, lineWidth: 1) }.offset(x: 9, y: -9).accessibilityLabel("New mail")
            }
        }
    }
}

// MARK: The card

struct GlanceCard: View {
    let tab: Tab, kind: Glance.Kind

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if kind == .calendar { Meetings(tab: tab) } else { Letters(tab: tab) }
        }
        .frame(width: 260, alignment: .leading).padding(.vertical, 4)
    }
}

private struct Meetings: View {
    @Environment(Browser.self) private var browser
    let tab: Tab

    var body: some View {
        let all = Glance.shared.meetings, now = Glance.shared.now
        Group {
            if Glance.shared.access != .fullAccess {
                Named(L("Your meetings, here"), L("They come from the calendars on this Mac and stay on it."))
                Button("Allow Calendar") { Task { await Glance.shared.allow() } }.buttonStyle(.bordered)
            } else if let next = all.first {
                VStack(alignment: .leading, spacing: 2) {
                    let left = next.minutes(now)
                    Text(left <= 0 ? L("Now") : left <= 60 ? L("In \(left) min") : L("Next")).font(.callout).foregroundStyle(.secondary)
                    Text(next.title).font(.system(size: 14, weight: .semibold)).lineLimit(2)
                    Text(verbatim: (next.start..<next.end).formatted(date: .omitted, time: .shortened)).font(.callout).foregroundStyle(.secondary)
                    if next.join == nil, !next.place.isEmpty { Text(verbatim: next.place).font(.callout).foregroundStyle(.secondary).lineLimit(1) }
                }
                if let join = next.join { Button("Join") { browser.add(Tab(url: join, profile: tab.profile), select: true) }.buttonStyle(.borderedProminent) }
                if all.count > 1 { Divider() }
                ForEach(all.dropFirst().prefix(5)) { m in
                    HStack(spacing: 10) {
                        Text(verbatim: m.start.formatted(date: .omitted, time: .shortened)).monospacedDigit().foregroundStyle(.secondary)
                        Text(verbatim: m.title).lineLimit(1)
                    }
                }
            } else {
                Named(L("Nothing more today"), L("Not what your calendar says? Add its account to this Mac, with Calendars on."))
                Button("Accounts…") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Internet-Accounts-Settings.extension")!) }.buttonStyle(.bordered)
            }
        }
        .onAppear { Glance.shared.readMeetings() }
    }
}

private struct Letters: View {
    @Environment(Browser.self) private var browser
    let tab: Tab
    @State private var asking = true

    var body: some View {
        let letters = Glance.shared.mail[tab.id]
        HStack {
            Text("New mail").font(.system(size: 14, weight: .semibold))
            Spacer()
            Button { browser.add(Tab(url: URL(string: Glance.inbox(tab) + "?view=cm&fs=1"), profile: tab.profile), select: true) } label: { Icon("pencil-simple") }
                .buttonStyle(.plain).tip(L("New letter"))
        }
        .task { await Glance.shared.readMail(tab, after: 30); asking = false }
        if let letters {
            if letters.isEmpty { Text("Everything is read").foregroundStyle(.secondary) }
            ForEach(letters.prefix(4)) { l in
                Divider()
                Button { open(l) } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        HStack {
                            Text(verbatim: l.from).fontWeight(.semibold).lineLimit(1)
                            Spacer()
                            Text(verbatim: Calendar.current.isDateInToday(l.date) ? l.date.formatted(date: .omitted, time: .shortened) : l.date.formatted(.dateTime.day().month()))
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        Text(verbatim: l.title.isEmpty ? l.summary : l.title).lineLimit(1)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        } else { Text(asking ? "Looking…" : "Open Gmail and sign in to see it here").foregroundStyle(.secondary) }
    }

    /// In the favorite itself: only what stands after # changes, so an open Gmail doesn't load again.
    private func open(_ l: Glance.Letter) {
        browser.selectedID = tab.id
        if let url = URL(string: Glance.inbox(tab) + "#inbox/" + l.id) { tab.load(url) }
    }
}
