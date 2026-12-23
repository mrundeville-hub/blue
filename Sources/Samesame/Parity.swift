import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// Menu commands other browsers have: page, tab, site and window tools.
@MainActor
extension Browser {
    // MARK: Page

    /// ⌘⇧V: the clipboard's URL or text, opened like typed into the address bar.
    func pasteAndGo() {
        guard let s = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return }
        go(Browser.url(from: s))
    }

    func openFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.html, .pdf, .image, .plainText, .webArchive, .svg, .json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let tab = Tab(url: nil)
        add(tab, select: true)
        tab.webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
    }

    /// Web archive (.webarchive) or PDF of the whole page.
    func savePage(asPDF: Bool) {
        guard let tab = selected, !tab.isInternal, let window = tab.webView.window else { return }
        Task {
            let data: Data? = asPDF ? try? await tab.webView.pdf() : await withCheckedContinuation { c in
                tab.webView.createWebArchiveData { c.resume(returning: try? $0.get()) }
            }
            guard let data else { return show(L("Couldn't save the page")) }
            let panel = NSSavePanel()
            panel.nameFieldStringValue = (tab.displayTitle.isEmpty ? L("Page") : tab.displayTitle)
                .replacingOccurrences(of: "/", with: "-") + (asPDF ? ".pdf" : ".webarchive")
            panel.directoryURL = Prefs.downloadsDir
            guard await panel.beginSheetModal(for: window) == .OK, let url = panel.url else { return }
            do { try data.write(to: url); show(L("Saved")) } catch { show(L("Couldn't save: \(error.localizedDescription)")) }
        }
    }

    func copyMarkdownLink() {
        guard let tab = selected, let url = tab.url else { return }
        let title = tab.displayTitle.replacingOccurrences(of: "]", with: "\\]")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("[\(title)](\(CleanLinks.shared(url).absoluteString))", forType: .string)
        show(L("Copied Markdown link"))
    }

    func reloadWithoutCache() { selected?.webView.reloadFromOrigin() }

    /// This site's cookies and storage gone, then a fresh load (fixes stuck logins and broken pages).
    func clearSiteDataAndReload() {
        guard let tab = selected, let host = tab.url?.host() else { return }
        let domain = registrable(host)
        let store = tab.webView.configuration.websiteDataStore
        Task {
            let types = WKWebsiteDataStore.allWebsiteDataTypes()
            let records = await store.dataRecords(ofTypes: types).filter { $0.displayName == domain || $0.displayName.hasSuffix("." + domain) }
            await store.removeData(ofTypes: types, for: records)
            forgetDrafts { $0.profile == tab.profile && URL(string: $0.page)?.host().map(registrable) == domain }
            tab.draftsOff = tab.commits // the page has a last word
            tab.webView.reloadFromOrigin()
            show(L("Cleared \(domain)"))
        }
    }

    func pictureInPicture() {
        let float = FloatingVideo.shared
        if float.tucked != nil { return float.untuck() }
        if float.isOpen { return float.toTab() }
        guard let tab = selected else { return }
        FloatingVideo.prepare()
        Task { _ = try? await tab.webView.evaluateJavaScript("""
            (() => { const v = [...document.querySelectorAll('video')].find(v => !v.paused) || document.querySelector('video');
                     if (!v) return false;
                     if (document.pictureInPictureElement) document.exitPictureInPicture(); else v.requestPictureInPicture();
                     return true; })()
            """, in: tab.mediaFrame, contentWorld: .page) }
    }

    /// Mutes the whole page, calls too, and whatever it loads next.
    func toggleMute(_ tab: Tab? = nil) {
        guard let tab = tab ?? selected else { return }
        tab.muted.toggle()
        tab.applyMute()
        show(tab.muted ? L("Tab muted") : tab.isSiteMuted ? L("\(Self.boostHost(tab.url) ?? "") is muted") : L("Tab unmuted"))
    }

    // MARK: Developer

    /// Opens Web Inspector (private `_inspector`, guarded; otherwise right-click → Inspect Element works).
    func showInspector() {
        guard let wv = selected?.webView else { return }
        if wv.responds(to: Selector(("_inspector"))), let inspector = wv.value(forKey: "_inspector") as? NSObject,
           inspector.responds(to: Selector(("show"))) {
            inspector.perform(Selector(("show")))
        } else {
            show(L("Right-click the page → Inspect Element"))
        }
    }

    /// The page's current HTML in a new tab like this one (private stays private), and nowhere on disk.
    func viewSource() {
        guard let tab = selected, let url = tab.url else { return }
        Task {
            guard let html = try? await tab.webView.evaluateJavaScript("document.documentElement.outerHTML") as? String else { return }
            let t = tab.sibling(nil)
            t.title = L("Source of \(url.host() ?? tab.displayTitle)")
            add(t, select: true)
            t.webView.load(Data("<!-- \(url.absoluteString) -->\n\(html)".utf8), mimeType: "text/plain", characterEncodingName: "utf-8", baseURL: URL(string: "about:blank")!)
        }
    }

    // MARK: Tabs

    /// Siblings in the same sidebar list (same section and folder), in order.
    private func siblings(of tab: Tab) -> [Tab] {
        ordered.filter { $0.kind == tab.kind && $0.folder == tab.folder && $0.agent == tab.agent && $0.parent == tab.parent }
    }

    func closeOtherTabs(than tab: Tab? = nil) {
        guard let tab = tab ?? selected else { return }
        today.filter { $0.id != tab.id }.forEach { close($0) }
    }

    func closeTabsBelow(_ tab: Tab? = nil) {
        guard let tab = tab ?? selected, let i = today.firstIndex(where: { $0.id == tab.id }) else { return }
        today.suffix(from: i + 1).forEach { close($0) }
    }

    func moveSelected(by offset: Int) {
        guard let tab = selected else { return }
        let list = siblings(of: tab)
        guard let i = list.firstIndex(where: { $0.id == tab.id }) else { return }
        let j = i + offset
        guard list.indices.contains(j) else { return }
        let parent = tab.parent
        defer { if tab.parent != parent { tab.parent = parent; save() } }
        // Before the neighbor when going up; before the one after it when going down (nil = end).
        let target = offset < 0 ? list[j].id : (list.indices.contains(j + 1) ? list[j + 1].id : nil)
        if target == nil, let last = list.last, last.id != tab.id {
            // Going to the end of this list: before whatever follows it in the overall order.
            let all = tabs
            let after = all.firstIndex { $0.id == last.id }.flatMap { all.indices.contains($0 + 1) ? all[$0 + 1].id : nil }
            move(tab.id, before: after, kind: tab.kind, folder: tab.folder)
        } else {
            move(tab.id, before: target, kind: tab.kind, folder: tab.folder)
        }
    }

    /// Stops the chat and every delegated task.
    func stopAgents() {
        store.windows.forEach { $0.chat.stop() }
        tasks.forEach { $0.stop() }
        dropQuestions(from: nil)
        show(L("Agents stopped"))
    }

    // MARK: Window

    func toggleKeepOnTop() {
        guard let w = window ?? NSApp.mainWindow else { return }
        w.level = w.level == .floating ? .normal : .floating
        show(w.level == .floating ? L("Window stays on top") : L("Window no longer on top"))
    }
}

