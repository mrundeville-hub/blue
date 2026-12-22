import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// Saved text: type ; and its name in any box on a page, or ⌘; for all of them.
struct Snippet: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var text: String
}

@MainActor
enum Snippets {
    private static let key = "snippets", typedKey = "snippetsTyped"
    static let on = typedKey

    static var all: [Snippet] {
        get { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([Snippet].self, from: $0) } ?? [] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: key) }
    }

    /// Nothing runs in pages while there are none.
    static var active: Bool { Prefs.on(typedKey) && !all.isEmpty }

    static func matching(_ q: String) -> [Snippet] {
        let q = q.lowercased()
        let named = all.filter { $0.name.lowercased().hasPrefix(q) }
        return Array((named + all.filter { s in s.name.lowercased().contains(q) && !named.contains(s) }).prefix(6))
    }

    /// {date}, {time} and {clipboard}. {{places}} stay, for the page side to select.
    static func filled(_ text: String, now: Date = .now, clipboard: String? = NSPasteboard.general.string(forType: .string)) -> String {
        text.replacingOccurrences(of: "{date}", with: now.formatted(date: .long, time: .omitted))
            .replacingOccurrences(of: "{time}", with: now.formatted(date: .omitted, time: .shortened))
            .replacingOccurrences(of: "{clipboard}", with: clipboard ?? "")
    }

    static func menu(_ tab: Tab, _ browser: Browser) -> NSMenu {
        let m = NSMenu()
        for s in all {
            m.addItem(MenuAction.item(s.name) {
                Task {
                    guard await Selection.take(tab)?.editable == true, await Selection.replace(tab, with: filled(s.text)) else { return browser.show(L("Click into a text box first")) }
                }
            })
        }
        if !all.isEmpty { m.addItem(.separator()) }
        m.addItem(MenuAction.item(L("Edit Snippets…")) { browser.openSettings(.snippets) })
        return m
    }

    // MARK: Bring in

    /// macOS's own (System Settings → Keyboard → Text Replacements).
    static var system: [Snippet] {
        (UserDefaults.standard.array(forKey: "NSUserDictionaryReplacementItems") as? [[String: Any]] ?? []).compactMap { d in
            guard let name = d["replace"] as? String, let text = d["with"] as? String, (d["on"] as? Int ?? 1) != 0 else { return nil }
            return Snippet(name: clean(name), text: text)
        }
    }

    /// Raycast's "Export Snippets" file.
    static func raycast(_ data: Data) -> [Snippet] {
        (try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] ?? [])?.compactMap { d in
            guard let text = d["text"] as? String, let name = (d["keyword"] as? String).flatMap({ $0.isEmpty ? nil : $0 }) ?? d["name"] as? String else { return nil }
            return Snippet(name: clean(name), text: text)
        } ?? []
    }

    /// One word: it's typed after ";".
    static func clean(_ name: String) -> String {
        String(name.map { $0 == " " ? "-" : $0 }.drop { $0 == ";" || $0 == ":" }).filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
    }

    @discardableResult static func add(_ new: [Snippet]) -> Int {
        let names = Set(all.map(\.name)), fresh = new.filter { !$0.name.isEmpty && !names.contains($0.name) }
        all += fresh
        Web.reinstall()
        return fresh.count
    }

    // MARK: Page side

    /// Our own script world and a closed shadow root: the page can't read the names, or pretend to type (isTrusted).
    static let script = WKUserScript(source: #"""
    (() => {
      if (window.__ssSn) return; window.__ssSn = true;
      const post = m => window.webkit.messageHandlers.ssSnippet.postMessage(m);
      let box = null, items = [], at = 0, length = 0, turn = 0;
      const close = () => { if (box) box.host.remove(); box = null; turn++; };
      const place = () => {
        const a = document.activeElement;
        if (!a || a.closest('.monaco-editor, .cm-editor, .CodeMirror, .ace_editor')) return null;
        if (a.tagName === 'TEXTAREA' || a.tagName === 'INPUT' && /^(text|search|url|tel)$/.test(a.type))
          return { a, before: a.value.slice(0, a.selectionStart), rect: a.getBoundingClientRect() };
        const s = getSelection();
        if (!a.isContentEditable || !s.isCollapsed || !s.anchorNode || s.anchorNode.nodeType !== 3) return null;
        return { a, before: s.anchorNode.data.slice(0, s.anchorOffset), rect: s.getRangeAt(0).getBoundingClientRect() };
      };
      const mark = () => [...box.list.children].forEach((r, i) => { r.style.background = i === at ? 'color-mix(in srgb, AccentColor 30%, transparent)' : 'none'; });
      const draw = rect => {
        if (box) box.host.remove();
        const host = document.createElement('div'), list = document.createElement('div');
        host.style.cssText = 'all:initial;position:fixed;z-index:2147483647;';
        host.attachShadow({ mode: 'closed' }).append(list);
        list.style.cssText = 'color-scheme:light dark;background:Canvas;color:CanvasText;font:13px -apple-system,sans-serif;border:1px solid #8884;border-radius:10px;padding:4px;box-shadow:0 6px 24px #0004;width:280px;box-sizing:border-box;';
        items.forEach((s, i) => {
          const row = document.createElement('div'), text = document.createElement('span');
          row.style.cssText = 'padding:5px 8px;border-radius:7px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;cursor:default;';
          row.textContent = s.name + '  '; text.textContent = s.preview; text.style.opacity = 0.55; row.append(text);
          row.addEventListener('mousedown', e => { e.preventDefault(); if (e.isTrusted) { at = i; pick(); } });
          list.append(row);
        });
        document.documentElement.append(host);
        const h = list.offsetHeight, below = rect.bottom + 4 + h < innerHeight;
        host.style.left = Math.max(4, Math.min(rect.left, innerWidth - 288)) + 'px';
        host.style.top = (below ? rect.bottom + 4 : Math.max(4, rect.top - h - 4)) + 'px';
        box = { host, list }; mark();
      };
      const pick = async () => {
        const s = items[at], n = length; close();
        const text = await post({ pick: s.id }), p = place();
        if (typeof text !== 'string' || !p) return;
        const a = p.a;
        if (a.isContentEditable) {
          const sel = getSelection(), r = sel.getRangeAt(0); r.setStart(sel.anchorNode, sel.anchorOffset - n); sel.removeAllRanges(); sel.addRange(r);
          document.execCommand('insertText', false, text);
        } else {
          const start = a.selectionStart - n; a.setSelectionRange(start, a.selectionStart);
          document.execCommand('insertText', false, text);
          const i = a.value.indexOf('{{', start), j = a.value.indexOf('}}', i);
          if (i >= start && i < start + text.length && j > i) a.setSelectionRange(i, j + 2);
        }
      };
      document.addEventListener('input', async e => {
        if (!e.isTrusted) return;
        const p = place(), m = p && p.before.match(/(?:^|\s);([\p{L}\d_-]{1,40})$/u);
        if (!m) return close();
        const mine = ++turn, found = await post({ find: m[1] });
        if (mine !== turn) return;
        if (!found || !found.length) return close();
        items = found; at = 0; length = m[1].length + 1; draw(p.rect);
      }, true);
      document.addEventListener('keydown', e => {
        if (!box || !e.isTrusted) return;
        if (e.key === 'ArrowDown') at = (at + 1) % items.length; else if (e.key === 'ArrowUp') at = (at + items.length - 1) % items.length;
        else if (e.key === 'Enter' || e.key === 'Tab') pick(); else if (e.key === 'Escape') close(); else return;
        e.preventDefault(); e.stopImmediatePropagation(); if (box) mark();
      }, true);
      document.addEventListener('focusout', close, true);
      addEventListener('scroll', () => box && close(), true);
    })();
    """#, injectionTime: .atDocumentEnd, forMainFrameOnly: false, in: .defaultClient)
}

final class SnippetHandler: NSObject, WKScriptMessageHandlerWithReply {
    @MainActor
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) async -> (Any?, String?) {
        guard let m = message.body as? [String: String], let webView = message.webView, !Stage.holds(webView) else { return (nil, nil) } // an agent's typing
        if let q = m["find"] {
            return (Snippets.matching(q).map { ["id": $0.id.uuidString, "name": $0.name, "preview": String($0.text.prefix(80)).replacingOccurrences(of: "\n", with: " ")] }, nil)
        }
        return (Snippets.all.first { $0.id.uuidString == m["pick"] }.map { Snippets.filled($0.text) }, nil)
    }
}

struct SnippetsSettings: View {
    @AppStorage(Snippets.on) private var typed = true
    @State private var snippets = Snippets.all
    @State private var open: Snippet.ID?
    @State private var result: String?

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $typed) { Named(L("Type ; and a name in any box"), L("Matching ones appear as you type, ↩ puts one in. Not in password fields and code editors.")) }
                    .onChange(of: typed) { Web.reinstall() }
                LabeledContent("All snippets") { ShortcutRecorder(command: .snippets) }
            }
            Section {
                ForEach($snippets) { $s in
                    Removable(remove: { snippets.removeAll { $0.id == s.id } }) {
                        Text(";" + s.name).font(.body.monospaced())
                        Text(s.text.replacingOccurrences(of: "\n", with: " ")).foregroundStyle(.secondary).lineLimit(1)
                        Spacer()
                        Button(open == s.id ? "Done" : "Edit") { open = open == s.id ? nil : s.id }
                    }
                    if open == s.id {
                        TextField("Name", text: Binding(get: { s.name }, set: { s.name = Snippets.clean($0) }), prompt: Text("address").foregroundStyle(.tertiary))
                        TextField("Text", text: $s.text, axis: .vertical).lineLimit(2...10)
                    }
                }
                Button("New Snippet") {
                    let s = Snippet(name: "", text: "")
                    snippets.append(s)
                    open = s.id
                }
            } footer: {
                Text("{date}, {time} and {clipboard} are filled in. {{a place}} is selected, ready to type over.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Bring In") {
                LabeledContent {
                    Button("Bring In") { bring(Snippets.system) }.disabled(Snippets.system.isEmpty)
                } label: { Named(L("Text Replacements"), L("\(Snippets.system.count) in System Settings → Keyboard.")) }
                LabeledContent {
                    Button("Choose…") {
                        let panel = NSOpenPanel()
                        panel.allowedContentTypes = [.json]
                        if panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) { bring(Snippets.raycast(data)) }
                    }
                } label: { Named("Raycast", result ?? L("A file saved with Export Snippets.")) }
            }
        }
        .formStyle(.grouped)
        .onChange(of: snippets) {
            Snippets.all = snippets.filter { !$0.name.isEmpty && !$0.text.isEmpty }
            Web.reinstall()
        }
    }

    private func bring(_ new: [Snippet]) {
        result = L("Added \(Snippets.add(new)).")
        snippets = Snippets.all
    }
}
