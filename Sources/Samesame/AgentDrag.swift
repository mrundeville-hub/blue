import AppKit
import WebKit

// Dragging for agents: a row to another place, a card to another list, a slider. The page gets the mouse events a hand would make.
// Where it uses the browser's own drag and drop (`draggable`), WebKit would start a drag of the user's pointer: Blue takes that
// over (`beginDraggingSession` below) and carries it to its end by itself, so nothing is seen of it and the pointer stays free.

extension Input {
    /// One drag of an agent's in one web view.
    @MainActor final class Grab {
        let view: WKWebView
        /// What WebKit gave up to be carried, once the page has started a drag of its own.
        private var lifted: (session: NSDraggingSession, source: any NSDraggingSource, drag: PageDrag)?
        private(set) var at: NSPoint
        private let start: NSPoint
        private var done = false
        /// Out of the page.
        private static let beside = NSPoint(x: -10, y: -10)
        fileprivate(set) static var now: Grab?

        init(_ view: WKWebView, at p: NSPoint) {
            (self.view, at, start) = (view, p, p)
            Self.now = self
            send(.mouseMoved, view, at: p)
            send(.leftMouseDown, view, at: p)
        }

        fileprivate func lift(_ source: any NSDraggingSource) -> NSDraggingSession {
            let s = NSDraggingSession()
            lifted = (s, source, PageDrag(view, NSPasteboard(name: .drag), at: at, from: view, source.draggingSession(s, sourceOperationMaskFor: .withinApplication)))
            if done { end([]) } // it came only after the button was up
            return s
        }

        func move(to p: NSPoint) {
            at = p
            if let lifted { lifted.drag.move(to: p) } else { send(.leftMouseDragged, view, at: p) }
        }

        /// false = the page doesn't take it there.
        func drop() async -> Bool {
            guard let drag = lifted?.drag else { done = true; send(.leftMouseUp, view, at: at); return true }
            let how = await drag.over(), taken = !how.isEmpty && drag.drop()
            if !taken { view.draggingExited(drag) }
            // The page hears of the drop before it hears of the end.
            try? await Task.sleep(for: .milliseconds(80))
            end(taken ? how : [])
            return taken
        }

        /// Back where it was, and let go of beside the page: on the thing itself it would be a click.
        func giveUp() {
            if let drag = lifted?.drag { view.draggingExited(drag); return end([]) }
            move(to: start)
            done = true
            send(.leftMouseUp, view, at: Self.beside)
        }

        private func end(_ how: NSDragOperation) {
            done = true
            if let l = lifted, let window = view.window { l.source.draggingSession?(l.session, endedAt: window.convertPoint(toScreen: at), operation: how) }
            lifted = nil
            send(.leftMouseUp, view, at: Self.beside) // in a window behind others the page doesn't notice by itself that the button is up, and takes the next press for the same one
        }
    }
}

extension FocusWebView {
    override func beginDraggingSession(with items: [NSDraggingItem], event: NSEvent, source: any NSDraggingSource) -> NSDraggingSession {
        guard let grab = Input.Grab.now, grab.view === self else { return super.beginDraggingSession(with: items, event: event, source: source) }
        return grab.lift(source)
    }
}

extension Agent {
    /// "120,0": so many pixels to the right and down instead of a place on the page.
    static func offset(_ to: String) -> NSPoint? {
        to.wholeMatch(of: /\s*([+-]?\d{1,4})\s*,\s*([+-]?\d{1,4})\s*/).map { NSPoint(x: Double($0.1)!, y: Double($0.2)!) }
    }

    private static func ends(_ t: Tab, _ args: [String: Any]) async throws -> (from: (frame: Frame?, ref: String), to: (frame: Frame?, ref: String)?, by: NSPoint?) {
        guard let from = args["from"] as? String, let to = args["to"] as? String, !from.isEmpty, !to.isEmpty else { throw AgentError("say what to drag (from) and where (to)") }
        let by = offset(to)
        return (try await locate(t, from, anything: true), by == nil ? try await locate(t, to, anything: true) : nil, by)
    }