// MARK: Site controls

/// Per-site switches (View → Site Controls).
@MainActor
enum SiteControls {
    /// Per-site switches: each is a list of hosts in UserDefaults (without "www.").
    enum Switch: String { case adblockOff = "siteAdblockOff", pipOff = "sitePiPOff", developer = "siteDeveloperMode", plain = "sitePlain", muted = "siteMuted" }
    static var mutedInPrivate: [String: Bool] = [:]

    static func hosts(_ s: Switch) -> [String] { UserDefaults.standard.stringArray(forKey: s.rawValue) ?? [] }
    static func has(_ s: Switch, _ url: URL?) -> Bool { Browser.boostHost(url).map { hosts(s).contains($0) } ?? false }
    static func toggle(_ s: Switch, _ url: URL?) {
        guard let host = Browser.boostHost(url) else { return }
        let list = hosts(s)
        UserDefaults.standard.set(list.contains(host) ? list.filter { $0 != host } : list + [host], forKey: s.rawValue)
        if s == .adblockOff { Web.reinstall() } // YouTubeAds, CookieBanners
    }

    static let jsOffKey = "siteJavaScriptOff"
    static var jsOff: [String] { UserDefaults.standard.stringArray(forKey: jsOffKey) ?? [] }
    static func javaScriptOff(_ url: URL?) -> Bool { url?.host().map { jsOff.contains($0) } ?? false }

    static func toggleJavaScript(_ tab: Tab) {
        guard let host = tab.url?.host() else { return }
        let list = jsOff.contains(host) ? jsOff.filter { $0 != host } : jsOff + [host]
        UserDefaults.standard.set(list, forKey: jsOffKey)
        tab.webView.reload()
    }
}

// MARK: Hide elements ("zap")

/// Click elements to hide them on this site for good: each becomes a `display:none` rule in the site's Boost.
@MainActor
enum ElementHider {
    static func start(_ tab: Tab) {
        guard !tab.isInternal else { return }
        Task { _ = try? await tab.webView.evaluateJavaScript(js, in: nil, contentWorld: .defaultClient) }
    }

