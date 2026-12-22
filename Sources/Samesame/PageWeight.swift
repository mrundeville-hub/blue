import WebKit

// Heavy sites. YouTube's page holds 800 MB ten seconds after it opens, nearly all of it what its scripts keep, and the page in use
// can't be made to let go of it. Its phone version does the same in 260 MB and a quarter of the CPU, so a site can be opened as that.
// (Pages out of sight need nothing from here: in two minutes WebKit itself drops 30–45% of them, and forcing the rest out saves
// about 40 MB more a page, for a pause of up to 4 s.)

@MainActor
enum PageWeight {
    private static func pid(_ v: WKWebView) -> pid_t {
        v.responds(to: NSSelectorFromString("_webProcessIdentifier")) ? (v.value(forKey: "_webProcessIdentifier") as? NSNumber)?.int32Value ?? 0 : 0
    }

    /// What Activity Monitor shows for the page, in bytes; nil when there is no page.
    static func bytes(_ v: WKWebView) -> Int64? {
        var info = rusage_info_v4()
        let id = pid(v), done = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(id, RUSAGE_INFO_V4, $0) } }
        return id > 0 && done == 0 ? Int64(info.ri_phys_footprint) : nil
    }

    private static let key = "siteLight"
    static let phone = "Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Mobile/15E148 Safari/604.1"

    /// "www.youtube.com" and "m.youtube.com" are one site.
    nonisolated static func site(_ url: URL?) -> String? {
        guard let host = url?.host()?.lowercased() else { return nil }
        return ["www.", "m.", "mobile."].first { host.hasPrefix($0) && host.dropFirst($0.count).contains(".") }.map { String(host.dropFirst($0.count)) } ?? host
    }

    static func isLight(_ url: URL?) -> Bool { site(url).map { (UserDefaults.standard.stringArray(forKey: key) ?? []).contains($0) } ?? false }

    static func toggle(_ tab: Tab) {
        guard let url = tab.url, let site = site(url) else { return }
        let list = UserDefaults.standard.stringArray(forKey: key) ?? [], was = list.contains(site)
        UserDefaults.standard.set(was ? list.filter { $0 != site } : list + [site], forKey: key)
        Web.reinstall()
        tab.webView.load(URLRequest(url: was ? full(url) : url))
    }

    /// Not every site leaves its phone address by itself.
    nonisolated static func full(_ url: URL) -> URL {
        guard var c = URLComponents(url: url, resolvingAgainstBaseURL: false), let host = c.host, let site = site(url), host != site, !host.hasPrefix("www.") else { return url }
        c.host = "www." + site
        return c.url ?? url
    }

    static func apply(_ url: URL?, _ p: WKWebpagePreferences) {
        let set = NSSelectorFromString("_setCustomUserAgent:")
        if isLight(url), p.responds(to: set) { p.perform(set, with: phone) }
    }

    /// Phone YouTube takes the mouse but hardly any keys, and starts silent, in 360p: the usual keys, sound and 1080p.
    static var script: WKUserScript? {
        guard isLight(URL(string: "https://youtube.com")) else { return nil }
        return WKUserScript(source: youtube, injectionTime: .atDocumentStart, forMainFrameOnly: true)
    }

    static let youtube = """
    (() => {
      if (location.hostname !== 'm.youtube.com') return;
      const player = () => document.getElementById('movie_player'), video = () => document.querySelector('#movie_player video, video');
      addEventListener('keydown', e => {
        const v = video(), t = e.target;
        if (!v || !location.pathname.startsWith('/watch') || e.metaKey || e.ctrlKey || e.altKey || t.isContentEditable || /^(INPUT|TEXTAREA|SELECT)$/.test(t.tagName)) return;
        const by = { ArrowLeft: -5, ArrowRight: 5, KeyJ: -10, KeyL: 10 }[e.code];
        if (by) v.currentTime += by;
        else if (e.code === 'KeyK' || e.code === 'Space') v.paused ? v.play() : v.pause();
        else if (e.code === 'KeyM') { const p = player(); if (p?.isMuted) p.isMuted() ? p.unMute() : p.mute(); else v.muted = !v.muted; }
        else if (e.code === 'KeyF') document.fullscreenElement ? document.exitFullscreen() : player()?.requestFullscreen?.();
        else return;
        e.preventDefault(); e.stopImmediatePropagation();
      }, true);
      let last = '';
      document.addEventListener('playing', () => {
        const p = player(), id = new URLSearchParams(location.search).get('v') || location.pathname;
        if (id === last || !p?.setPlaybackQualityRange) return;
        if (!last) p.unMute?.(); // the first starts silent
        last = id; // once a video, so that another choice stays
        p.setPlaybackQualityRange('hd1080', 'hd1080');
      }, true);
    })();
    """
}
