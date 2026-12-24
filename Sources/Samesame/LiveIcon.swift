import SwiftUI
import WebKit

// A tab shows the icon its page has now: Slack puts a dot on it when something is unread, Docs and Sheets have different ones on
// the same site. The site's own icon (Favicons) stays for everything that isn't an open page.

struct PageIcon {
    let host: String, icon: Favicons.SiteIcon
    /// The one the page came with; a sleeping tab goes back to it, as nobody knows any longer what is unread.
    let original: Favicons.SiteIcon
    var changed = false
    var first: PageIcon { PageIcon(host: host, icon: original, original: original) }
}

extension Favicons.SiteIcon {
    init?(_ data: Data) {
        guard let image = NSImage(data: data), let (tone, pixels) = Favicons.look(at: data) else { return nil }
        self.init(image: image, tone: tone, pixels: pixels)
    }
}

final class IconHandler: NSObject, WKScriptMessageHandler {
    /// Says the icon's address once the page is there, and again when the page changes it; once a second at most (some sites animate it).
    static let script = WKUserScript(source: """
    (() => {
      const best = () => [...document.querySelectorAll('link[rel~=icon i]')].filter(l => /^(https?|data:image)/.test(l.href) && (!l.media || matchMedia(l.media).matches))
        .map((l, i) => [/svg/.test(l.type + l.href.slice(0, 200)) ? 512 : parseInt(l.sizes.value) || 0, i, l.href]).sort((a, b) => b[0] - a[0] || b[1] - a[1])[0]?.[2] ?? '';
      let last = null, waits = false;
      const say = first => { const now = best(); if (now === last || now.length > 400000) return; const fresh = first || last === ''; last = now; window.webkit.messageHandlers.ssIcon.postMessage([now, fresh]); };
      const isLink = n => n.localName === 'link';
      say(true);
      new MutationObserver(all => {
        if (waits || !all.some(m => isLink(m.target) || [...m.addedNodes, ...m.removedNodes].some(isLink))) return;
        waits = true;
        setTimeout(() => { waits = false; say(false); }, 1000);
      }).observe(document.head ?? document.documentElement, { childList: true, subtree: true, attributes: true, attributeFilter: ['href', 'rel'] });
      addEventListener('pageshow', e => { if (e.persisted) { last = null; say(true); } }); // Back, to a page that was kept
    })();
    """, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient)

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let said = message.body as? [Any], said.count == 2, let address = said[0] as? String, let first = said[1] as? Bool,
              let webView = message.webView, let tab = Agent.browser?.tabs.first(where: { $0.owns(webView) }) else { return }
        Task { await tab.iconNamed(address, first: first) }
    }
}

extension Tab {
    var shownIcon: Favicons.SiteIcon? { icon.flatMap { $0.host == url?.host() ? $0.icon : nil } }

    func iconNamed(_ address: String, first: Bool) async {
        iconAsked = address
        guard let host = url?.host() else { return }
        guard !address.isEmpty, let link = URL(string: address) else { icon = nil; return }
        let inPage = link.scheme == "data"
        guard inPage || !offline else { return } // asking for it would tell the network something
        let ephemeral = isPrivate
        let found = await Task.detached(priority: .utility) { () -> Favicons.SiteIcon? in
            guard let data = inPage ? try? Data(contentsOf: link) : await Favicons.download(link, ephemeral: ephemeral), data.count < 1_000_000 else { return nil }
            return Favicons.SiteIcon(data)
        }.value
        guard iconAsked == address, url?.host() == host else { return } // the page went on meanwhile
        guard let found else { if first { icon = nil }; return }
        if first {
            // One too small to be sharp only replaces the site's when the page changes it, which means something.
            icon = found.pixels >= Favicons.sharp ? PageIcon(host: host, icon: found, original: found) : nil
        } else {
            icon = PageIcon(host: host, icon: found, original: icon?.host == host ? icon!.original : found, changed: true)
        }
    }

    /// "(3) Home": how many the page says are unread.
    nonisolated static func unread(in title: String) -> Int? { title.firstMatch(of: #/^[(\[](\d{1,4})\+?[)\]] /#).flatMap { Int($0.1) }.flatMap { $0 > 0 ? $0 : nil } }

    /// Slack doesn't count: "* general" has something unread, "! general" something for you. Elsewhere a star is a file that isn't saved.
    nonisolated static func slackUnread(_ title: String, _ url: URL?) -> Bool { url?.host() == "app.slack.com" && (title.hasPrefix("* ") || title.hasPrefix("! ")) }
}

extension Favicon {
    init(tab: Tab, size: CGFloat = 16) { self.init(url: tab.faviconURL, ephemeral: tab.isPrivate, size: size, live: tab.shownIcon) }

    /// A dot for a tab with no name beside it, when the page's title counts something unread and its icon doesn't show it.
    func unread(_ tab: Tab?) -> some View {
        overlay(alignment: .topTrailing) {
            if let tab, tab.isLoaded, tab.icon?.changed != true {
                let n = Tab.unread(in: tab.title)
                if n != nil || Tab.slackUnread(tab.title, tab.url) {
                    Circle().fill(.red).frame(width: 7, height: 7).overlay { Circle().stroke(.white, lineWidth: 1) }.offset(x: 3, y: -3)
                        .accessibilityLabel(n.map { L("\($0) unread") } ?? L("Unread"))
                }
            }
        }
    }
}
