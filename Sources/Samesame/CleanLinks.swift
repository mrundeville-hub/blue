import AppKit
import WebKit

/// Settings → Privacy → "Clean links": what an address carries only to tell who sent you there (utm_source, fbclid, …)
/// is taken off before the page is asked for, and from links that are copied or shared.
enum CleanLinks {
    static let key = "cleanLinks"

    /// On every site. Only marks no page needs: taking one more than that breaks somebody's link.
    private static let everywhere: Set = ["fbclid", "gclid", "gclsrc", "dclid", "gbraid", "wbraid", "srsltid", "msclkid", "yclid", "ysclid", "_openstat", "twclid", "ttclid",
                                          "li_fat_id", "igshid", "igsh", "mc_cid", "mc_eid", "_hsenc", "_hsmi", "__hssc", "__hstc", "__hsfp", "hsctatracking", "vero_id", "vero_conv",
                                          "oly_anon_id", "oly_enc_id", "wickedid", "epik", "s_cid", "_ga", "_gl", "guce_referrer", "guce_referrer_sig", "ref_src", "ref_url", "erid"]
    private static let sites: [(host: String, path: String, names: Set<String>)] = [
        ("youtube.com", "/", ["si", "pp", "feature"]), ("youtu.be", "/", ["si", "feature"]), ("open.spotify.com", "/", ["si"]),
        ("x.com", "/status/", ["s", "t"]), ("twitter.com", "/status/", ["s", "t"]), ("tiktok.com", "/", ["_t", "_r", "is_from_webapp", "sender_device"]),
        ("reddit.com", "/", ["share_id"]), ("linkedin.com", "/", ["trk", "trackingid", "lipi"]), ("bilibili.com", "/", ["spm_id_from", "vd_source"]),
        ("aliexpress.com", "/", ["spm", "scm"]), ("amazon.com", "/", ["pd_rd_i", "pd_rd_r", "pd_rd_w", "pd_rd_wg", "pf_rd_p", "pf_rd_r", "pf_rd_s", "pf_rd_t", "pf_rd_i", "ref_"]),
    ]

    /// The rest of the address stays as it is, letter by letter: some sites sign it.
    static func clean(_ url: URL) -> URL {
        guard let scheme = url.scheme, ["http", "https"].contains(scheme), let host = url.host()?.lowercased(), var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let query = parts.percentEncodedQuery, !query.isEmpty,
              !url.path().lowercased().contains("unsubscribe") else { return url } // a letter's way out knows you by such a mark
        let own = sites.filter { (host == $0.host || host.hasSuffix("." + $0.host)) && url.path().contains($0.path) }.reduce(into: Set<String>()) { $0.formUnion($1.names) }
        let all = query.split(separator: "&", omittingEmptySubsequences: false)
        let kept = all.filter { item in
            let name = item.prefix { $0 != "=" }.lowercased()
            return !name.hasPrefix("utm_") && !everywhere.contains(name) && !own.contains(name)
        }
        guard kept.count < all.count else { return url }
        parts.percentEncodedQuery = kept.isEmpty ? nil : kept.joined(separator: "&")
        return parts.url ?? url
    }

    /// For copying and sharing.
    static func shared(_ url: URL) -> URL { Prefs.on(key) ? clean(url) : url }

    /// The page to open instead; a site whose blocking is off in Site Controls gets its links whole.
    @MainActor static func opened(_ url: URL) -> URL { Prefs.on(key) && !SiteControls.has(.adblockOff, url) && !SiteControls.has(.plain, url) ? clean(url) : url }

    /// Copy Link of the page's menu: WebKit writes the link from the page's own process, a moment later.
    @MainActor static func replaceCopy(in menu: NSMenu) {
        guard Prefs.on(key), let i = menu.items.firstIndex(where: { $0.identifier?.rawValue == "WKMenuItemIdentifierCopyLink" }), let action = menu.items[i].action else { return }
        let theirs = menu.items[i], target = theirs.target
        let ours = MenuAction.item(theirs.title) {
            let board = NSPasteboard.general, before = board.changeCount
            NSApp.sendAction(action, to: target, from: theirs)
            Task {
                // It empties the pasteboard first and writes after: wait for the words, not for the change.
                for _ in 0..<40 where board.changeCount == before || board.string(forType: .string) == nil { try? await Task.sleep(for: .milliseconds(25)) }
                guard board.changeCount != before, let text = board.string(forType: .string), let url = URL(string: text) else { return }
                let clean = clean(url)
                guard clean != url else { return }
                board.declareTypes([.URL, .string], owner: nil)
                (clean as NSURL).write(to: board)
                board.setString(clean.absoluteString, forType: .string) // the address alone can't be pasted into a text
            }
        }
        ours.identifier = theirs.identifier
        ours.image = theirs.image
        menu.removeItem(at: i)
        menu.insertItem(ours, at: i)
    }
}

extension Tab {
    /// A link in the page: the same request without the marks. nil = let it go on as it is.
    func cleaned(_ action: WKNavigationAction) -> URLRequest? {
        guard !agent, action.targetFrame?.isMainFrame == true, action.request.httpMethod ?? "GET" == "GET", [.linkActivated, .other].contains(action.navigationType),
              // A window a script opened may be spoken to by its opener: it has to stay the same window.
              !(action.navigationType == .other && commits == 0 && scripted), let url = action.request.url, !isPlain(url) else { return nil }
        let clean = CleanLinks.opened(url)
        guard clean != url, cleanedLast.map({ $0.url == clean && $0.at.timeIntervalSinceNow > -10 }) != true else { return nil } // the site puts it back: let it
        cleanedLast = (clean, .now)
        var r = action.request
        r.url = clean
        return r
    }
}
