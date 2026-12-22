import SwiftUI

// Settings → Appearance → Pattern in the sidebar: a picture made of letters behind the tabs. The picture is drawn once. What lives in
// it is small patches of letters that grow white and fade again: a few layers whose slow animations the window server plays by
// itself. Blue does nothing meanwhile, and only those letters are painted again.

/// The logo's face, a letter for each pixel: "#" white, "o" soft white, "-" pale. scripts/make-icon.swift draws the same one.
enum Face {
    static let rows = ["#...#", "#...#", ".....", "....#", "-oo#."]
    static let shades: [Character: Color] = ["#": .white, "o": Color(hex: "DDE6FB")!, "-": Color(hex: "A9BCEB")!]
}

enum ArtKind: String, CaseIterable {
    // The names in quotes are the patterns of 0.2.23, which these took over from.
    case none = "", statue, wave = "waves", flower, lily, moon = "stars", fuji = "hills", face, picture, own

    var name: String {
        switch self {
        case .none: L("None")
        case .statue: L("Statue")
        case .wave: L("Wave")
        case .flower: L("Flower")
        case .lily: L("Lily")
        case .moon: L("Moon")
        case .fuji: L("Mount Fuji")
        case .face: L("Face")
        case .picture: L("Your picture")
        case .own: L("Your own letters")
        }
    }

    /// Prints: their ink is what is drawn, on a light sidebar as on a dark one.
    var isInk: Bool { self == .wave || self == .fuji || self == .lily || self == .face }
    /// Fills the sidebar from edge to edge.
    var bleeds: Bool { self == .wave || self == .fuji }

    @MainActor static var folder = Bundle.main.resourceURL?.appending(path: "art")
    static let file = Browser.dir.appending(path: "art.png")

    @MainActor var image: CGImage? {
        switch self {
        case .none, .own: return nil
        case .face:
            let n = 14, (w, h) = (n * 7, n * 5 + 2) // a letter-wide edge on both sides
            guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            for (r, row) in Face.rows.enumerated() { for (x, p) in row.enumerated() where p != "." {
                // Uneven light, the same every time: otherwise each pixel is one letter over and over.
                for k in 0..<n * n / 4 {
                    let uneven = Double((k * 37 + r * 11 + x * 5) % 16) / 16
                    c.setFillColor(CGColor(gray: (p == "#" ? 0.95 : p == "o" ? 0.65 : 0.42) * (0.45 + 0.55 * uneven), alpha: 1))
                    c.fill(CGRect(x: (x + 1) * n + k % (n / 2) * 2, y: h - 1 - (r + 1) * n + k / (n / 2) * 2, width: 2, height: 2))
                }
            } }
            return c.makeImage()
        default:
            guard let url = self == .picture ? Self.file : Self.folder?.appending(path: "\(self).heic"), let s = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            return CGImageSourceCreateImageAtIndex(s, 0, nil)
        }
    }
}

/// Reduce Motion isn't asked: the pattern is there only if the user chose it, its letters stay where they are and only grow lighter,
/// and the switch for that is right under it.
struct SidebarArt: View {
    var scale = 1.0
    /// How far down the tabs reach: there the picture is faint, so that their names can be read.
    var under: CGFloat = 0
    private var look = Look()
    @Environment(\.colorScheme) private var scheme

    init(scale: Double = 1, under: CGFloat = 0) { (self.scale, self.under) = (scale, under) }

