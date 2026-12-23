import SwiftUI
import WebKit

/// Reader mode: Mozilla Readability (Apache-2.0, Resources/readability.js) pulls the article out of the
/// page and shows it in a clean overlay over it. The page underneath stays as it was; Esc or the
/// button closes the overlay, and any navigation drops it with the old document.
@MainActor
enum Reader {
    static var library: String? = Bundle.main.url(forResource: "readability", withExtension: "js")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }

    /// Shows or hides the overlay. Pages without an article (search results, apps) say so and stay put.
    static func toggle(_ tab: Tab, _ browser: Browser) {
        guard let library, !tab.isInternal else { return }
        Task {
            let result = try? await tab.webView.callAsyncJavaScript(script(library), contentWorld: .defaultClient) as? String
            switch result {
            case "on": tab.reader = true
            case "off": tab.reader = false
            default: browser.show(L("No article on this page"))
            }
        }
    }

    private static func script(_ library: String) -> String {
        let r = ReaderStyle()
        return """
        const old = document.getElementById('__ssReader');
        if (old) { old.remove(); document.documentElement.style.overflow = old.dataset.overflow; return 'off'; }
        \(library)
        const a = new Readability(document.cloneNode(true)).parse();
        if (!a || !a.content || (a.length || 0) < 300) return 'none';
        const host = document.createElement('div');
        host.id = '__ssReader';
        host.dataset.overflow = document.documentElement.style.overflow;
        host.style.cssText = 'position:fixed;inset:0;z-index:2147483647;overflow:auto;';
        const root = host.attachShadow({ mode: 'open' });
        const minutes = Math.max(1, Math.round((a.textContent || '').split(/\\s+/).length / 230));
        const esc = s => String(s || '').replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c]);
        // A sheet of our own: a <style> would be up to the site's Content-Security-Policy.
        const look = new CSSStyleSheet();
        look.replaceSync(`
          :host { all: initial; color-scheme: \(r.scheme); }
          .page { min-height: 100%; background: light-dark(\(r.colors.light)); color: light-dark(\(r.colors.text));
                  font: \(r.bold ? 600 : 400) \(r.size)px/\(r.line) \(r.css); letter-spacing: \(r.letters / 100)em; word-spacing: \(r.words / 100)em;
                  text-align: \(r.justify ? "justify" : "start"); hyphens: \(r.justify ? "auto" : "manual"); padding: 72px 24px 120px; box-sizing: border-box; }
          article { max-width: \(r.width)px; margin: 0 auto; }
          .meta { font: 13px/1.4 -apple-system, system-ui, sans-serif; color: light-dark(#86868b, #98989d); margin-bottom: 8px; }
          h1 { font-size: 36px; line-height: 1.2; margin: 0 0 28px; letter-spacing: -0.01em; }
          img, video, figure, iframe { max-width: 100%; height: auto; }
          figure { margin: 1.5em 0; } figcaption { font-size: 14px; color: light-dark(#86868b, #98989d); }
          a { color: light-dark(#0a66d8, #6aa9ff); }
          pre, code { font: 15px/1.5 ui-monospace, Menlo, monospace; } pre { overflow: auto; padding: 12px;
                  background: light-dark(#efece6, #2a2a2c); border-radius: 8px; }
          blockquote { margin: 1em 0; padding-left: 1em; border-left: 3px solid light-dark(#d8d4cc, #444); }
          table { border-collapse: collapse; max-width: 100%; display: block; overflow: auto; }
          td, th { border: 1px solid light-dark(#d8d4cc, #444); padding: 4px 8px; }
          .close { position: fixed; top: 16px; right: 20px; width: 32px; height: 32px; border: 0; border-radius: 16px;
                   background: light-dark(#0000000f, #ffffff1a); color: inherit; font: 18px/32px -apple-system, sans-serif; cursor: pointer; }
        `);
        root.adoptedStyleSheets = [look];
        root.innerHTML = `<div class="page"><button class="close" title="Close Reader (Esc)">✕</button><article>
          <div class="meta">${esc(location.host.replace(/^www\\./, ""))} · ${minutes} min read${a.byline ? ' · ' + esc(a.byline) : ''}</div>
          <h1>${esc(a.title)}</h1>${a.content}</article></div>`;
        const close = () => { host.remove(); document.documentElement.style.overflow = host.dataset.overflow;
                              window.webkit.messageHandlers.ssReaderClosed?.postMessage(1); };
        root.querySelector('.close').onclick = close;
        host.tabIndex = -1;
        host.addEventListener('keydown', e => { if (e.key === 'Escape') { e.stopPropagation(); close(); } });
        document.documentElement.style.overflow = 'hidden';
        document.documentElement.appendChild(host);
        host.focus();
        return 'on';
        """
    }
}