    /// What a drag may do is told by the words at both its ends: "Slide to pay", a "Buy" or a "Trash" things are dropped on.
    static func dragNeeds(_ t: Tab, _ args: [String: Any]) async throws -> Question? {
        let (a, b, by) = try await ends(t, args), host = place(t), together = b?.frame?.tag == a.frame?.tag
        var said = try await page(t, dragging + "return weigh(find(from), to && find(to), by)", ["from": a.ref, "to": together ? b?.ref ?? "" : "", "by": by.map { [$0.x, $0.y] } ?? []], in: a.frame) as? [String: Any] ?? [:]
        if let b, !together, let other = try await page(t, dragging + "return weigh(null, find(to), [])", ["to": b.ref], in: b.frame) as? [String: Any] {
            said["words"] = (said["words"] as? [String] ?? []) + (other["words"] as? [String] ?? [])
            said["to"] = other["to"]
        }
        let words = said["words"] as? [String] ?? [], from = said["name"] as? String ?? "", to = said["to"] as? String ?? ""
        let what = L("\(by == nil ? L("drag “\(from)” onto “\(to)”") : L("drag “\(from)” by \(args["to"] as? String ?? "") pixels")) in tab \(t.num)")
        let risky = risksByDrag(words)
        try await refusePaying(t, "drag", Deed(deeds: words), presses: true, submits: false, accepts: false, risky: risky, script: nil)
        // Pressed and let go on one and the same button, it is a click.
        if let ref = said["click"] as? String, let q = try await approvalNeeded("click", ["ref": ref, "tab": t.num]), q.kind != "use" {
            return Question(what: what, host: host, always: q.always, detail: q.detail, kind: q.kind)
        }
        if isConsent(t.url) { return Question(what: what, host: host, always: false, detail: t.url?.absoluteString, kind: "access") }
        if !risky, mode != .ask { return mayWork(t) ? nil : work(in: t, first: what) }
        let kind = !risky ? "use" : words.contains { $0.contains(trash) } ? "delete" : kind(of: words.joined(separator: " "))
        return Question(what: what, host: host, always: ["use", "submit", "send", "delete"].contains(kind), detail: kind == "send" ? (said["form"] as? String).flatMap { $0.isEmpty ? nil : $0 } : nil, kind: kind)
    }

    nonisolated(unsafe) private static let trash = /\b(trash|bin|recycle)\b|корзин|мусор/.ignoresCase()
    private static func risksByDrag(_ words: [String]) -> Bool {
        words.contains { $0.contains(trash) || $0.range(of: riskyWords, options: [.regularExpression, .caseInsensitive]) != nil || $0.range(of: riskyStarts, options: [.regularExpression, .caseInsensitive]) != nil }
    }

    /// Keys and a typed value move a slider too. One that pays or confirms at its end is left to `drag`, which refuses the first and asks about the second.
    static func refuseSliding(_ t: Tab, _ at: (frame: Frame?, ref: String)) async throws {
        guard t.dialog == nil, try await page(t, "return find(ref).matches('input[type=range],[role=slider]')", ["ref": at.ref], in: at.frame) as? Bool == true,
              let words = try await page(t, dragging + "return weigh(find(ref), null, [1, 0]).words", ["ref": at.ref], in: at.frame) as? [String], risksByDrag(words) || words.contains(where: pays) else { return }
        throw AgentError("this slider does more than set a value: use drag on it")
    }

