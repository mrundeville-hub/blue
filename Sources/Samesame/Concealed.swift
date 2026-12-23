import SwiftUI
import UserNotifications
import WebKit

// What is private in Blue's own interface stays out of sight while a page here shares the screen or a window, and while the user says so
// (View → Hide Private Things: sharing by another app can't be seen from here). Every view asks `hidesPrivate`, or `hides` about a tab.

extension Browser {
    var hidesPrivate: Bool { store.hidesByHand || store.sharesScreen }

    /// The tab that shares and the pages on screen keep their names: who looks at the screen sees those anyway.
    func hides(_ tab: Tab) -> Bool { hidesPrivate && !tab.sharesScreen && !isShown(tab) }

    /// Until switched back or until Blue quits.
    func toggleHiding() { store.hidesByHand.toggle() }
}

extension Store {
    /// After a page began or ended it, and after tabs went: one that is closed says nothing any more.
    func lookWhoShares() {
        let now = (tabs + windows.compactMap(\.peek) + Little.all.map(\.tab)).contains(where: \.sharesScreen)
        if now != sharesScreen { sharesScreen = now }
    }
}

/// WebKit's word on whether a page shares the screen (SPI, so checked first). One that holds it back for a moment still shares it.
@MainActor final class ScreenWatch: NSObject {
    private static let key = "_displayCaptureState"
    private let page: WKWebView // strong: it must outlive this
    private let tell: (Bool) -> Void

    init?(_ page: WKWebView, _ tell: @escaping (Bool) -> Void) {
        guard page.responds(to: NSSelectorFromString(Self.key)) else { return nil }
        (self.page, self.tell) = (page, tell)
        super.init()
        page.addObserver(self, forKeyPath: Self.key, context: nil)
    }
    isolated deinit { page.removeObserver(self, forKeyPath: Self.key) }

    nonisolated override func observeValue(forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {
        MainActor.assumeIsolated { tell(page.value(forKey: Self.key) as? Int ?? 0 != 0) }
    }
}

extension View {
    /// A grey bar in the place of words, of the same length whatever they are.
    @ViewBuilder func concealed(_ on: Bool) -> some View { if on { Text(verbatim: "Something here").lineLimit(1).redacted(reason: .placeholder) } else { self } }
}

extension Notify {
    /// Every notification of Blue's is made here: while private things are hidden it says only that there is something.
    static func request(_ id: String, _ content: UNMutableNotificationContent) -> UNNotificationRequest {
        if Agent.browser?.hidesPrivate == true { (content.title, content.subtitle, content.body) = ("Blue", "", L("Something new. What it says is hidden for now")) }
        return UNNotificationRequest(identifier: id, content: content, trigger: nil)
    }
}

/// In the sidebar while things are hidden. An agent's question is hidden too, so this says that one waits.
struct HiddenSign: View {
    /// In the row over the page.
    var top = false
    @Environment(Browser.self) private var browser

    var body: some View {
        if browser.hidesPrivate {
            let asked = browser.agentApproval != nil || !browser.handoffs.isEmpty, byHand = browser.store.hidesByHand
            let words = asked ? L("An agent needs you") : L("Private things are hidden")
            let why = byHand ? L("Show Private Things") : L("Until the screen is no longer shared")
            Button { if byHand { browser.toggleHiding() } } label: {
                HStack(spacing: 8) {
                    Icon("eye-slash", size: 15).frame(width: 16)
                    if !top { Text(words).lineLimit(1); Spacer(minLength: 0) }
                }
                .foregroundStyle(.secondary).padding(.horizontal, 8).frame(height: 28).contentShape(.rect)
            }
            .buttonStyle(.plain).help(top ? words + ". " + why : why).accessibilityLabel(words).accessibilityHint(why)
        }
    }
}
