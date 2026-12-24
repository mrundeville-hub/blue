import AppKit
import Testing
@testable import Samesame

@Test func lettersOfTheInbox() throws {
    let feed = """
    <?xml version="1.0" encoding="UTF-8"?><feed version="0.3" xmlns="http://purl.org/atom/ns#"><title>Gmail - Inbox for me@example.com</title><fullcount>2</fullcount>
    <entry><title>Terms &amp; a draft</title><summary>Have a look</summary><link rel="alternate" href="https://mail.google.com/mail/u/0?account_id=me@example.com&amp;message_id=18cafe01&amp;view=conv&amp;extsrc=atom" type="text/html"/>
    <issued>2026-12-24T14:41:00Z</issued><id>tag:gmail.google.com,2004:1</id><author><name>Anna</name><email>anna@example.com</email></author></entry>
    <entry><title></title><summary>No subject</summary><issued>2026-12-24T12:00:00Z</issued><id>x</id><author><email>bob@example.com</email></author></entry></feed>
    """
    let l = try #require(Glance.letters(Data(feed.utf8)))
    #expect(l.map(\.from) == ["Anna", "bob@example.com"] && l[0].id == "18cafe01" && l[0].title == "Terms & a draft" && l[1].summary == "No subject")
    #expect(l[0].date.timeIntervalSince(l[1].date) == 9660)
    #expect(Glance.letters(Data("<html><body>Sign in</body></html>".utf8)) == nil && Glance.letters(Data()) == nil)
}

@Test func theNextMeeting() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func left(_ minutes: Double...) -> Int? { Glance.left(minutes.map { .init(id: "\($0)", title: "", start: now + $0 * 60, end: now + $0 * 60 + 1800) }, now) }
    #expect(left(11.5) == 12 && left(60) == 60 && left(61) == nil && left() == nil)
    #expect(left(-2) == 0 && left(-10, 20) == 20) // well under way: the one after it
    #expect(Glance.call(in: "Room 4\nJoin with Google Meet: https://meet.google.com/abc-defg-hij\nOr dial")?.absoluteString == "https://meet.google.com/abc-defg-hij")
    #expect(Glance.call(in: "<a href=\"https://us02web.zoom.us/j/123?pwd=x&amp;a=1\">")?.absoluteString == "https://us02web.zoom.us/j/123?pwd=x&a=1")
    #expect(Glance.call(in: "https://meet.google.com.evil.example/abc https://example.com/zoom.us/j/1") == nil)
}

@Test func slackSaysItWithAStar() {
    let slack = URL(string: "https://app.slack.com/client/T1/C1")
    #expect(Tab.slackUnread("* general (Channel) - Team - Slack", slack) && Tab.slackUnread("! general (Channel) - Team - Slack", slack))
    #expect(!Tab.slackUnread("general (Channel) - Team - Slack", slack) && !Tab.slackUnread("* notes.txt", URL(string: "https://editor.example/")))
}

@MainActor extension AgentReachTests {
    @Test func keptSitesLoadFromTheStart() {
        UserDefaults.standard.set(["kept.example"], forKey: Prefs.keepAwake)
        defer { UserDefaults.standard.removeObject(forKey: Prefs.keepAwake) }
        let b = Browser(persist: false)
        let kept = Samesame.Tab(url: URL(string: "https://kept.example/"), lazy: true), other = Samesame.Tab(url: URL(string: "https://other.example/"), lazy: true)
        b.tabs = [kept, other]
        b.wakeKept()
        #expect(kept.isLoaded && !other.isLoaded)
        kept.unload()
    }

    @Test func onlyCalendarsAndMailInFavoritesGlance() {
        UserDefaults.standard.set(true, forKey: Glance.key)
        defer { UserDefaults.standard.removeObject(forKey: Glance.key) }
        func tab(_ url: String, _ kind: TabKind = .favorite) -> Samesame.Tab { let t = Samesame.Tab(url: URL(string: url), lazy: true); t.kind = kind; return t }
        let mail = tab("https://mail.google.com/mail/u/1/#inbox")
        #expect(Glance.kind(mail) == .mail && Glance.inbox(mail) == "https://mail.google.com/mail/u/1/")
        #expect(Glance.kind(tab("https://calendar.google.com/calendar/u/0/r")) == .calendar && Glance.kind(tab("https://github.com/")) == nil)
        #expect(Glance.kind(tab("https://mail.google.com/mail/", .today)) == nil && Glance.inbox(tab("https://mail.google.com/mail/")) == "https://mail.google.com/mail/u/0/")
        UserDefaults.standard.set(false, forKey: Glance.key)
        #expect(Glance.kind(mail) == nil)
    }

    @Test func aNotificationMarksTheTileUntilItIsOpened() {
        let b = Browser(persist: false)
        let chat = Samesame.Tab(url: URL(string: "https://chat.example/"), lazy: true), other = Samesame.Tab(url: URL(string: "https://other.example/"), lazy: true)
        b.tabs = [chat, other]
        b.selectedID = other.id
        #expect(!b.hasNews(chat))
        chat.notified = .now + 1
        #expect(b.hasNews(chat) && !b.hasNews(other))
        chat.notified = .now
        b.selectedID = chat.id
        #expect(!b.hasNews(chat))
        b.selectedID = other.id
        #expect(!b.hasNews(chat)) // seen
    }
}
