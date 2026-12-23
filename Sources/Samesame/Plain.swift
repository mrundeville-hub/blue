import WebKit

// "Open Without Blue's Changes": for a site that looks broken, one switch instead of eight. Its pages come as their makers sent them: without
// ad blocking, Boosts and hidden elements, extensions, clean links, the light version, the privacy signal, the user's fonts, and
// without scripts of ours in the page (skipping YouTube's ads, cookie banners, shortcuts, forms, JSON, titles of what plays). JavaScript
// switched off for the site is on again too.
// It keeps what protects the user or gives the page something it lacks: agents' limits, permissions, the fraud warning, https first,
// silence until a click, links to other apps, notifications, passkeys, saved passwords, and our listeners outside the page's own world.

extension Tab {
    /// Remembered for the site; what a private tab chose is forgotten with it.
    func isPlain(_ url: URL?) -> Bool {
        _ = browser?.siteVersion // the choice lives in UserDefaults: menus and bars redraw by this
        return Browser.boostHost(url).flatMap { plainHere[$0] } ?? SiteControls.has(.plain, url)
    }

    func togglePlain() {
        guard !isInternal, let now = loadError?.url ?? url else { return }
        let url = PageWeight.isLight(now) ? PageWeight.full(now) : now // off the phone's address, which would stay
        guard let host = Browser.boostHost(url) else { return }
        if isPrivate { plainHere[host] = !isPlain(url) } else { SiteControls.toggle(.plain, url) }
        Extensions.shared.sitesChanged()
        browser?.siteVersion += 1
        if url == now { reload() } else { load(url) }
    }
}