/// How Reader looks (Settings → Reading).
struct ReaderStyle: DynamicProperty {
    @AppStorage("readerPreset") var preset = "Original"
    @AppStorage(Prefs.readerTheme) var theme = "auto"
    @AppStorage(Prefs.readerFont) var font = "" // "" = the preset's
    @AppStorage(Prefs.readerSize) var size = 20
    @AppStorage(Prefs.readerWide) var wide = false
    @AppStorage("readerBold") var boldText = false
    @AppStorage("readerLine") var line = 1.65
    @AppStorage("readerLetters") var letters = 0.0 // % of the text size
    @AppStorage("readerWords") var words = 0.0
    @AppStorage("readerMargins") var margins = 0.0 // % narrower
    @AppStorage("readerJustify") var justify = false
    static let custom = [Prefs.readerFont, "readerBold", "readerLine", "readerLetters", "readerWords", "readerMargins", "readerJustify"]

    struct Preset {
        let name: String
        /// (light, dark)
        let paper: (String, String), ink: (String, String)
        var font = "serif", bold = false
    }

    static let presets = [
        Preset(name: "Original", paper: ("#faf8f4", "#1c1c1e"), ink: ("#1d1d1f", "#e8e6e3")),
        Preset(name: "Dim", paper: ("#eceded", "#121314"), ink: ("#5f6163", "#8f9194"), font: "sans"),
        Preset(name: "Paper", paper: ("#f4ecd8", "#29251d"), ink: ("#5b4636", "#dccfb4"), font: "Charter"),
        Preset(name: "Contrast", paper: ("#ffffff", "#000000"), ink: ("#000000", "#ffffff"), font: "sans", bold: true),
        Preset(name: "Evening", paper: ("#f3e2d3", "#3a2d26"), ink: ("#4a3327", "#ecd9c6"), font: "Palatino"),
        Preset(name: "Klein", paper: ("#eef2ff", "#0a1540"), ink: ("#001a5e", "#d5deff"), font: "rounded"),
    ]

    /// name → (CSS, SwiftUI's)
    static let fonts: [(name: String, title: String, css: String)] = [
        ("serif", "New York", #"ui-serif, "New York", Georgia, serif"#), ("sans", "San Francisco", "-apple-system, system-ui, sans-serif"),
        ("rounded", "SF Rounded", "ui-rounded, system-ui, sans-serif"), ("mono", "SF Mono", "ui-monospace, Menlo, monospace"),
        ("Charter", "Charter", "Charter, Georgia, serif"), ("Georgia", "Georgia", "Georgia, serif"), ("Palatino", "Palatino", "Palatino, serif"),
        ("Avenir Next", "Avenir Next", #""Avenir Next", sans-serif"#), ("Verdana", "Verdana", "Verdana, sans-serif"),
    ]

    // "sepia" was a theme before there were presets; it's Paper in light.
    var chosen: Preset { Self.presets.first { $0.name == (theme == "sepia" ? "Paper" : preset) } ?? Self.presets[0] }
    var scheme: String { theme == "dark" ? "dark" : theme == "auto" ? "light dark" : "light" }
    var colors: (light: String, text: String) { let c = chosen; return ("\(c.paper.0), \(c.paper.1)", "\(c.ink.0), \(c.ink.1)") }
    var fontName: String { font.isEmpty ? chosen.font : font }
    var css: String { Self.fonts.first { $0.name == fontName }?.css ?? "serif" }
    var bold: Bool { boldText || chosen.bold }
    var width: Int { Int((wide ? 900 : 680) * (1 - margins / 100)) }

    static func swiftUI(_ name: String, _ size: CGFloat, bold: Bool = false) -> Font {
        let w: Font.Weight = bold ? .semibold : .regular
        return switch name {
        case "serif": .system(size: size, weight: w, design: .serif)
        case "sans": .system(size: size, weight: w)
        case "rounded": .system(size: size, weight: w, design: .rounded)
        case "mono": .system(size: size, weight: w, design: .monospaced)
        default: .custom(name, size: size).weight(w)
        }
    }
}

/// Esc / ✕ inside the overlay: the toolbar button stops showing it as on.
final class ReaderClosed: NSObject, WKScriptMessageHandler {
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        Agent.browser?.tabs.first { message.webView.map($0.owns) ?? false }?.reader = false
    }
}
