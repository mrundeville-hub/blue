import SwiftUI
import WebKit

/// Capture (⇧⌘2): click a part of the page or drag an area, or take the visible part (↩) or the
/// whole page (F). The picture is copied at once; a card offers Edit (backdrop, shape, hidden secrets) and Save.
@Observable @MainActor
final class Capture {
    enum Phase { case picking, taking, card, editing }
    enum Backdrop: Equatable { case page, hue(Double), wallpaper, none }
    enum Shape: String, CaseIterable {
        case auto = "Auto", wide = "16:9", square = "1:1", tall = "4:5"
        var ratio: CGFloat? {
            switch self {
            case .auto: nil
            case .wide: 16 / 9
            case .square: 1
            case .tall: 4 / 5
            }
        }
    }

    /// What the page reports, in CSS pixels. `x`/`y` are in the viewport, `secrets` in the document.
    struct Pick: Decodable {
        let kind, name: String
        let x, y, w, h, vw, vh, sx, sy: CGFloat
        let secrets: [[CGFloat]]
    }

    let tab: Tab
    private let browser: Browser
    var phase = Phase.picking
    private(set) var kind = ""
    private(set) var secretCount = 0
    private(set) var result: CGImage?
    private(set) var pageColor: CGColor?
    var backdrop = Backdrop.page { didSet { render() } }
    var shape = Shape.auto { didSet { render() } }
    var hideSecrets = true { didSet { render() } }

    @ObservationIgnored private var shot: CGImage?
    @ObservationIgnored private var secrets: [CGRect] = [] // in the picture, 0…1
    @ObservationIgnored private var scale: CGFloat = 2
    @ObservationIgnored private var keys: Any?
    @ObservationIgnored private var dismissal: Task<Void, Never>?

