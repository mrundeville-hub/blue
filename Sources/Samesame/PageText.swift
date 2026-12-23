import Foundation
import WebKit

/// Settings → Privacy → "Search the text of pages": the words of the pages you opened, in history.db on this Mac and nowhere else,
/// so that a page is found by what it said. Agents have no way to it.
enum PageText {
    static let key = "pageText"
    /// Pages whose words are kept, and letters of each.
    static let pages = 3000, letters = 10_000

    @MainActor static func takes(_ tab: Tab, _ url: URL) -> Bool {
        guard Prefs.on(key), !tab.isPrivate, !tab.agent, let host = url.host(), !Agent.isSensitive(host) else { return false }
        // A page of search results has everybody's words in it: it would come up before the pages themselves.
        return !SearchEngine.allCases.contains { let e = $0.url("a"); return e.host() == host && e.path() == url.path() }
    }

    /// The words of the page, unless it asks for a password or a card.
    static let js = """
    if (document.querySelector('input[type=password], input[autocomplete^="cc-"]')) return '';
    const main = document.querySelector('main, [role=main]')?.innerText ?? '';
    return (main.length > 200 ? main : document.body?.innerText ?? '').replace(/\\s+/g, ' ').trim().slice(0, \(letters));
    """

    /// What was typed as an FTS5 query: every word has to be there. Russian words lose their ending, so "договора" finds "договор" too.
    /// ponytail: by length, not by grammar; a real stemmer if it finds too much.
    static func query(_ typed: String) -> String? {
        let words = typed.lowercased().split { !$0.isLetter && !$0.isNumber }
        guard words.contains(where: { $0.count > 2 }) else { return nil }
        return words.map { w in
            let russian = w.unicodeScalars.allSatisfy { (0x400...0x4FF).contains($0.value) }
            return "\"\(russian && w.count > 4 ? w.dropLast(w.count > 6 ? 2 : 1) : w)\"*"
        }.joined(separator: " ")
    }
}

/// A page found by its words, and the place they are in.
struct FoundText { let visit: Visit, place: String }

extension Browser {
    /// A moment after loading: apps draw themselves late, and a page left at once wasn't read.
    func keepText(of tab: Tab, at url: URL) {
        guard PageText.takes(tab, url) else { return }
        Task { [weak self, weak tab] in
            try? await Task.sleep(for: .seconds(3))
            guard let tab, tab.isLoaded, tab.url == url,
                  let text = try? await tab.webView.callAsyncJavaScript(PageText.js, contentWorld: .defaultClient) as? String,
                  let self, tab.url == url, PageText.takes(tab, url) else { return }
            historyStore.keep(text, of: url)
            await keepLines(of: tab, at: url)
        }
    }
}
