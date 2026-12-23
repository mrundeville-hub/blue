import SwiftUI
@preconcurrency import Translation
import WebKit
import NaturalLanguage

/// Page translation with Apple's on-device Translation: text nodes go through a `TranslationSession`
/// and are written back in place; "Show Original" restores them. The SwiftUI `translationTask` (one for each translated
/// tab, App.swift) owns the session, so macOS handles language downloads and asks when the source language is unclear.
/// Text the page adds or changes later (endless feeds, comments) is translated as it comes.
@MainActor
enum Translate {
    static func toggle(_ tab: Tab, _ browser: Browser) {
        guard !tab.isInternal else { return }
        if tab.translated { Task { await restore(tab) } } else { start(tab) }
    }

    static func start(_ tab: Tab, to: Locale.Language? = nil) {
        Task {
            if tab.translated { await restore(tab) } // from one language to another: from the page's own words
            let l = await languages(tab)
            tab.translation = TranslationSession.Configuration(source: l.page, target: to ?? l.to ?? Locale.Language(identifier: "en"))
        }
    }

    private static func restore(_ tab: Tab) async {
        tab.translated = false
        tab.translation = nil
        _ = try? await tab.webView.callAsyncJavaScript(restoreJS, contentWorld: .defaultClient)
    }

    /// The user's languages (System Settings → Language & Region), each once.
    static var known: [Locale.Language] {
        Locale.preferredLanguages.map { Locale.Language(identifier: $0) }.reduce(into: []) { all, l in if !all.contains(where: { $0.languageCode == l.languageCode }) { all.append(l) } }
    }

    static func name(_ l: Locale.Language) -> String? {
        l.languageCode.flatMap { Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en").localizedString(forLanguageCode: $0.identifier) }
    }

    /// What the page is in, and the first of the user's languages it isn't in: with English, Russian set,
    /// an English page goes to Russian and anything else to English.
    static func languages(_ tab: Tab) async -> (page: Locale.Language?, to: Locale.Language?) {
        let sample = try? await tab.webView.evaluateJavaScript("document.body.innerText.slice(0, 3000)") as? String
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(sample ?? "")
        let page = recognizer.dominantLanguage.map { Locale.Language(identifier: $0.rawValue) }
        return (page, known.first { $0.languageCode != page?.languageCode })
    }

    static func run(_ session: TranslationSession, _ tab: Tab, _ browser: Browser) async {
        await run(tab, browser) { try await translate(session, $0) }
    }

    static func run(_ tab: Tab, _ browser: Browser, _ translate: ([(String, String)]) async throws -> [String: String]) async {
        func page(_ js: String, _ arguments: [String: Any] = [:]) async -> Any? {
            guard tab.isLoaded, tab.translation != nil, !Task.isCancelled else { return nil }
            return try? await tab.webView.callAsyncJavaScript(js, arguments: arguments, contentWorld: .defaultClient)
        }
        guard var texts = pairs(await page(startJS)), !texts.isEmpty else {
            if tab.translation != nil { browser.show(L("Nothing to translate")) }
            tab.translation = nil
            return
        }
        do {
            while true {
                // Batches, so a long page fills in from the top instead of all at once at the end.
                for start in stride(from: 0, to: texts.count, by: 150) {
                    let map = try await translate(Array(texts[start..<min(start + 150, texts.count)]))
                    guard await page(applyJS, ["t": map]) != nil else { return }
                    tab.translated = true
                }
                // Waits in the page for new text; answers with nothing every so often, so a closed tab isn't held for long.
                guard browser.selected === tab || browser.tabs.contains(where: { $0 === tab }), let more = pairs(await page(moreJS)) else { return }
                texts = more
            }
        } catch {
            if !Task.isCancelled, !tab.translated { browser.show(L("Can't translate: \(error.localizedDescription)")); tab.translation = nil }
        }
    }

    /// [(number of the text node, its text)]
    private static func pairs(_ value: Any?) -> [(String, String)]? {
        (value as? [[String]])?.compactMap { $0.count == 2 ? ($0[0], $0[1]) : nil }
    }

    /// Number → translation.
    nonisolated private static func translate(_ session: TranslationSession, _ texts: [(String, String)]) async throws -> [String: String] {
        let done = try await session.translations(from: texts.map { TranslationSession.Request(sourceText: $0.1, clientIdentifier: $0.0) })
        return Dictionary(done.compactMap { r in r.clientIdentifier.map { ($0, r.targetText) } }) { a, _ in a }
    }

    // A text the page itself keeps changing (a clock, a counter) is followed five times, then left alone.
    // ponytail: 20,000 pieces of text a page; more stay as they are.
    private static let startJS = """
    const skip = 'script,style,noscript,code,pre,kbd,samp,textarea,svg,math,[translate="no"],[contenteditable],.notranslate';
    const s = window.__ssTr = { nodes: [], originals: [], ours: [], tries: [], at: new WeakMap(), fresh: new Set() };
    const take = n => {
      const p = n.parentElement;
      if (!p || !/\\p{L}/u.test(n.nodeValue) || p.closest(skip)) return;
      let i = s.at.get(n);
      if (i === undefined) {
        if (s.nodes.length >= 20000) return;
        i = s.nodes.push(n) - 1; s.at.set(n, i); s.tries[i] = 0;
      } else if (s.ours[i] === n.nodeValue || ++s.tries[i] > 5) return;
      s.originals[i] = n.nodeValue; s.fresh.add(i);
    };
    const walk = root => {
      if (root.nodeType === 3) return take(root);
      if (root.nodeType !== 1) return;
      const w = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
      while (w.nextNode()) take(w.currentNode);
    };
    s.flush = () => { const out = [...s.fresh].filter(i => s.nodes[i].isConnected).map(i => [String(i), s.originals[i].trim()]); s.fresh.clear(); return out; };
    walk(document.body);
    s.watch = new MutationObserver(list => {
      for (const m of list) m.type === 'characterData' ? take(m.target) : m.addedNodes.forEach(walk);
      if (s.fresh.size && s.wake && !s.timer) s.timer = setTimeout(() => { s.timer = 0; s.wake && s.wake(s.flush()); }, 300);
    });
    s.watch.observe(document.body, { childList: true, characterData: true, subtree: true });
    return s.flush();
    """

    private static let applyJS = """
    const s = window.__ssTr; if (!s) return null;
    for (const [i, text] of Object.entries(t)) {
      const v = s.originals[i];
      if (s.nodes[i].nodeValue !== v) continue; // changed meanwhile: its new text is on its way
      s.ours[i] = v.match(/^\\s*/)[0] + text + v.match(/\\s*$/)[0];
      s.nodes[i].nodeValue = s.ours[i];
    }
    return true;
    """

    private static let moreJS = """
    const s = window.__ssTr; if (!s) return null;
    if (s.fresh.size) return s.flush();
    const got = await new Promise(done => { s.wake = done; setTimeout(done, 20000, []); });
    s.wake = null;
    return got;
    """

    private static let restoreJS = """
    const s = window.__ssTr; if (!s) return;
    s.watch.disconnect(); clearTimeout(s.timer);
    s.nodes.forEach((n, i) => { if (s.ours[i] !== undefined && n.nodeValue === s.ours[i]) n.nodeValue = s.originals[i]; });
    delete window.__ssTr;
    if (s.wake) s.wake(null);
    """
}
