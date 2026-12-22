import CoreImage.CIFilterBuiltins
import SwiftUI
import WebKit

// MARK: Color picker — sample any pixel on screen, copy its hex

@MainActor
enum ScreenColorPicker {
    static func pick(_ browser: Browser) {
        NSColorSampler().show { color in
            guard let c = color?.usingColorSpace(.sRGB) else { return }
            let hex = String(format: "#%02X%02X%02X", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255))
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(hex, forType: .string)
            MainActor.assumeIsolated { browser.show("Copied \(hex)") }
        }
    }
}

// MARK: QR code for the page

struct QRCodeView: View {
    let url: URL

    var body: some View {
        VStack(spacing: 10) {
            if let image = Self.image(url.absoluteString) {
                Image(nsImage: image).interpolation(.none).resizable().frame(width: 220, height: 220)
            }
            Text(url.host() ?? url.absoluteString).font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
    }

    static func image(_ text: String) -> NSImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8)
        f.correctionLevel = "M"
        guard let ci = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)),
              let cg = CIContext().createCGImage(ci, from: ci.extent) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: ci.extent.width, height: ci.extent.height))
    }
}

// MARK: JSON viewer — pretty, colored JSON instead of one long line

@MainActor
enum JSONViewer {
    static let script = WKUserScript(source: #"""
    (() => {
      if (!/json/i.test(document.contentType) || !document.body) return;
      const raw = document.body.innerText;
      let data; try { data = JSON.parse(raw); } catch { return; }
      const esc = s => String(s).replace(/[&<>]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;' }[c]));
      const render = (v, ind) => {
        if (v === null) return '<i class=n>null</i>';
        if (typeof v === 'string') return '<i class=s>"' + esc(v) + '"</i>';
        if (typeof v !== 'object') return '<i class=v>' + esc(v) + '</i>';
        const arr = Array.isArray(v), keys = arr ? v.map((_, i) => i) : Object.keys(v);
        if (!keys.length) return arr ? '[]' : '{}';
        const inner = ind + '  ';
        const items = keys.map(k => inner + (arr ? '' : '<i class=k>"' + esc(k) + '"</i>: ') + render(v[k], inner));
        return (arr ? '[' : '{') + '\n' + items.join(',\n') + '\n' + ind + (arr ? ']' : '}');
      };
      const pretty = render(data, '');
      // Styles go through a constructed stylesheet: strict CSPs (e.g. api.github.com) block <style> tags.
      const css = new CSSStyleSheet();
      css.replaceSync('body{margin:0;font:13px/1.5 ui-monospace,Menlo,monospace;background:#fff;color:#1d1d1f}' +
        '@media (prefers-color-scheme:dark){body{background:#1c1c1e;color:#e5e5e7}}' +
        '.bar{position:sticky;top:0;padding:8px 16px;background:inherit;border-bottom:1px solid #8883}' +
        'button{font:inherit;border:1px solid #8886;border-radius:6px;background:none;color:inherit;padding:2px 10px;cursor:pointer}' +
        'pre{margin:0;padding:12px 16px;white-space:pre-wrap;word-break:break-word}i{font-style:normal}' +
        '.k{color:#a626a4}.s{color:#50a14f}.v{color:#c18401}.n{color:#986801}' +
        '@media (prefers-color-scheme:dark){.k{color:#d19af0}.s{color:#98c379}.v{color:#e5c07b}.n{color:#d19a66}}');
      document.adoptedStyleSheets = [...document.adoptedStyleSheets, css];
      document.body.innerHTML = '<div class=bar><button id=t>Raw</button></div><pre id=o>' + pretty + '</pre>';
      let showingRaw = false;
      document.getElementById('t').onclick = () => {
        showingRaw = !showingRaw;
        document.getElementById('o')[showingRaw ? 'textContent' : 'innerHTML'] = showingRaw ? raw : pretty;
        document.getElementById('t').textContent = showingRaw ? 'Pretty' : 'Raw';
      };
    })();
    """#, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient)
}

// MARK: Rename a tab

@MainActor
enum RenameTab {
    static func ask(_ tab: Tab, _ browser: Browser) async {
        let alert = NSAlert()
        alert.messageText = "Rename Tab"
        alert.informativeText = "Leave empty to use the page's own title."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.stringValue = tab.customTitle ?? tab.title
        alert.accessoryView = field
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard await alert.ask() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespaces)
        tab.customTitle = name.isEmpty ? nil : name
        browser.save()
    }
}

extension NSAlert {
    /// Tests answer here instead of a person.
    @MainActor static var answer: ((NSAlert) -> NSApplication.ModalResponse)?

    /// A sheet on the browser window, not `runModal`: a modal loop freezes the main actor (agent tools
    /// included), and in a background app it opens behind other windows where nobody sees it.
    @MainActor func ask(in window: NSWindow? = nil) async -> NSApplication.ModalResponse {
        if let answer = Self.answer { return answer(self) }
        guard let window = window ?? NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) else { return runModal() }
        return await beginSheetModal(for: window)
    }
}
