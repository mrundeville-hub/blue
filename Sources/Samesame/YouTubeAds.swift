import WebKit

/// Ads inside YouTube's own videos. They come from the same servers as the video, so no filter list can stop them; the
/// page is told about them in the player's data, and that part is dropped before the player reads it.
/// ponytail: YouTube renames these fields now and then. If ads come back, the names in `fields` are what to check;
/// until then the second half still jumps over an ad that starts.
@MainActor
enum YouTubeAds {
    static var active: Bool {
        Prefs.on(Prefs.adblock) && Prefs.on(Prefs.youtubeAds) && !SiteControls.has(.adblockOff, URL(string: "https://www.youtube.com/"))
    }

    static var script: WKUserScript { WKUserScript(source: js("(^|\\\\.)(youtube|youtube-nocookie)\\\\.com$"), injectionTime: .atDocumentStart, forMainFrameOnly: false) }

    static func js(_ hosts: String) -> String { """
    (() => {
      if (!new RegExp('\(hosts)').test(location.hostname)) return;
      const fields = ['adPlacements', 'adSlots', 'playerAds', 'adBreakHeartbeatParams'];
      const clean = o => {
        for (const x of Array.isArray(o) ? o : [o]) {
          if (!x || typeof x !== 'object') continue;
          for (const p of [x, x.playerResponse]) if (p && typeof p === 'object') for (const f of fields) if (f in p) delete p[f];
        }
        return o;
      };
      // Proxies, so the page's own look at these functions finds nothing odd.
      const wrap = (on, name, after) => { on[name] = new Proxy(on[name], { apply: (f, self, args) => after(Reflect.apply(f, self, args)) }); };
      wrap(JSON, 'parse', clean);
      wrap(Response.prototype, 'json', p => p.then(clean));
      let first; // the first video's data is written into the page itself
      Object.defineProperty(window, 'ytInitialPlayerResponse', { configurable: true, enumerable: true, get: () => first, set: v => { first = clean(v); } });

      const jump = () => {
        const player = document.querySelector('.html5-video-player.ad-showing'), v = player && player.querySelector('video');
        if (!v) return;
        if (isFinite(v.duration) && v.currentTime < v.duration - 0.2) v.currentTime = v.duration;
        player.querySelector('.ytp-skip-ad-button, .ytp-ad-skip-button, .ytp-ad-skip-button-modern')?.click();
      };
      for (const t of ['loadedmetadata', 'playing', 'timeupdate']) document.addEventListener(t, jump, true);
    })();
    """ }
}