    var body: some View {
        if let kind = ArtKind(rawValue: look.art), kind != .none {
            Letters(kind: kind, own: kind == .own ? look.artOwn : kind == .picture ? look.artPicture : "", light: look.artLight, moves: look.artMoves, dark: scheme == .dark, scale: scale, under: under)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    /// `own`: the pasted letters, or which of the user's pictures it is.
    struct Letters: NSViewRepresentable, Equatable {
        let kind: ArtKind, own: String, light: Double, moves: Bool, dark: Bool, scale: Double
        var under: CGFloat = 0
        func makeNSView(context: Context) -> ArtView { ArtView() }
        func updateNSView(_ v: ArtView, context: Context) {
            v.under = under
            var a = self
            a.under = 0 // needs no new drawing
            if v.art != a { v.art = a; v.needsLayout = true }
        }
    }
}

final class ArtView: NSView {
    var art: SidebarArt.Letters?
    var under: CGFloat = 0 { didSet { if under != oldValue { veil(); stop(); run() } } }
    let picture = CALayer(), lids = CALayer(), veiled = CAGradientLayer()
    /// Each run is a small patch of letters that light up one after another, in three goes.
    private(set) var runs: [[CALayer]] = []
    private var drawn: (SidebarArt.Letters, CGSize, CGFloat)?
    private var watch: [NSObjectProtocol] = []

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        picture.mask = veiled
        layer?.addSublayer(picture)
        layer?.addSublayer(lids)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidMoveToWindow() {
        watch.forEach(NotificationCenter.default.removeObserver)
        watch = []
        guard let window else { return }
        for (name, object) in [(NSWindow.didChangeOcclusionStateNotification, window as Any?), (.NSProcessInfoPowerStateDidChange, nil),
                               (NSApplication.didBecomeActiveNotification, nil), (NSApplication.didResignActiveNotification, nil)] {
            watch.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.run() } })
        }
        drawn = nil // a layer outside a window loses its animations
        needsLayout = true
    }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); needsLayout = true }

    /// The letters, how light each one is, and the size of one.
    private struct Sheet { var cols = 0, rows = 0, text: [Character] = [], light: [Float] = [], font = NSFont.systemFont(ofSize: 1), cell = CGSize.zero }

    private func sheet(_ art: SidebarArt.Letters) -> Sheet? {
        func font(_ size: CGFloat) -> NSFont { .monospacedSystemFont(ofSize: size, weight: .medium) }
        if art.kind == .own {
            let lines = art.own.split(separator: "\n", omittingEmptySubsequences: false).map(Array.init), cols = lines.map(\.count).max() ?? 0
            guard cols > 0 else { return nil }
            let size = min(11 * art.scale, (bounds.width - 16 * art.scale) / CGFloat(cols) / 0.602) // it fits, however wide it is
            return Sheet(cols: cols, rows: lines.count, text: lines.flatMap { $0 + Array(repeating: " ", count: cols - $0.count) },
                         light: Array(repeating: 0.75, count: cols * lines.count), font: font(size), cell: CGSize(width: size * 0.602, height: size * 1.2))
        }
        guard let image = art.kind.image, let tones = LetterArt.Tones(image) else { return nil }
        let size = 5.4 * art.scale, cell = CGSize(width: size * 0.602, height: size * 1.08), f = font(size)
        let a = LetterArt(tones, cols: Int(bounds.width / cell.width) + (art.kind.bleeds ? 1 : 0), cell: cell, shapes: LetterArt.shapes(f, cell), dark: art.dark || art.kind.isInk)
        return Sheet(cols: a.cols, rows: a.rows, text: a.text, light: a.light, font: f, cell: cell)
    }

    override func layout() {
        super.layout()
        let px = window?.backingScaleFactor ?? 2
        guard let art, bounds.width > 20, bounds.height > 20 else { return }
        if let drawn, drawn == (art, bounds.size, px) { return }
        drawn = (art, bounds.size, px)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { veil(); CATransaction.commit(); run() }
        runs.joined().forEach { $0.removeFromSuperlayer() }
        runs = []
        for l in [picture, lids] { l.contents = nil; l.removeAllAnimations() }
        guard let s = sheet(art) else { return }

        let (w, h) = (s.cell.width, s.cell.height)
        let left = (bounds.width - CGFloat(s.cols) * w) / 2, bottom = art.kind.bleeds ? 0 : 44 * art.scale // over the buttons
        let ink = art.dark ? NSColor.white : NSColor(AgentMark.blue)
        func at(_ i: Int) -> CGPoint { CGPoint(x: left + CGFloat(i % s.cols) * w, y: bottom + CGFloat(s.rows - 1 - i / s.cols) * h) }
        /// A print has no upper edge, and is fainter behind the buttons.
        func shade(_ i: Int) -> CGFloat {
            art.kind.bleeds ? min(1, (CGFloat(i / s.cols) + 1) / (CGFloat(s.rows) * 0.25)) * min(1, 0.1 + at(i).y / art.scale / 70) : 1
        }
        let shown = s.text.indices.filter { s.text[$0] != " " && at($0).y < bounds.height }
        func isLid(_ i: Int) -> Bool { art.kind == .face && i / s.cols < s.rows / 5 }
        picture.frame = CGRect(x: 0, y: 0, width: bounds.width, height: min(bounds.height, bottom + CGFloat(s.rows) * h).rounded(.up))
        lids.frame = picture.frame
        func draw(_ frame: CGRect, _ letters: [Int], _ color: (Int) -> NSColor) -> CGImage? {
            guard let c = CGContext(data: nil, width: Int(frame.width * px), height: Int(frame.height * px), bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            c.scaleBy(x: px, y: px)
            for i in letters { LetterArt.put(s.text[i], s.font, color(i), CGPoint(x: at(i).x - frame.minX, y: at(i).y - frame.minY), s.cell, c) }
            return c.makeImage()
        }
        let strength = 0.3 + 0.7 * art.light
        func tone(_ i: Int) -> NSColor { ink.withAlphaComponent((0.12 + 0.68 * CGFloat(s.light[i])) * strength * shade(i)) }
        picture.contents = draw(picture.frame, shown.filter { !isLid($0) }, tone)
        if art.kind == .face { lids.contents = draw(lids.frame, shown.filter(isLid), tone) }

        guard art.moves else { return }
        let bright = Set(shown.filter { !isLid($0) && shade($0) > 0.5 })
        guard !bright.isEmpty else { return }
        for _ in 0..<min(40, max(4, bright.count / 70)) {
            guard let middle = bright.randomElement() else { break }
            let (x0, y0, size) = (middle % s.cols, middle / s.cols, Double.random(in: 2...4.5))
            /// The letters around the middle, fainter towards the edge, dealt out at random to three layers that light up in turn.
            var parts: [[Int: Double]] = [[:], [:], [:]]
            for dy in -4...4 { for dx in -7...7 {
                let far = (pow(Double(dx) * 0.6, 2) + pow(Double(dy), 2)) / (size * size), i = (y0 + dy) * s.cols + x0 + dx
                if far < 1, (0..<s.cols).contains(x0 + dx), bright.contains(i) { parts[.random(in: 0...2)][i] = 1 - far * 0.7 }
            } }
            runs.append(parts.filter { !$0.isEmpty }.map { part in
                let l = CALayer(), box = part.keys.map { CGRect(origin: at($0), size: s.cell) }.reduce(CGRect.null) { $0.union($1) }.insetBy(dx: -1, dy: -1)
                // On whole pixels, so that the white letters lie exactly over their own.
                let (x, y) = ((box.minX * px).rounded(.down) / px, (box.minY * px).rounded(.down) / px)
                l.frame = CGRect(x: x, y: y, width: ((box.maxX - x) * px).rounded(.up) / px, height: ((box.maxY - y) * px).rounded(.up) / px)
                l.contents = draw(l.frame, Array(part.keys)) { ink.withAlphaComponent(part[$0] ?? 1) }
                l.opacity = 0
                layer?.addSublayer(l)
                return l
            })
        }
    }

    private static let faint = 0.3

    private func veil() {
        veiled.frame = picture.bounds
        let h = max(picture.bounds.height, 1), end = bounds.height - under // from below, as the layers count
        veiled.colors = [CGColor(gray: 0, alpha: 1), CGColor(gray: 0, alpha: 1), CGColor(gray: 0, alpha: Self.faint), CGColor(gray: 0, alpha: Self.faint)]
        veiled.locations = [0, max(0, min(1, (end - 50) / h)), max(0, min(1, end / h)), 1].map { NSNumber(value: Double($0)) }
        (veiled.startPoint, veiled.endPoint) = (CGPoint(x: 0.5, y: 0), CGPoint(x: 0.5, y: 1))
    }

    /// Lives only while someone can see it and is in Blue, and not in Low Power Mode.
    private func run() {
        guard NSApp?.isActive == true, window?.occlusionState.contains(.visible) == true, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return stop() }
        if runs.first?.first?.animationKeys() == nil { start() }
    }

    func stop() { (runs.joined() + [lids]).forEach { $0.removeAllAnimations() } }

    func start() {
        guard let art, art.moves else { return }
        let now = CACurrentMediaTime()
        for run in runs {
            let time = Double.random(in: 7...14), first = now + .random(in: 0..<time)
            for (i, l) in run.enumerated() {
                let a = CAKeyframeAnimation(keyPath: "opacity")
                let most = (0.8 + 0.2 * art.light) * (l.frame.midY > bounds.height - under ? Self.faint * 1.4 : 1)
                (a.values, a.keyTimes) = ([0, most, 0, 0], [0, 1.1 / time, 3.4 / time, 1].map { NSNumber(value: $0) })
                a.timingFunctions = [.easeOut, .easeInEaseOut, .linear].map { CAMediaTimingFunction(name: $0) }
                (a.duration, a.repeatCount, a.beginTime) = (time, .infinity, first + Double(i) * 0.45)
                a.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 15, preferred: 10)
                l.add(a, forKey: "light")
            }
        }
        guard art.kind == .face else { return }
        let b = CAKeyframeAnimation(keyPath: "opacity")
        (b.values, b.keyTimes, b.duration, b.repeatCount) = ([1, 1, 0, 0, 1, 1], [0, 0.955, 0.96, 0.975, 0.98, 1], 7, .infinity)
        b.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 24, preferred: 15)
        lids.add(b, forKey: "blink")
    }
}