    init(_ tab: Tab, _ browser: Browser) {
        self.tab = tab
        self.browser = browser
        // Key codes, not characters: F and S work on any keyboard layout, wherever the focus is.
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) == true } ? nil : event
        }
        tab.webView.evaluateJavaScript(Self.js + "('capture')", in: nil, in: .defaultClient) { _ in }
    }

    private func handle(_ e: NSEvent) -> Bool {
        guard e.window === tab.webView.window else { return false }
        let command = e.modifierFlags.contains(.command)
        switch (phase, e.keyCode) {
        case (_, 53): close()
        case (.picking, 36) where !command: finish("visible")
        case (.picking, 3) where !command: finish("page")
        case (.editing, 36) where !command: done()
        case (.card, 1) where command, (.editing, 1) where command: savePicture()
        default: return false
        }
        return true
    }

    /// The page takes its overlay down, waits for a clean frame and answers through `CaptureHandler`.
    func finish(_ kind: String) {
        guard phase == .picking else { return }
        tab.webView.evaluateJavaScript("window.__ssCapture && window.__ssCapture.finish('\(kind)')", in: nil, in: .defaultClient) { _ in }
    }

    func close() {
        if phase == .picking {
            tab.webView.evaluateJavaScript("window.__ssCapture && window.__ssCapture.stop()", in: nil, in: .defaultClient) { _ in }
        }
        if let keys { NSEvent.removeMonitor(keys) }
        keys = nil
        dismissal?.cancel()
        if browser.capture === self { browser.capture = nil }
    }

    func taken(_ p: Pick) async {
        guard phase == .picking, p.vw > 0 else { return }
        phase = .taking
        let view = tab.webView
        let zoom = view.bounds.width / p.vw // page zoom: CSS px → points
        let whole = p.kind == "page"
        var rect = whole ? .zero : CGRect(x: p.x, y: p.y, width: p.w, height: p.h) // viewport CSS px
        let fits = CGRect(x: 0, y: 0, width: p.vw, height: p.vh).insetBy(dx: -1, dy: -1).contains(rect)
        if !whole, fits {
            let c = WKSnapshotConfiguration()
            c.rect = rect.applying(.init(scaleX: zoom, y: zoom)).intersection(view.bounds)
            if let image = try? await view.takeSnapshot(configuration: c) {
                shot = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
                scale = shot.map { CGFloat($0.width) / c.rect.width } ?? 2
            }
        } else if let data = try? await view.pdf(), let page = CGPDFDocument(CGDataProvider(data: data as CFData)!)?.page(at: 1) {
            // Beyond the window: takeSnapshot draws only what's on screen, the PDF has the whole document.
            let box = page.getBoxRect(.mediaBox)
            let k = box.width / p.vw
            let part = whole ? CGRect(origin: .zero, size: box.size)
                : CGRect(x: (p.x + p.sx) * k, y: (p.y + p.sy) * k, width: p.w * k, height: p.h * k).intersection(CGRect(origin: .zero, size: box.size))
            shot = Self.raster(page, box, part)
            scale = shot.map { CGFloat($0.width) / part.width } ?? 2
            if whole { rect = CGRect(x: -p.sx, y: -p.sy, width: box.width / k, height: box.height / k) }
        }
        guard shot != nil else {
            browser.show(L("Couldn't capture this page"))
            return close()
        }
        secrets = p.secrets.filter { $0.count == 4 }.compactMap { s in
            let r = CGRect(x: s[0] - p.sx, y: s[1] - p.sy, width: s[2], height: s[3])
            guard r.intersects(rect) else { return nil }
            return CGRect(x: (r.minX - rect.minX) / rect.width, y: (r.minY - rect.minY) / rect.height,
                          width: r.width / rect.width, height: r.height / rect.height)
        }
        secretCount = secrets.count
        kind = p.name
        pageColor = shot.flatMap(Self.average)
        render()
        copy()
        phase = .card
        hold(false)
    }

    /// The card leaves by itself unless the pointer rests on it.
    func hold(_ over: Bool) {
        dismissal?.cancel()
        guard phase == .card, !over else { return }
        dismissal = Task {
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled, phase == .card { close() }
        }
    }

    func edit() { dismissal?.cancel(); phase = .editing }

    func done() { copy(); close(); browser.show(L("Copied")) }

    private func copy() {
        guard let png else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setData(png, forType: .png)
        if !tab.isPrivate { Recent.keep(id, name, png) }
    }

    private var png: Data? { result.flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) } }

    private let id = UUID(), at = Date.now
    private var name: String {
        "\(Browser.boostHost(tab.url) ?? "page") \(at.formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) at \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)", timeZone: .current, calendar: .current))).png"
    }

    func savePicture() {
        guard let png else { return }
        dismissal?.cancel()
        guard Prefs.asksWhereToSave, let window = tab.webView.window else { return write(png, to: Prefs.downloadsDir.appending(path: name)) }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.directoryURL = Prefs.downloadsDir
        panel.nameFieldStringValue = name
        panel.beginSheetModal(for: window) { [weak self] answer in
            MainActor.assumeIsolated {
                if answer == .OK, let url = panel.url { self?.write(png, to: url) } else { self?.hold(false) }
            }
        }
    }

    private func write(_ png: Data, to file: URL) {
        do {
            try png.write(to: file, options: .atomic)
            Recent.saved(id, file)
            close()
            browser.show(L("Saved \(file.lastPathComponent)"))
        } catch { browser.show(error.localizedDescription) }
    }

    // MARK: Picture

    private func render() {
        guard let shot else { return }
        var picture: CGImage?
        var color: CGColor?
        switch backdrop {
        case .page: color = pageColor
        case .hue(let h): color = NSColor(hue: h, saturation: 0.45, brightness: 0.85, alpha: 1).cgColor
        case .wallpaper: picture = Self.wallpaper
        case .none: break
        }
        result = Self.compose(shot, scale: scale, secrets: hideSecrets ? secrets : [], color: color, picture: picture, ratio: shape.ratio)
    }

    /// The shot on its backdrop: margins of a tenth of its short side (24pt at least), rounded corners;
    /// a shape only ever adds backdrop, never crops. `secrets` are painted over, not blurred (blur can be undone).
    nonisolated static func compose(_ shot: CGImage, scale: CGFloat, secrets: [CGRect], color: CGColor?, picture: CGImage?, ratio: CGFloat?) -> CGImage? {
        let w = CGFloat(shot.width), h = CGFloat(shot.height)
        let plain = color == nil && picture == nil
        let pad = plain ? 0 : max(24 * scale, min(w, h) * 0.1)
        var size = CGSize(width: w + pad * 2, height: h + pad * 2)
        if let ratio {
            if size.width / size.height < ratio { size.width = size.height * ratio } else { size.height = size.width / ratio }
        }
        size = CGSize(width: size.width.rounded(), height: size.height.rounded())
        guard let c = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        if let color { c.setFillColor(color); c.fill(CGRect(origin: .zero, size: size)) }
        if let picture {
            let k = max(size.width / CGFloat(picture.width), size.height / CGFloat(picture.height))
            let s = CGSize(width: CGFloat(picture.width) * k, height: CGFloat(picture.height) * k)
            c.draw(picture, in: CGRect(x: (size.width - s.width) / 2, y: (size.height - s.height) / 2, width: s.width, height: s.height))
        }
        let frame = CGRect(x: ((size.width - w) / 2).rounded(), y: ((size.height - h) / 2).rounded(), width: w, height: h)
        if !plain {
            c.addPath(CGPath(roundedRect: frame, cornerWidth: min(8 * scale, w / 2), cornerHeight: min(8 * scale, h / 2), transform: nil))
            c.clip()
        }
        c.draw(shot, in: frame)
        c.setFillColor(CGColor(gray: 0.5, alpha: 1))
        for s in secrets { // top-left origin → bottom-left
            c.fill(CGRect(x: frame.minX + s.minX * w, y: frame.maxY - s.maxY * h, width: s.width * w, height: s.height * h).insetBy(dx: -2 * scale, dy: -scale))
        }
        return c.makeImage()
    }

    /// `part` of a PDF page (top-left origin). 2x, less for very long pages so the bitmap stays within reason.
    nonisolated static func raster(_ page: CGPDFPage, _ box: CGRect, _ part: CGRect) -> CGImage? {
        guard part.width >= 1, part.height >= 1 else { return nil }
        let k = min(2, 30_000 / part.height, (120_000_000 / (part.width * part.height)).squareRoot())
        guard let c = CGContext(data: nil, width: Int(part.width * k), height: Int(part.height * k), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.setFillColor(.white)
        c.fill(CGRect(x: 0, y: 0, width: c.width, height: c.height))
        c.scaleBy(x: k, y: k)
        c.translateBy(x: -box.minX - part.minX, y: -box.minY - (box.height - part.maxY))
        c.drawPDFPage(page)
        return c.makeImage()
    }

    nonisolated static func average(_ image: CGImage) -> CGColor? {
        var px: [UInt8] = [0, 0, 0, 0]
        guard let c = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.interpolationQuality = .medium
        c.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return CGColor(srgbRed: CGFloat(px[0]) / 255, green: CGFloat(px[1]) / 255, blue: CGFloat(px[2]) / 255, alpha: 1)
    }

    static var wallpaper: CGImage? {
        NSScreen.main.flatMap { NSWorkspace.shared.desktopImageURL(for: $0) }.flatMap { NSImage(contentsOf: $0) }?
            .cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    // MARK: Page side

    /// `(mode)`: "capture" picks and reports; "measure" (Developer Mode) only shows sizes until Esc.
    static let js = #"""
    (mode => {
      if (window.__ssCapture) { const same = window.__ssCapture.mode === mode; window.__ssCapture.stop(); if (same && mode === 'measure') return; }
      const root = document.createElement('div'), box = document.createElement('div'), tag = document.createElement('div');
      root.style.cssText = 'all:initial;position:fixed;inset:0;z-index:2147483647;cursor:crosshair;overflow:hidden;background:' + (mode === 'capture' ? 'rgba(0,0,0,.2)' : 'transparent');
      box.style.cssText = 'position:absolute;display:none;box-sizing:border-box;outline:2px solid #3b82f6;border-radius:4px;pointer-events:none' + (mode === 'capture' ? ';box-shadow:0 0 0 200vmax rgba(0,0,0,.2)' : ';background:rgba(59,130,246,.12)');
      tag.style.cssText = 'position:absolute;display:none;background:#3b82f6;color:#fff;font:600 12px/20px -apple-system,system-ui;padding:0 8px;border-radius:5px;white-space:pre;pointer-events:none';
      root.append(box, tag);
      const names = { IMG: 'Image', PICTURE: 'Image', SVG: 'Image', CANVAS: 'Canvas', VIDEO: 'Video', IFRAME: 'Frame', A: 'Link', BUTTON: 'Button', INPUT: 'Field', TEXTAREA: 'Field',
        H1: 'Heading', H2: 'Heading', H3: 'Heading', H4: 'Heading', P: 'Paragraph', UL: 'List', OL: 'List', TABLE: 'Table', NAV: 'Navigation', PRE: 'Code' };
      let current = null, start = null, area = null;
      const at = (x, y) => {
        root.style.pointerEvents = 'none';
        let e = document.elementFromPoint(x, y);
        for (let i; e && e.shadowRoot && (i = e.shadowRoot.elementFromPoint(x, y)) && i !== e;) e = i;
        root.style.pointerEvents = 'auto';
        // Icons and stray words are too small to mean: take what holds them.
        for (; e && e.parentElement; e = e.parentElement) { const r = e.getBoundingClientRect(); if (r.width >= 24 && r.height >= 16) break; }
        return e;
      };
      const show = (r, name) => {
        root.style.background = 'transparent';
        Object.assign(box.style, { display: 'block', left: r.x + 'px', top: r.y + 'px', width: r.w + 'px', height: r.h + 'px' });
        tag.textContent = name + '  ' + Math.round(r.w) + ' × ' + Math.round(r.h);
        Object.assign(tag.style, { display: 'block', left: Math.max(2, Math.min(r.x, innerWidth - tag.offsetWidth - 2)) + 'px', top: Math.max(2, r.y - 24) + 'px' });
      };
      const move = e => {
        if (start && (area || Math.hypot(e.clientX - start.x, e.clientY - start.y) > 4)) {
          const x = Math.max(0, Math.min(start.x, e.clientX)), y = Math.max(0, Math.min(start.y, e.clientY));
          area = { x, y, w: Math.min(innerWidth, Math.max(start.x, e.clientX)) - x, h: Math.min(innerHeight, Math.max(start.y, e.clientY)) - y };
          return show(area, 'Area');
        }
        const el = at(e.clientX, e.clientY);
        if (!el) return;
        const r = el.getBoundingClientRect(), label = (el.getAttribute('aria-label') || '').trim();
        current = { x: r.x, y: r.y, w: r.width, h: r.height, name: label && label.length <= 40 ? label : names[el.tagName.toUpperCase()] || 'Block' };
        show(current, current.name);
      };
      const down = e => { e.preventDefault(); e.stopPropagation(); if (mode === 'capture' && e.button === 0) { start = { x: e.clientX, y: e.clientY }; root.setPointerCapture(e.pointerId); } };
      const up = e => {
        e.preventDefault(); e.stopPropagation();
        if (!start) return;
        const a = area; start = area = null;
        if (a) { if (a.w > 3 && a.h > 3) finish('area', a, 'Area'); return; }
        if (!current) move(e);
        if (current) finish('element', current, current.name);
      };
      const key = e => { if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); stop(); } };
      const stop = () => { root.remove(); removeEventListener('keydown', key, true); delete window.__ssCapture; };
      // Emails, API keys and card numbers, so the picture can cover them. Not inside iframes or shadow roots.
      const secrets = () => {
        const re = /[\w.+-]+@[\w-]+\.[\w.-]*\w|\b(?:sk|pk|rk)[-_][\w-]{16,}|\bgh[pousr]_\w{20,}|\bgithub_pat_\w{20,}|\bAKIA[0-9A-Z]{16}\b|\bAIza[\w-]{30,}|\bxox[abprs]-[\w-]{10,}|\beyJ[\w-]{10,}\.[\w-]{10,}\.[\w-]*|\b\d(?:[ -]?\d){12,18}\b/g;
        const luhn = s => { let n = 0; [...s.replace(/\D/g, '')].reverse().forEach((c, i) => { let d = +c; if (i % 2) { d *= 2; if (d > 9) d -= 9; } n += d; }); return n % 10 === 0; };
        const hit = m => !/^\d/.test(m) || m.includes('@') || luhn(m), out = [];
        const push = r => { if (r.width > 0 && r.height > 0) out.push([r.x + scrollX, r.y + scrollY, r.width, r.height]); };
        const walk = document.createTreeWalker(document.body || document.documentElement, NodeFilter.SHOW_TEXT), range = document.createRange();
        for (let n; (n = walk.nextNode()) && out.length < 500;) {
          if (n.data.length < 6) continue;
          for (const m of n.data.matchAll(re)) if (hit(m[0])) { range.setStart(n, m.index); range.setEnd(n, m.index + m[0].length); [...range.getClientRects()].forEach(push); }
        }
        for (const f of document.querySelectorAll('input:not([type=password]), textarea')) if ([...(f.value || '').matchAll(re)].some(m => hit(m[0]))) push(f.getBoundingClientRect());
        return out;
      };
      const finish = (kind, r, name) => {
        if (mode !== 'capture') return;
        stop();
        r = r || { x: 0, y: 0, w: innerWidth, h: innerHeight };
        name = name || (kind === 'page' ? \#(Boost.json(L("Whole page"))) : \#(Boost.json(L("Visible part"))));
        requestAnimationFrame(() => requestAnimationFrame(() => window.webkit.messageHandlers.ssCapture.postMessage(JSON.stringify(
          { kind, name, x: r.x, y: r.y, w: r.w, h: r.h, vw: innerWidth, vh: innerHeight, sx: scrollX, sy: scrollY, secrets: secrets() }))));
      };
      root.addEventListener('pointermove', move); root.addEventListener('pointerdown', down); root.addEventListener('pointerup', up);
      for (const t of ['click', 'mousedown', 'mouseup', 'contextmenu', 'dblclick']) root.addEventListener(t, e => { e.preventDefault(); e.stopPropagation(); });
      addEventListener('keydown', key, true);
      document.documentElement.append(root);
      window.__ssCapture = { mode, stop, finish };
    })
    """#

    /// Developer Mode's Measure: hover anything to see its size; again or Esc to stop.
    static func measure(_ tab: Tab) {
        tab.webView.evaluateJavaScript(js + "('measure')", in: nil, in: .defaultClient) { _ in }
    }
}

final class CaptureHandler: NSObject, WKScriptMessageHandler {
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let s = message.body as? String, let pick = try? JSONDecoder().decode(Capture.Pick.self, from: Data(s.utf8)),
              let view = message.webView, let capture = ([Agent.browser?.capture] + Little.all.map(\.browser.capture)).lazy.compactMap(\.self).first(where: { $0.tab.owns(view) }) else { return }
        Task { await capture.taken(pick) }
    }
}

extension Browser {
    /// ⇧⌘2 and the camera button; again = cancel.
    func startCapture(_ tab: Tab? = nil) {
        guard let tab = tab ?? selected, !tab.isInternal else { return }
        if let capture { return capture.close() }
        if little == nil { selectedID = tab.id }
        tab.loadIfNeeded()
        capture = Capture(tab, self)
    }
}

// MARK: UI over the page

/// A key in a small box, for hints in bars.
struct KeyCap: View {
    let key: String
    init(_ key: String) { self.key = key }
    var body: some View {
        Text(key).font(.system(size: 11, weight: .medium)).padding(.horizontal, 5).frame(minWidth: 20, minHeight: 20)
            .background(.primary.opacity(0.12), in: .rect(cornerRadius: 5)).opacity(0.75)
    }
}

private struct CaptureButton: View {
    let title: String
    var keys: [String] = []
    var filled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title).fixedSize()
                HStack(spacing: 2) { ForEach(keys, id: \.self) { KeyCap($0) } }
            }
            .padding(.leading, 10).padding(.trailing, keys.isEmpty ? 10 : 4).frame(height: 28)
            .background(.primary.opacity(filled ? 0.09 : 0), in: .rect(cornerRadius: 8)).contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

struct CaptureOverlay: View {
    @Bindable var capture: Capture
    @Environment(\.colorScheme) private var scheme

    private var panel: Color { scheme == .dark ? Color(white: 0.11) : Color(white: 0.98) }

    var body: some View {
        Group {
            switch capture.phase {
            case .picking: bar.padding(.bottom, 10).frame(maxHeight: .infinity, alignment: .bottom)
            case .taking: Color.clear.allowsHitTesting(false)
            case .card: card.padding(12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            case .editing: editor
            }
        }
        .font(.system(size: 13))
    }

    private var bar: some View {
        HStack(spacing: 4) {
            Text("Click a part or drag an area").opacity(0.8).lineLimit(1).padding(.horizontal, 10)
            CaptureButton(title: L("Visible"), keys: ["↩"]) { capture.finish("visible") }
            CaptureButton(title: L("Whole Page"), keys: ["F"]) { capture.finish("page") }
            CaptureButton(title: L("Cancel"), keys: ["esc"], filled: false) { capture.close() }
        }
        .padding(5)
        .background(.regularMaterial, in: .rect(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).stroke(.primary.opacity(0.1), lineWidth: 0.5) }
        .shadow(color: .black.opacity(0.25), radius: 10, y: 3)
    }

    private var size: String { capture.result.map { "\($0.width) × \($0.height)" } ?? "" }

    @ViewBuilder private var preview: some View {
        if let image = capture.result {
            Image(decorative: image, scale: 2).resizable().interpolation(.high).aspectRatio(contentMode: .fit).clipShape(.rect(cornerRadius: 8))
        }
    }

    private var card: some View {
        VStack(spacing: 12) {
            preview.frame(width: 336, height: capture.result.map { min(200, 336 * CGFloat($0.height) / CGFloat($0.width)) } ?? 0)
            HStack(spacing: 6) {
                Icon("clipboard", size: 15)
                Text("Copied")
                Text(size).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 8)
                CaptureButton(title: L("Edit")) { capture.edit() }
                CaptureButton(title: L("Save"), keys: ["⌘", "S"]) { capture.savePicture() }
            }
        }
        .padding(12).frame(width: 360)
        .background(panel, in: .rect(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).stroke(.primary.opacity(0.12), lineWidth: 0.5) }
        .shadow(color: .black.opacity(0.35), radius: 14, y: 5)
        .onHover { capture.hold($0) }
    }

    private var editor: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial).onTapGesture { capture.close() }
            VStack(spacing: 14) {
                HStack(spacing: 6) {
                    Text(capture.tab.url?.host() ?? "").fontWeight(.medium)
                    Text(capture.kind).foregroundStyle(.secondary)
                    Spacer()
                    Text(size).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                preview.frame(maxWidth: .infinity, maxHeight: .infinity)
                // One row when there's room, two when the page is narrow.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 20) { backdrops; Spacer(minLength: 0); shapes }
                    VStack(alignment: .leading, spacing: 10) { backdrops; shapes }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 8) {
                    Toggle("Hide emails, keys and card numbers", isOn: $capture.hideSecrets).toggleStyle(.checkbox)
                        .lineLimit(1).disabled(capture.secretCount == 0)
                    Text(capture.secretCount == 0 ? "none here" : "\(capture.secretCount)").foregroundStyle(.secondary).fixedSize()
                    Spacer(minLength: 4)
                    CaptureButton(title: L("Save"), keys: ["⌘", "S"]) { capture.savePicture() }
                    Button { capture.done() } label: {
                        HStack(spacing: 8) { Text("Done"); KeyCap("↩") }
                            .padding(.leading, 12).padding(.trailing, 4).frame(height: 28)
                            .foregroundStyle(scheme == .dark ? .black : .white)
                            .background(scheme == .dark ? .white : .black, in: .rect(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
            .frame(maxWidth: 720, maxHeight: 760)
            .background(panel, in: .rect(cornerRadius: 18))
            .overlay { RoundedRectangle(cornerRadius: 18).stroke(.primary.opacity(0.12), lineWidth: 0.5) }
            .shadow(color: .black.opacity(0.4), radius: 24, y: 8)
            .padding(24)
        }
    }

    private var backdrops: some View {
        HStack(spacing: 10) {
            Text("Backdrop")
            dot(.page, L("The page's colors")) { Circle().fill(Color(cgColor: pageColor)) }
            hue
            dot(.wallpaper, L("Your wallpaper")) {
                if let w = wallpaper { Image(decorative: w, scale: 2).resizable().aspectRatio(contentMode: .fill) } else { Icon("palette", size: 14) }
            }
            dot(.none, L("No backdrop")) { Icon("prohibit", size: 18).foregroundStyle(.secondary) }
        }
    }

    // Read once per editor: the slider redraws this many times a second.
    @State private var wallpaper = Capture.wallpaper
    private var pageColor: CGColor { capture.pageColor ?? .black }

    private func dot(_ b: Capture.Backdrop, _ help: String, @ViewBuilder _ content: () -> some View) -> some View {
        Button { capture.backdrop = b } label: {
            content().frame(width: 20, height: 20).clipShape(.circle)
                .padding(2).overlay { Circle().stroke(.primary, lineWidth: capture.backdrop == b ? 2 : 0) }
        }
        .buttonStyle(.plain).help(help)
    }

    private var hue: some View {
        let value: Double? = if case .hue(let h) = capture.backdrop { h } else { nil }
        return Capsule().fill(LinearGradient(colors: (0...6).map { Color(hue: Double($0) / 6, saturation: 0.45, brightness: 0.95) }, startPoint: .leading, endPoint: .trailing))
            .frame(width: 160, height: 10)
            .overlay(alignment: .leading) {
                if let value { Circle().fill(.white).frame(width: 16, height: 16).shadow(radius: 1).offset(x: value * 160 - 8) }
            }
            .frame(height: 20).contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).onChanged { capture.backdrop = .hue(min(1, max(0, $0.location.x / 160))) })
            .help("A backdrop in any color")
    }

    private var shapes: some View {
        HStack(spacing: 6) {
            Text("Shape").padding(.trailing, 4)
            ForEach(Capture.Shape.allCases, id: \.self) { s in
                Button { capture.shape = s } label: {
                    RoundedRectangle(cornerRadius: 2).stroke(style: StrokeStyle(lineWidth: 1.5, dash: s == .auto ? [2, 2] : []))
                        .frame(width: s == .wide ? 16 : s == .tall ? 10 : 12, height: s == .wide ? 9 : 12)
                        .frame(width: 26, height: 24)
                        .background(.primary.opacity(capture.shape == s ? 0.15 : 0), in: .rect(cornerRadius: 6)).contentShape(.rect)
                }
                .buttonStyle(.plain).help(named(s.rawValue)).accessibilityLabel(named(s.rawValue))
            }
        }
    }
}
