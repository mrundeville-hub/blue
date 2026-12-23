import WebKit

// Text typed on a page and not sent yet keeps its tab from being put to sleep or archived: either would lose it.

final class TypedHandler: NSObject, WKScriptMessageHandler {
    /// In every frame, in a world of our own. Says once that something was typed; whether it still stands there is
    /// asked when it matters. Search fields don't count, nor does a form that was sent.
    /// The text itself goes to Drafts.swift, two seconds after typing began: no timer and no work for each key.
    static let script = WKUserScript(source: #"""
    (() => {
      const typed = new Set(); let said = false;
      const search = '[type=search],[role=searchbox],[role=combobox],[name=q],[name*=search i],[name=query]';
      const counts = el => el.isContentEditable || el.localName === 'textarea' && !el.matches(search)
        || el.localName === 'input' && /^(text|email|url|tel|number)$/.test(el.type) && !el.matches(search) && !el.closest('[role=search],form[action*=search i]');
      const take = el => {
        for (const old of typed) if (!old.isConnected) typed.delete(old);
        typed.add(el);
        if (!said) { said = true; window.webkit.messageHandlers.typed.postMessage(0); begin(); }
      };
      addEventListener('input', e => {
        const el = e.composedPath()[0];
        if (!e.isTrusted || !el.localName) return;
        if (el.type === 'password') secret = true;
        if (!typed.has(el)) { if (!counts(el)) return; take(el); }
        due ||= setTimeout(save, 2000);
      }, true);
      addEventListener('submit', e => { for (const el of typed) if (e.composedPath()[0].contains(el)) typed.delete(el); if (said) save(); }, true);
      addEventListener('pageshow', e => { if (e.persisted && typed.size) { window.webkit.messageHandlers.typed.postMessage(0); last = '[]'; soon(); } }); // Back, to a page that was kept

      \#(Drafts.js)
      window.__ssTyped = () => [...typed].some(el => el.isConnected && (el.isContentEditable ? el.textContent : el.value).trim() !== '');
    })();
    """#, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .defaultClient)

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let webView = message.webView, let tab = Agent.browser?.tabs.first(where: { $0.owns(webView) }) else { return }
        if let draft = message.body as? [String: Any] { tab.browser?.keep(draft, of: tab, in: message.frameInfo) } else { tab.typed.append(message.frameInfo) }
    }
}

extension Tab {
    /// These save every letter themselves; an edited page there would never sleep again.
    private static let savesItself = ["docs.google.com", "notion.so", "notion.com"]

    func hasUnfinishedText() async -> Bool {
        guard isLoaded, !Self.savesItself.contains(where: { url?.host() == $0 || url?.host()?.hasSuffix("." + $0) == true }) else { return false }
        for frame in typed {
            if (try? await webView.evaluateJavaScript("window.__ssTyped?.() === true", in: frame, contentWorld: .defaultClient)) as? Bool == true { return true }
        }
        return false
    }
}

extension Browser {
    /// Does `then` to the tabs with nothing unfinished on them: at once where nobody typed, else once the page has
    /// answered and `still` holds. A page that hangs doesn't answer, and stays. `stays`: said of one with text on it.
    func unlessUnfinished(_ list: [Tab], still: @escaping @MainActor (Tab) -> Bool, stays: @escaping @MainActor () -> Void = {}, _ then: @escaping @MainActor ([Tab]) -> Void) {
        then(list.filter { $0.typed.isEmpty || $0.agent })
        for t in list where !t.typed.isEmpty && !t.agent && !t.isAskedForText {
            t.isAskedForText = true
            Task {
                let unfinished = await t.hasUnfinishedText()
                t.isAskedForText = false
                if unfinished { stays() } else if still(t) { then([t]) }
            }
        }
    }
}