    /// The one under the pointer, at once (the page's menu). A link goes whole, not just its words.
    static func hide(_ tab: Tab, at p: CGPoint) {
        Task {
            let done = try? await tab.webView.callAsyncJavaScript("""
                \(selectorJS)
                const hit = document.elementFromPoint(x, y), el = hit?.closest('a[href], button') || hit;
                if (!el || el === document.body || el === document.documentElement) return false;
                const s = selector(el);
                el.style.setProperty('display', 'none', 'important');
                window.webkit.messageHandlers.ssHide.postMessage(s);
                return true;
                """, arguments: ["x": p.x, "y": p.y], contentWorld: .defaultClient) as? Bool
            tab.browser?.show(done == true ? L("Hidden. To bring it back: Styles in the site panel") : L("There's nothing to hide here"))
        }
    }

    private static let selectorJS = #"""
      const selector = el => {
        if (el.id && !/\d{3,}/.test(el.id)) return '#' + CSS.escape(el.id);
        const parts = [];
        for (let e = el; e && e !== document.body && parts.length < 5; e = e.parentElement) {
          let p = e.tagName.toLowerCase();
          const cls = [...e.classList].filter(c => !/\d{3,}|active|hover|open/.test(c)).slice(0, 2);
          if (cls.length) p += '.' + cls.map(c => CSS.escape(c)).join('.');
          const same = e.parentElement ? [...e.parentElement.children].filter(c => c.tagName === e.tagName) : [];
          if (same.length > 1 && !cls.length) p += `:nth-of-type(${same.indexOf(e) + 1})`;
          parts.unshift(p);
          if (e.id) { parts[0] = '#' + CSS.escape(e.id); break; }
        }
        return parts.join(' > ');
      };
    """#

    static var js: String {
        let hide = "const s = selector(target); target.style.setProperty('display', 'none', 'important'); window.webkit.messageHandlers.ssHide.postMessage(s);"
        return "(() => {\(selectorJS)\(picker(L("Click to hide · Esc when done"), hide))})()"
    }

    /// Outlines what is under the pointer; `picked` runs on a click, with `target`, and `left` on Esc.
    static func picker(_ hint: String, _ picked: String, left: String = "") -> String { #"""
      if (window.__ssHide) { \#(left) return; } window.__ssHide = true;
      const box = document.createElement('div');
      box.style.cssText = 'position:fixed;z-index:2147483647;pointer-events:none;background:rgba(255,59,48,.18);outline:2px solid #ff3b30;border-radius:3px;transition:all .05s';
      const tip = document.createElement('div');
      tip.textContent = \#(Boost.json(hint));
      tip.style.cssText = 'position:fixed;z-index:2147483647;top:12px;left:50%;transform:translateX(-50%);background:#111;color:#fff;font:13px -apple-system;padding:6px 12px;border-radius:8px;pointer-events:none';
      document.documentElement.append(box, tip);
      let target = null;
      const move = e => {
        target = e.target; const r = target.getBoundingClientRect();
        Object.assign(box.style, { left: r.left + 'px', top: r.top + 'px', width: r.width + 'px', height: r.height + 'px' });
      };
      const click = e => {
        e.preventDefault(); e.stopPropagation();
        if (!target) return;
        \#(picked)
      };
      const done = e => { if (e.key !== 'Escape') return; stop(); \#(left) };
      const stop = () => {
        removeEventListener('mousemove', move, true); removeEventListener('click', click, true); removeEventListener('keydown', done, true);
        box.remove(); tip.remove(); window.__ssHide = false;
      };
      addEventListener('mousemove', move, true); addEventListener('click', click, true); addEventListener('keydown', done, true);
    """# }
}

final class HideHandler: NSObject, WKScriptMessageHandler {
    @MainActor
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let selector = message.body as? String, !selector.isEmpty, let browser = Agent.browser,
              let host = Browser.boostHost(message.webView?.url) else { return }
        var boost = browser.boosts[host] ?? Boost()
        boost.css += (boost.css.isEmpty ? "" : "\n") + "\(selector) { display: none !important; }"
        browser.boosts[host] = boost
        browser.saveBoosts()
    }
}

// MARK: Quit guard ("Warn Before Quitting")

@MainActor
enum QuitGuard {
    static let key = "warnBeforeQuit"
    static var enabled: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
    private static var armedUntil = Date.distantPast

    /// ⌘Q once shows a hint; a second ⌘Q within 2 s quits. Quitting from the menu with the mouse just quits.
    static func shouldQuit() -> Bool {
        guard enabled, let e = NSApp.currentEvent, e.type == .keyDown, e.modifierFlags.contains(.command) else { return true }
        if armedUntil > .now { return true }
        armedUntil = .now.addingTimeInterval(2)
        Agent.browser?.show(L("Press ⌘Q again to quit"))
        return false
    }
}
