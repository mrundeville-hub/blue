import Foundation
import WebKit

// What a page says, line by line, and how that differs from what it said before. PageChanges.swift, Watching.swift and
// GonePage.swift stand on it. Everything is worked out here, without a model.

/// A paragraph, a heading, a row of a table. Kept as text, a line each, with what the page said about it in front.
struct Line: Equatable, Sendable {
    var text: String
    /// Mostly links, a button, or one of a list of dated things: it changes by itself.
    var quiet = false
    /// One of several cards alike: another card isn't news, another price on it is.
    var card = false
    var heading = false

    init(_ kept: some StringProtocol) {
        let marks = kept.prefix { Self.marks.contains($0) }
        text = String(kept.dropFirst(marks.count))
        (quiet, card, heading) = (marks.contains("\t"), marks.contains("\u{B}"), marks.contains("\u{C}"))
    }
    private static let marks: Set<Character> = ["\t", "\u{B}", "\u{C}"]

    static func all(_ kept: String) -> [Line] { kept.split(separator: "\n").map(Line.init) }
}

/// A part of a page the user chose: where it is. What it said helps to find it when it has moved.
struct Part: Codable, Equatable, Sendable { var path: String, tag: String }

enum PageLines {
    /// Letters of one page; what comes after isn't looked at.
    static let letters = 60_000