    static func drag(_ t: Tab, _ args: [String: Any]) async throws -> String {
        let before = mark(t), (a, b, by) = try await ends(t, args), view = t.webView
        // The user may be dragging something of their own, and there is one clipboard for drags.
        for _ in 0..<50 where NSEvent.pressedMouseButtons != 0 || Input.Grab.now != nil { try await Task.sleep(for: .milliseconds(100)) }
        guard NSEvent.pressedMouseButtons == 0, Input.Grab.now == nil else { throw AgentError("something else is being dragged right now: try again") }
        await remember(t)
        guard let start = try await spot(t, a.frame, dragging + "S.lifted = held(find(ref)); return grip(find(ref))", ["ref": a.ref]) else { throw AgentError("there is nothing to take hold of: it can't be seen") }
        func inWindow(_ s: (x: Double, y: Double, width: Double)) -> NSPoint { Input.point(view, x: s.x, y: s.y, width: s.width) }
        let grab = Input.Grab(view, at: inWindow(start.top)), stood = await stands(t, a)
        defer { Task { try? await Task.sleep(for: .milliseconds(300)); Input.Grab.now = nil } } // WebKit may still be about to begin one
        var taken = true
        do {
            func go(to p: NSPoint, _ steps: Int) async throws {
                let from = grab.at
                for i in 1...steps {
                    try await Task.sleep(for: .milliseconds(16))
                    grab.move(to: NSPoint(x: from.x + (p.x - from.x) * Double(i) / Double(steps), y: from.y + (p.y - from.y) * Double(i) / Double(steps)))
                }
            }
            // A few pixels first: that is what tells a drag from a click, and what lies in the way may move aside.
            let p = inWindow(start.top)
            try await go(to: NSPoint(x: p.x + 6, y: p.y - 6), 4)
            try await Task.sleep(for: .milliseconds(60))
            let end: (own: (x: Double, y: Double), top: (x: Double, y: Double, width: Double))
            if let b {
                guard let s = try await spot(t, b.frame, dragging + "return reach(find(ref))", ["ref": b.ref]) else { throw AgentError("there is nothing to drop it on: it can't be seen") }
                end = s
            } else { end = ((start.own.x + by!.x, start.own.y + by!.y), (start.top.x + by!.x, start.top.y + by!.y, start.top.width)) }
            try await go(to: inWindow(end.top), 12)
            try await Task.sleep(for: .milliseconds(80))
            // What the user agreed to, or didn't need to, was this place and no other.
            let args: [String: Any] = ["from": a.ref, "to": b?.ref ?? "", "x": end.own.x, "y": end.own.y, "together": b == nil || a.frame?.tag == b?.frame?.tag]
            if let under = try await page(t, dragging + "return under(together && from ? S.els.get(from)?.deref() : null, to && find(to), x, y)", args, in: b == nil ? a.frame : b?.frame) as? [String: Any], let name = under["name"] as? String {
                let words = under["words"] as? [String] ?? []
                if under["covered"] as? Bool == true || words.contains(where: pays) || risksByDrag(words) { throw AgentError("not done: there it would be let go on “\(name)”. If that is the place, give it as `to`") }
            }
            taken = await grab.drop()
        } catch {
            grab.giveUp()
            throw error
        }
        let said = await outcome(t, taken ? "dragged." : "let go, but the page takes nothing there.", since: before, grace: 0.3, in: a.frame), stand = t.commits == before.commits && t.dialog == nil ? await stands(t, a) : ""
        return said + (stand.isEmpty ? "" : stand == stood ? "\n\nIt stands where it stood: \(stand)" : "\n\nIt stands now: \(stand)")
    }

    private static func stands(_ t: Tab, _ a: (frame: Frame?, ref: String)) async -> String {
        (try? await page(t, dragging + "return stands(S.els.get(ref)?.deref())", ["ref": a.ref], in: a.frame)) as? String ?? ""
    }

    /// Only these calls need it, so it isn't in `library`.
    static let dragging = #"""
    const real = e => e.closest('[draggable=true],li,tr,[role=listitem],[role=option],[role=row]'), item = e => real(e) || e;
    const alike = (x, y) => x !== y && x.tagName === y.tagName && (x.parentNode === y.parentNode || x.className && x.className === y.className || x.draggable && y.draggable);
    // What only the code says of an icon.
    const code = e => [e, ...e.querySelectorAll(':scope > svg, :scope > i')].flatMap(e => ['id', 'class', 'title', 'data-testid', 'data-icon'].map(a => e.getAttribute(a) || '')).join(' ').replace(/([a-z])([A-Z])/g, '$1 $2').toLowerCase().split(/[^a-z]+/)
      .filter(w => /^(send|submit|pay|buy|purchase|checkout|delete|remove|trash|bin|publish|transfer|destroy|unsubscribe)$/.test(w)).join(' ');
    const first = e => clean((e.innerText || '').trim().split('\n')[0]);
    // The words on something and close around it, up to what holds `stop` too; the buttons beside it speak for themselves.
    const around = (el, stop) => {
      const out = [];
      for (let e = el, i = 0; e && e !== document.body && i < 6; e = up(e)) {
        if (e.nodeType !== 1) continue;
        if (stop && inside(stop, e)) break;
        let s = clean(e.innerText);
        if (i && (e.getBoundingClientRect().height > 160 || s.length > 200)) break;
        for (const b of e.querySelectorAll(pressed)) if (!inside(el, b) && !inside(b, el)) s = s.replace(clean(b.innerText), ' ');
        out.push([e, [nameOf(e) === clean(e.innerText).slice(0, 80) ? '' : nameOf(e), s.length > 200 ? first(e) : s, e.title, code(e)].filter(Boolean).join(' ')]);
        i++;
      }
      return out;
    };
    const slide = /slide|swipe|провед|сдвин|смахн|свайп/i, sorting = /\b(re-?order(ing)?|(change|sort|the)( the)?( sort)? order)\b/gi;
    // A row dragged onto another of its list goes beside it, whatever they say ("Buy milk"); one that is only a command ("Buy now", "Trash") means it.
    const command = s => { const w = s.replace(/\b(drop|drag|here|now|to|the|your|this|it|place|for)\b|сюда|сейчас|перетащите|чтобы/gi, ' ').trim(); return w && !/\s/.test(w) ? w : ''; };
    const weigh = (a, b, by) => {
      const words = [], out = { words, name: a ? (nameOf(a) || first(item(a))).slice(0, 60) : '', to: b ? (nameOf(b) || first(b)).slice(0, 60) : '' };
      if (a) {
        for (const [e, s] of around(a)) if (slide.test(s) || !real(a) && (by.length || b && inside(b, e))) words.push(s.replace(sorting, ' '));
        const c = a.getBoundingClientRect(), x = c.x + c.width / 2 + by[0], y = c.y + c.height / 2 + by[1];
        const holds = e => { const r = e.getBoundingClientRect(); return b ? inside(b, e) : x >= r.left && x <= r.right && y >= r.top && y <= r.bottom; };
        const box = (function find(e) { return !e || e.nodeType === 9 ? null : e.nodeType === 1 && (e.matches(pressed + ',a[href],label,summary') || hand(e)) && holds(e) ? e : find(up(e)); })(a);
        if (box) out.click = refOf(box);
        out.form = drafted(a);
      }
      if (b) {
        if (a && alike(item(a), item(b))) words.push(command(first(item(b))), command(nameOf(item(b))), code(item(b)) === code(item(a)) ? '' : code(item(b)));
        else words.push(...around(b, a).map(x => x[1]));
        const over = b.closest(pressed);
        if (over && !(a && inside(a, over))) words.push(names(over));
      }
      out.words = words.filter(w => w.trim());
      return out;
    };
    // Where to take hold: the thumb of a slider, and of a card not the link or the button in it.
    const grip = el => {
      el = el.closest('[draggable=true]') || el;
      const p = aim(el, 'move'), r = el.getBoundingClientRect();
      if (p.x === undefined) return p;
      if (el.type === 'range') { const min = +el.min || 0, max = el.max === '' ? 100 : +el.max; return { ...p, x: r.x + 8 + (r.width - 16) * (max > min ? (el.value - min) / (max - min) : 0), y: r.y + r.height / 2 }; }
      for (const fy of [.5, .2, .8]) for (const fx of [.5, .2, .8, .05, .95]) {
        const x = r.x + r.width * fx, y = r.y + r.height * fy, hit = hitAt(x, y), own = hit?.closest('a[href],img,button,input,textarea,select,[contenteditable],[draggable=true]');
        if (hit && inside(hit, el) && (!own || inside(el, own))) return { x, y, w: innerWidth };
      }
      return p;
    };
    const reach = el => {
      const mid = () => { const r = el.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2, w: innerWidth, r }; };
      let p = mid();
      if (p.x < 0 || p.y < 0 || p.x >= innerWidth || p.y >= innerHeight) { el.scrollIntoView({ block: p.r.height > innerHeight ? 'center' : 'nearest', inline: 'nearest', behavior: 'instant' }); p = mid(); }
      return p.r.width < 1 || p.r.height < 1 ? { script: true } : { x: p.x, y: p.y, w: p.w };
    };
    // What lies at the end besides the place that was meant.
    const under = (a, b, x, y) => {
      const hit = hitAt(x, y), over = hit?.closest(pressed);
      if (!hit || a && (inside(hit, a) || inside(a, hit)) || b && (inside(hit, b) || inside(b, hit))) return null;
      return { name: (nameOf(over || hit) || first(hit)).slice(0, 60), covered: !!b && !!over, words: b ? [] : weigh(a, hit, []).words };
    };
    const held = el => ({ tag: item(el).tagName, text: clean(item(el).innerText) });
    // Its place among its like. A page that draws its list anew has another element with the same words there.
    const stands = el => {
      const e = el?.isConnected ? item(el) : S.lifted.text && every(S.lifted.tag).find(x => clean(x.innerText) === S.lifted.text), box = e?.parentElement;
      if (!box || e.matches('[role=slider],input')) return '';
      const all = [...box.children].filter(c => c.tagName === e.tagName && shown(c)), i = all.indexOf(e), name = x => `“${(nameOf(x) || first(x)).slice(0, 40)}”`;
      const list = [box, box.parentElement].includes(document.body) ? box.getAttribute('aria-label') || '' : box.getAttribute('aria-label') || (first(box.parentElement) !== first(box) ? first(box.parentElement) : '');
      if (all.length < 2 && !list) return '';
      return `${i + 1} of ${all.length}` + (list ? ` in “${list.slice(0, 40)}”` : '') + (i > 0 ? `, after ${name(all[i - 1])}` : '') + (i < all.length - 1 ? `, before ${name(all[i + 1])}` : '');
    };

    """#
}