    /// What runs before every script here. `read` goes through what is shown, in order; `bare`: the user chose this part, so all of it counts.
    static let js = #"""
    const never = 'script,style,noscript,template,svg,canvas,video,audio,iframe,object,[aria-hidden=true]';
    const aside = 'nav,aside,footer,dialog,select,textarea,input,marquee,[role=navigation],[role=complementary],[role=contentinfo],[role=dialog],[role=alertdialog],[role=alert],[role=status],[role=log],[role=feed],'
      + '[role=timer],[role=marquee],[role=search],[aria-modal=true],[aria-live=polite],[aria-live=assertive],[aria-roledescription=carousel i]';
    const names = /(^|[-_\s])(comments?|disqus|replies|reviews?|related|recommend\w*|similar|trending|popular|latest|sidebar|ticker|carousel|slider|swiper|slick|testimonials?|cookies?|consent|gdpr|newsletter|subscribe|promo|advert\w*|ads?|sponsor\w*|share|social|breadcrumbs?|pagination|countdown|toast|popup|weather)([-_\s]|$)/i;
    const dated = /\bago|yesterday|today|назад|вчера|сегодня|\d:\d\d|\d{4}-\d\d-\d\d|\d[./]\d{1,2}[./]\d\d|\b(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.? \d|\d (jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec|янв|фев|мар|апр|ма[йя]|июн|июл|авг|сен|окт|ноя|дек)/i;
    const words = 'a,abbr,b,bdi,bdo,big,cite,code,data,del,dfn,em,font,i,ins,kbd,label,mark,q,s,samp,small,span,strong,sub,sup,time,td,th,u,var,wbr'.split(',');
    /// Text of nodes with spaces as they are seen; `map` gets the place of every letter.
    const compose = (nodes, map) => {
      if (!map) return nodes.map(n => n ? n.data : ' ').join('').replace(/\s+/g, ' ').trim();
      let s = '', gap = false;
      for (const n of nodes) {
        if (!n) { gap = true; continue }
        for (let i = 0; i < n.data.length; i++) {
          if (/\s/.test(n.data[i])) { gap = true; continue }
          if (gap && s) { s += ' '; map.push([n, i]) }
          gap = false; s += n.data[i]; map.push([n, i]);
        }
      }
      return s;
    };
    /// What several children alike are: things with dates (a feed), or cards.
    const media = 'img,picture,h2,h3,h4,h5,h6,[role=heading]';
    /// A link that stands by itself, not in a sentence.
    const leads = c => [...c.querySelectorAll('a[href]')].some(a => a.parentElement === c || a.querySelector(media) || a.textContent.trim().length > a.parentElement.textContent.trim().length * 0.8);
    const alike = el => {
      if (el.children.length < 3) return null;
      const groups = new Map();
      for (const c of el.children) { const k = c.localName + '.' + (c.classList[0] ?? ''); groups.has(k) ? groups.get(k).push(c) : groups.set(k, [c]) }
      const most = [...groups.values()].sort((a, b) => b.length - a.length)[0];
      if (most.length < 3) return null;
      const some = most.slice(0, 12), half = some.length / 2;
      if (some.filter(c => c.firstElementChild && (c.querySelector('time,relative-time,[datetime]') || dated.test(c.textContent.slice(0, 400)))).length >= half) return [most, 'quiet'];
      if (some.filter(c => c.textContent.length < 500 && c.querySelector(media) && leads(c)).length >= half) return [most, 'card'];
      return null;
    };
    const read = (root, bare) => {
      const out = [], total = root.textContent.length; let cur = null, left = \#(letters);
      const end = () => {
        if (cur) {
          const text = compose(cur.nodes);
          if (text) { left -= text.length; out.push({ text, nodes: cur.nodes, mark: (cur.quiet || cur.link > text.length * 0.6 ? '\t' : '') + (cur.card ? '\v' : '') + (cur.heading ? '\f' : '') }) }
        }
        cur = null;
      };
      const walk = (el, o) => {
        const same = bare ? null : alike(el), set = same && new Set(same[0]);
        for (const n of el.childNodes) {
          if (left <= 0 || out.length >= 3000) return;
          if (n.nodeType === 3) {
            const some = n.data.trim().length;
            if (!some && !cur) continue;
            cur ??= { nodes: [], link: 0, ...o };
            cur.nodes.push(n);
            if (o.link) cur.link += some;
            continue;
          }
          if (n.nodeType !== 1 || n.matches(never)) continue;
          if (n.localName === 'br') { end(); continue }
          if (!bare) {
            if (n.matches(aside)) continue;
            if ((n.localName === 'header' || n.role === 'banner') && !n.querySelector('h1') && !n.closest('main,article,section')) continue;
            const named = ((n.id || '') + ' ' + (n.getAttribute('class') || '')).replace(/([a-z])([A-Z])/g, '$1-$2');
            if (names.test(named) && n.textContent.length < total / 2) continue;
          }
          const s = getComputedStyle(n);
          if (s.display === 'none' || s.visibility === 'hidden' || !bare && s.position === 'fixed') continue;
          const word = words.includes(n.localName), flows = word || s.display.startsWith('inline') || s.display === 'contents', button = n.localName === 'button' || n.role === 'button';
          if (!flows || button) end(); else if (s.display !== 'inline') cur?.nodes.push(null);
          walk(n, { link: o.link || n.localName === 'a' ? 1 : 0, quiet: o.quiet || button || set?.has(n) && same[1] === 'quiet', card: o.card || set?.has(n) && same[1] === 'card', heading: o.heading || /^h[1-6]$/.test(n.localName) });
          if (!flows || button) end(); else if (s.display !== 'inline') cur?.nodes.push(null);
        }
      };
      walk(root, {});
      end();
      return out;
    };
    const path = el => {
      if (el === document.body || !el.parentElement) return 'body';
      if (el.id && !/\d{3,}/.test(el.id) && document.querySelectorAll('#' + CSS.escape(el.id)).length === 1) return '#' + CSS.escape(el.id);
      return path(el.parentElement) + ' > ' + CSS.escape(el.localName) + `:nth-of-type(${[...el.parentElement.children].filter(c => c.localName === el.localName).indexOf(el) + 1})`;
    };
    /// The page, or the chosen part: where it was, unless what it said has moved elsewhere word for word.
    const find = (part, said) => {
      if (!part) return document.body;
      let el = null;
      try { el = document.querySelector(part.path) } catch {}
      const says = e => read(e, true).map(l => l.text).join('\n');
      if (!said || said.length < 20 || el && says(el) === said) return el;
      return [...document.getElementsByTagName(part.tag)].slice(0, 3000).find(e => e !== el && Math.abs(e.textContent.length - said.length) < said.length && says(e) === said) ?? el;
    };
    const asks = () => !!document.querySelector('input[type=password], input[autocomplete^="cc-"]');
    """#

    /// Waits for a page that draws itself after loading: until its text stands still for half a second, six at most.
    @MainActor static func settled(_ view: WKWebView) async {
        var last = -1
        for _ in 0..<12 {
            let now = (try? await view.callAsyncJavaScript("return document.readyState === 'loading' ? -2 : document.body?.textContent.length ?? 0", contentWorld: .defaultClient)) as? Int ?? -1
            if now >= 0, now == last { return }
            last = now
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    /// nil when the part isn't there, and for a page that asks for a password or a card: nothing is kept of those. `keep`: the page remembers where each line is (PageChanges.js).
    @MainActor static func read(_ view: WKWebView, part: Part? = nil, said: String? = nil, keep: Bool = false) async -> String? {
        let lines = try? await view.callAsyncJavaScript(js + "if (asks()) return null; const root = find(part, said); if (!root) return null; const lines = read(root, !!part); if (keep) globalThis.__blueLines = lines; return lines.map(l => l.mark + l.text)",
                                                        arguments: ["part": part.map { ["path": $0.path, "tag": $0.tag] } ?? NSNull(), "said": said.map(plain) ?? NSNull(), "keep": keep], contentWorld: .defaultClient) as? [String]
        return lines?.joined(separator: "\n")
    }

    static func plain(_ kept: String) -> String { Line.all(kept).map(\.text).joined(separator: "\n") }
}

/// The difference between two readings of a page.
enum Compare {
    /// A visit offers only what is surely worth it; for a watched page the user asked, and of a chosen part every word counts.
    enum Care: String, Codable, Sendable { case visit, page, part }

    struct Change: Equatable, Sendable {
        /// The line it is in, or the one after the place something was taken from.
        var at: Int
        /// The new words in it, in UTF-16 as pages count.
        var marks: [Range<Int>]
        var was: String?, now: String?
        /// Where it is: a hash of the line before, which stood still.
        var place: UInt32

        /// "“$9 a month” → “$12 a month”", for a notification.
        var brief: String {
            func short(_ s: String, _ from: Int = 0) -> String {
                let u = Array(s.utf16), a = max(0, min(from, u.count) - 30), cut = String(decoding: u[a..<min(u.count, a + 90)], as: UTF16.self)
                return "“" + (a > 0 ? "…" : "") + cut + (a + 90 < u.count ? "…" : "") + "”"
            }
            guard let now else { return L("Gone: \(short(was ?? ""))") }
            guard let was, was.count < 60, now.count < 60 else { return short(now, marks.first?.lowerBound ?? 0) }
            return short(was) + " → " + short(now)
        }
    }

    struct Result: Sendable {
        var changes: [Change] = []
        /// Every place that differs, worth telling or not.
        var places: Set<UInt32> = []
        /// How much of the page is as it was, 0…1.
        var same = 1.0
    }

    static func run(_ old: String, _ new: String, _ care: Care, restless: Set<UInt32> = []) -> Result {
        guard old != new else { return Result() }
        let a = Reading(old, care), b = Reading(new, care)
        // Two different pages: nothing to line up, and it would take long.
        let common = b.keys.reduce(into: (a.counts, 0)) { if let n = $0.0[$1], n > 0 { $0.0[$1] = n - 1; $0.1 += 1 } }.1
        let share = Double(common) / Double(max(a.keys.count, b.keys.count, 1))
        guard care == .part || share > (care == .visit ? 0.5 : 0.25) else { return Result(places: [0], same: share) }

        var gone = Set<Int>(), came = Set<Int>()
        for d in b.keys.difference(from: a.keys) {
            switch d { case .remove(let i, _, _): gone.insert(i); case .insert(let i, _, _): came.insert(i) }
        }
        // The same line elsewhere has only moved.
        var elsewhere = Dictionary(grouping: came.sorted(), by: { b.keys[$0] })
        var moved = (Set<Int>(), Set<Int>())
        for i in gone.sorted() { if let j = elsewhere[a.keys[i]]?.first { elsewhere[a.keys[i]]!.removeFirst(); moved.0.insert(i); moved.1.insert(j) } }

        var r = Result(), i = 0, j = 0, before = "^", changed = 0.0, values = 0
        let cut = a.letters >= PageLines.letters || b.letters >= PageLines.letters
        while i < a.lines.count || j < b.lines.count {
            var was: [Int] = [], now: [Int] = []
            while i < a.lines.count, gone.contains(i) { if !moved.0.contains(i) { was.append(i) }; i += 1 }
            while j < b.lines.count, came.contains(j) { if !moved.1.contains(j) { now.append(j) }; j += 1 }
            let last = i == a.lines.count && j == b.lines.count
            if !(was.isEmpty && now.isEmpty), !(last && cut) { // behind the cut nobody knows
                let place = hash(before)
                r.places.insert(place)
                let quiet = was.contains { a.lines[$0].quiet } || now.contains { b.lines[$0].quiet }
                if !(care == .visit && quiet) { for (o, n) in pairs(was, now, a, b) {
                    var c = Change(at: n ?? min(j, max(0, b.lines.count - 1)), marks: [], was: o.map { a.lines[$0].text }, now: n.map { b.lines[$0].text }, place: place)
                    let like = o.flatMap { o in n.map { likeness(a.tokens[o], b.tokens[$0]) } } ?? 0
                    changed += (1 - like) * Double(max(c.was?.utf16.count ?? 0, c.now?.utf16.count ?? 0))
                    guard !restless.contains(place), let marks = worth(o, n, a, b, care) else { continue }
                    if let n, o != nil, marks.isEmpty { c.marks = [0..<b.lines[n].text.utf16.count] } else { c.marks = marks } // only words taken out
                    if (c.now ?? c.was ?? "").count < 24 { values += 1 }
                    r.changes.append(c)
                } }
            }
            if i < a.lines.count, j < b.lines.count { before = a.keys[i]; i += 1; j += 1 }
        }
        r.same = 1 - min(1, changed / Double(max(a.said, b.said, 1)))
        if care == .visit {
            // A listing, a page hardly said anything on, or too much at once: a feed, a table of rates, another version of the page.
            let whole = { (x: Reading) in x.said >= 200 && x.said * 10 >= x.letters * 4 }
            if !whole(a) || !whole(b) || r.same < 0.7 || r.changes.count > 12 || values > 8 { r.changes = [] }
        }
        return r
    }

    /// Which old line became which new one; nil: taken away, or added.
    private static func pairs(_ was: [Int], _ now: [Int], _ a: Reading, _ b: Reading) -> [(Int?, Int?)] {
        var out: [(Int?, Int?)] = [], from = 0
        for n in now {
            let best = was.indices.dropFirst(from).prefix(20).map { ($0, likeness(a.tokens[was[$0]], b.tokens[n])) }.max { $0.1 < $1.1 }
            var k = best.flatMap { $0.1 >= 0.5 ? $0.0 : nil }
            // "$9" and "$12" share nothing but their form; that is enough where as many lines came as went.
            if k == nil, from < was.count, was.count == now.count, let form = b.form(n) {
                let short = was.count == 1 && b.lines[n].text.count < 24 && a.lines[was[0]].text.count < 24 && a.form(was[0]) != nil
                if short || a.form(was[from]) == form { k = from }
            }
            if let k {
                out += was[from..<k].map { ($0, nil) } + [(was[k], n)]
                from = k + 1
            } else { out.append((nil, n)) }
        }
        return out + was[from...].map { ($0, nil) }
    }

    /// The new words, or nil when it isn't worth telling.
    private static func worth(_ o: Int?, _ n: Int?, _ a: Reading, _ b: Reading, _ care: Care) -> [Range<Int>]? {
        guard let o, let n else {
            let (line, tokens) = o.map { (a.lines[$0], a.tokens[$0]) } ?? (b.lines[n!], b.tokens[n!])
            let words = tokens.filter { $0.isWord }.count
            guard care == .visit ? words >= 6 && !line.card : words > 0 || tokens.contains(where: \.kept) || care == .part && !tokens.isEmpty else { return nil }
            return n == nil ? [] : [0..<line.text.utf16.count]
        }
        let x = a.tokens[o], y = b.tokens[n]
        var out: [Token] = [], new: [Range<Int>] = []
        for d in y.map(\.key).difference(from: x.map(\.key)) {
            switch d {
            case .remove(let i, _, _): out.append(x[i])
            case .insert(let i, _, _): out.append(y[i]); new.append(y[i].range)
            }
        }
        let telling = out.filter { $0.key != Reading.any }
        guard !telling.isEmpty, care != .visit || telling.contains(where: \.kept) || telling.contains { $0.key.count > 1 } && y.filter(\.isWord).count >= 5 else { return nil }
        // Words side by side are one mark.
        let text = Array(b.lines[n].text.utf16)
        return new.sorted { $0.lowerBound < $1.lowerBound }.reduce(into: []) { all, r in
            if let last = all.last, !text[last.upperBound..<r.lowerBound].contains(where: { UnicodeScalar($0).map { CharacterSet.alphanumerics.contains($0) } ?? true }) { all[all.count - 1] = last.lowerBound..<r.upperBound } else { all.append(r) }
        }
    }

    /// 0…1: words two lines share.
    private static func likeness(_ x: [Token], _ y: [Token]) -> Double {
        guard !x.isEmpty, !y.isEmpty else { return 0 }
        var left = Dictionary(x.map { ($0.key, 1) }, uniquingKeysWith: +), n = 0
        for t in y { if let c = left[t.key], c > 0 { left[t.key] = c - 1; n += 1 } }
        return Double(2 * n) / Double(x.count + y.count)
    }

    /// The same in every run, unlike Swift's own (FNV-1a).
    static func hash(_ s: String) -> UInt32 { s.utf8.reduce(2_166_136_261) { ($0 ^ UInt32($1)) &* 16_777_619 } }

    /// `kept`: a number that means something (a price, a term, a limit); others are written as `Reading.any`.
    struct Token: Sendable { var key: String, range: Range<Int>, isWord: Bool, kept: Bool }

    struct Reading: Sendable {
        static let any = "#"
        var lines: [Line], tokens: [[Token]] = [], keys: [String] = [], counts: [String: Int] = [:]
        /// All of it, and without what changes by itself.
        var letters = 0, said = 0

        init(_ kept: String, _ care: Care) {
            lines = Line.all(kept)
            let text = lines.map(\.text).joined(separator: "\n"), ns = text as NSString, whole = NSRange(location: 0, length: ns.length)
            func places(_ r: NSRegularExpression) -> IndexSet { r.matches(in: text, range: whole).reduce(into: IndexSet()) { $0.insert(integersIn: Range($1.range)!) } }
            var moving = places(Words.ago), telling = IndexSet()
            if care != .part {
                let dates = places(Words.dates), deadlines = places(Words.deadlines)
                moving.formUnion(dates.subtracting(deadlines))
                telling = places(Words.telling).union(deadlines)
            }
            var i = 0, start = 0
            tokens = Array(repeating: [], count: lines.count)
            for m in Words.words.matches(in: text, range: whole) {
                let r = Range(m.range)!
                while r.lowerBound >= start + lines[i].text.utf16.count { start += lines[i].text.utf16.count + 1; i += 1 }
                let word = ns.substring(with: m.range), number = word.first!.isNumber, moves = moving.contains(r.lowerBound), kept = number && !moves && (care == .part || telling.contains(r.lowerBound))
                let key = moves || number && !kept ? Self.any : number ? word.filter(\.isNumber) + (word.contains { ".,".contains($0) } ? "." : "") : word.lowercased()
                tokens[i].append(Token(key: key, range: r.lowerBound - start..<r.upperBound - start, isWord: !number && !moves && word.first!.isLetter, kept: kept))
            }
            keys = tokens.map { $0.map(\.key).joined(separator: " ") }
            for k in keys { counts[k, default: 0] += 1 }
            for l in lines { letters += l.text.utf16.count; if !l.quiet { said += l.text.utf16.count } }
        }

        /// A line without its numbers: "$ 9 / mo" and "$ 12 / mo" are of one form.
        func form(_ i: Int) -> String? { tokens[i].contains(where: \.kept) ? tokens[i].map { $0.kept ? "0" : $0.key }.joined(separator: " ") : nil }
    }

    /// Spaces are single here, and a line never runs into the next.
    enum Words {
        private static let unit = "(?:s|m|h|d|w|mo|y|secs?|seconds?|mins?|minutes?|hrs?|hours?|days?|weeks?|months?|years?|с|сек(?:унд[аыу]?)?|м|мин(?:ут[аыу]?)?|ч|час(?:а|ов)?|дн(?:я|ей)?|д|день|недел[яиюь]|мес(?:яц(?:а|ев)?)?|г|год(?:а)?|лет)\\.?"
        private static let month = "(?:jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|aug(?:ust)?|sept?(?:ember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?|янв(?:ар[ья])?|фев(?:рал[ья])?|марта?|апр(?:ел[ья])?|ма[йя]|июн[ья]|июл[ья]|авг(?:уста?)?|сен(?:тябр[ья])?|сент|окт(?:ябр[ья])?|ноя(?:бр[ья])?|дек(?:абр[ья])?)\\.?"
        private static let day = "(?:(?:mon|tues?|wed(?:nes)?|thu(?:rs)?|fri|sat(?:ur)?|sun)(?:day)?|понедельник|вторник|сред[ау]|четверг|пятниц[ау]|суббот[ау]|воскресенье|пн|вт|ср|чт|пт|сб|вс),? "
        private static let date = "(?:\(day))?(?:\(month) \\d{1,2}(?:st|nd|rd|th)?\\b(?:,? \\d{4})?|\\d{1,2}(?:st|nd|rd|th)?(?: of)? \(month)(?:,? \\d{4}(?: г(?:\\.|ода?))?)?|\(month) \\d{4}|\\d{4}-\\d{2}-\\d{2}(?:T[\\d:.]+Z?)?|\\d{1,2}[./]\\d{1,2}[./]\\d{2,4})"
        private static let n = "\\d+(?:[ .,'’]\\d{3})*(?:[.,]\\d+)?", money = "[$€£¥₽₸₴₺₹₩₪₾]"

        static let words = make("[\\p{L}\\p{M}]+(?:['’]\\p{L}+)?|\(n)|\(money)|%")
        /// "3 minutes ago", "5h", "2 days left", "yesterday".
        static let ago = make("(?<![\\p{L}\\d])(?:(?:\\d+|an?|one|two|few|несколько|(?:in|через|осталось|left:?) \\d+)\\+? \(unit)(?: (?:\\d+|and|и) ?\(unit))* (?:ago|назад|left|remaining|осталось)|(?:in|through|через|осталось|ends in|starts in) \\d+ \(unit)"
            + "|\\d+ ?(?:s|m|h|d|w|mo|y|ч|мин|м|дн?)|just now|yesterday|today|tomorrow|только что|вчера|сегодня|завтра|(?:минуту|час|день|неделю|месяц|год) назад)(?![\\p{L}\\d])")
        static let dates = make("(?<![\\p{L}\\d])(?:\(date)|\(date),? (?:at |в )?\\d{1,2}:\\d{2}|\\d{1,2}:\\d{2}(?::\\d{2})?(?: ?[ap]\\.?m\\.?)?)(?![\\p{L}\\d])")
        /// A date that is a condition, not a stamp.
        static let deadlines = make("(?<!\\p{L})(?:until|till|by|before|through|from|starting|expires?(?: on)?|deadline|valid|effective(?: date)?(?: as of)?|as of|до|по|с|со|не позднее|срок|действует|вступает в силу):? \(date)")
        /// Money, shares, sizes, terms, limits. Views, likes, versions and the like are none of these.
        static let telling = make("\(money) ?\(n)(?: ?[–—-] ?\(money)? ?\(n))?|\(n)(?: ?[–—-] ?\(n))? ?(?:\(money)|%|(?:usd|eur|gbp|rub|kzt|руб(?:\\.|л[а-я]+)?|р\\.|тенге|тг|тыс|млн|dollars?|euros?)(?!\\p{L}))"
            + "|\\d+\\+?(?: ?[–—-] ?\\d+)?[ -]?(?:[gmtk]b|[гмтк]б|days?|weeks?|months?|years?|hours?|дн(?:я|ей|ю)|день|недел[яиюь]|месяц(?:а|ев)?|мес|год(?:а)?|лет|час(?:а|ов)?)(?!\\p{L})"
            + "|(?<!\\p{L})(?:up to|at least|at most|no more than|minimum|maximum|max|limit(?:ed to)?|до|не более|не менее|минимум|максимум|лимит):? \(n)")

        private static func make(_ s: String) -> NSRegularExpression { try! NSRegularExpression(pattern: s, options: .caseInsensitive) }
    }
}
