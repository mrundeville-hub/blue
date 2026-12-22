import SwiftUI

// Settings → Appearance → Sidebar → Pattern: a picture made of letters behind the tabs. The letters are drawn once, into a mask;
// what moves is a small soft light behind them, and Core Animation moves it in the window server, so Blue itself does nothing.

/// The logo's face, a letter for each pixel: "#" white, "o" soft white, "-" pale. scripts/make-icon.swift draws the same one.
enum Face {
    static let rows = ["#...#", "#...#", ".....", "....#", "-oo#."]
    static let shades: [Character: Color] = ["#": .white, "o": Color(hex: "DDE6FB")!, "-": Color(hex: "A9BCEB")!]
}

enum ArtKind: String, CaseIterable {
    case none = "", waves, stars, hills, face, own

    var name: String {
        switch self {
        case .none: L("None")
        case .waves: L("Waves")
        case .stars: L("Stars")
        case .hills: L("Hills")
        case .face: L("Face")
        case .own: L("Your own")
        }
    }

    /// Blank to dense.
    private static let ramp = Array(" .·:-=+*#")
    private static func ink(_ v: Double) -> Character { ramp[min(max(Int(v * Double(ramp.count)), 0), ramp.count - 1)] }
    /// The same "random" number for a cell every time.
    private static func dice(_ x: Int, _ y: Int) -> Double {
        var h = UInt64(truncatingIfNeeded: x &* 73_856_093 ^ y &* 19_349_663) &* 0x9E37_79B9_7F4A_7C15
        h = (h ^ h >> 31) &* 0xBF58_476D_1CE4_E5B9
        return Double((h ^ h >> 29) % 10_000) / 10_000
    }

    /// The picture, `cols` × `rows` letters.
    func lines(_ cols: Int, _ rows: Int, own: String = "") -> [[Character]] {
        guard cols > 0, rows > 0 else { return [] }
        var out = Array(repeating: Array(repeating: Character(" "), count: cols), count: rows)
        func fill(_ letter: (Int, Int) -> Character) { for y in 0..<rows { for x in 0..<cols { out[y][x] = letter(x, y) } } }
        switch self {
        case .none: break
        case .waves:
            fill { x, y in
                let (a, b) = (Double(x), Double(y) * 2) // a letter is twice as tall as it is wide
                let v = sin(a * 0.16 + sin(b * 0.09) * 2.2) + sin(b * 0.13 - a * 0.05) + sin((a + b) * 0.07)
                return Self.ink(abs(v) < 0.25 ? 0 : (v + 3) / 6)
            }
        case .stars:
            fill { x, y in
                let d = Self.dice(x, y)
                return d < 0.006 ? "✦" : d < 0.014 ? "*" : d < 0.026 ? "+" : d < 0.075 ? "·" : " "
            }
        case .hills:
            for x in 0..<cols {
                let a = Double(x)
                // Far to near: each hill covers the ones behind it and is drawn denser.
                for (i, top) in [15 + 4 * sin(a * 0.17 + 1) + 1.5 * sin(a * 0.41), 10 + 3 * sin(a * 0.13 + 4) + sin(a * 0.5), 5 + 2.5 * sin(a * 0.21 + 2)].enumerated() {
                    let height = min(rows, max(0, Int(top)))
                    for h in 0..<height {
                        let depth = Double(height - h) / 7
                        out[rows - 1 - h][x] = h == height - 1 ? [":", "=", "#"][i] : Self.ink(max(0.12, 0.5 + Double(i) * 0.16 - depth * 0.3 - Self.dice(x, h + i * 99) * 0.14))
                    }
                }
            }
        case .face:
            fill { x, y in Self.dice(x, y) < 0.05 ? "·" : " " }
            let (w, h) = (min(4, cols / 6), 2), left = (cols - w * 5) / 2, top = rows - h * 5 - 6
            guard w > 0, top >= 0 else { break }
            for y in -1..<h * 5 + 1 { for x in -2..<w * 5 + 2 where out[top + y].indices.contains(left + x) { out[top + y][left + x] = " " } }
            for (r, row) in Face.rows.enumerated() { for (c, p) in row.enumerated() where p != "." {
                for y in 0..<h { for x in 0..<w { out[top + r * h + y][left + c * w + x] = p == "#" ? "#" : p == "o" ? "+" : ":" } }
            } }
        case .own:
            let art = own.split(separator: "\n", omittingEmptySubsequences: false).map(Array.init), wide = art.map(\.count).max() ?? 0
            for (i, line) in art.suffix(rows).enumerated() {
                let y = rows - min(rows, art.count) + i
                for (j, c) in line.enumerated() { let x = max(0, (cols - wide) / 2) + j; if x < cols { out[y][x] = c } }
            }
        }
        return out
    }

    /// The upper half of the face's eyes, in letters: it goes out for a moment, a blink.
    static func lids(_ cols: Int, _ rows: Int) -> [CGRect] {
        let w = min(4, cols / 6), top = rows - 16
        guard w > 0, top >= 0 else { return [] }
        return [0, 4].map { CGRect(x: (cols - w * 5) / 2 + $0 * w, y: top, width: w, height: 3) }
    }
}

/// Reduce Motion isn't asked: the pattern is there only if the user chose it, its letters stand still and only grow lighter,
/// and the switch for that is right under it.
struct SidebarArt: View {
    var scale = 1.0
    private var look = Look()
    @Environment(\.colorScheme) private var scheme

    init(scale: Double = 1) { self.scale = scale }

    var body: some View {
        if let kind = ArtKind(rawValue: look.art), kind != .none {
            Letters(kind: kind, own: kind == .own ? look.artOwn : "", light: look.artLight, moves: look.artMoves, dark: scheme == .dark, scale: scale)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    struct Letters: NSViewRepresentable, Equatable {
        let kind: ArtKind, own: String, light: Double, moves: Bool, dark: Bool, scale: Double
        func makeNSView(context: Context) -> ArtView { ArtView() }
        func updateNSView(_ v: ArtView, context: Context) { if v.art != self { v.art = self; v.needsLayout = true } }
    }
}

final class ArtView: NSView {
    var art: SidebarArt.Letters?
    let field = CALayer(), letters = CALayer(), glows = [CALayer(), CALayer()], lids = CALayer()
    private var drawn: (SidebarArt.Letters, CGSize, CGFloat)?
    private var watch: [NSObjectProtocol] = []

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        field.mask = letters
        for g in glows { field.addSublayer(g) }
        letters.addSublayer(lids)
        layer?.addSublayer(field)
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

    override func layout() {
        super.layout()
        let px = window?.backingScaleFactor ?? 2
        guard let art, bounds.width > 20, bounds.height > 20 else { return }
        if let drawn, drawn == (art, bounds.size, px) { return }
        drawn = (art, bounds.size, px)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let cell = CGSize(width: 6.6 * art.scale, height: 13 * art.scale)
        let cols = Int(bounds.width / cell.width), rows = Int(bounds.height / cell.height)
        for l in [field, letters] { l.frame = bounds }
        letters.contentsScale = px
        let lines = art.kind.lines(cols, rows, own: art.own)
        let blinks = art.kind == .face ? ArtKind.lids(cols, rows) : []
        let origin = CGPoint(x: (bounds.width - CGFloat(cols) * cell.width) / 2, y: bounds.height - CGFloat(rows) * cell.height)
        func isLid(_ x: Int, _ y: Int) -> Bool { blinks.contains { $0.contains(CGPoint(x: x, y: y)) } }
        letters.contents = draw(lines, cell, origin, px) { !isLid($0, $1) }
        lids.frame = bounds
        lids.contents = blinks.isEmpty ? nil : draw(lines, cell, origin, px, isLid)

        let ink = art.dark ? NSColor.white : NSColor(AgentMark.blue)
        let picture = art.kind == .face || art.kind == .own // must be read as a whole, not only where the light is
        field.backgroundColor = ink.withAlphaComponent(min(1, (art.dark ? 0.16 : 0.2) * art.light * (art.moves ? 1 : 1.8) * (picture ? 1.8 : 1))).cgColor
        let tile = Self.tile * art.scale
        for (i, g) in glows.enumerated() {
            g.isHidden = !art.moves
            let across = Int((bounds.width / tile).rounded(.up)) + 1, down = Int((bounds.height / tile).rounded(.up)) + 1
            g.contents = art.moves ? Self.glow(ink, across, down, seed: i) : nil
            g.anchorPoint = .zero
            g.bounds = CGRect(x: 0, y: 0, width: CGFloat(across) * tile, height: CGFloat(down) * tile)
            g.opacity = Float(min(1, (art.dark ? 0.75 : 0.85) * art.light))
        }
        CATransaction.commit()
        for l in glows + [lids] { l.removeAllAnimations() } // made for the old size
        run()
    }

    private static let tile: CGFloat = 340

    /// Moves only while someone can see it and is in Blue; otherwise the light stops where it is, to save the battery.
    private func run() {
        let on = NSApp?.isActive == true && window?.occlusionState.contains(.visible) == true && !ProcessInfo.processInfo.isLowPowerModeEnabled
        if on, art?.moves == true, glows[0].animationKeys() == nil { start() }
        guard on == (field.speed == 0) else { return }
        let now = field.convertTime(CACurrentMediaTime(), from: nil)
        if on {
            let stopped = field.timeOffset
            (field.speed, field.timeOffset, field.beginTime) = (1, 0, 0)
            field.beginTime = field.convertTime(CACurrentMediaTime(), from: nil) - stopped
        } else {
            (field.speed, field.timeOffset) = (0, now)
        }
    }

    func start() {
        for g in glows { g.removeAllAnimations() }
        lids.removeAllAnimations()
        guard let art, art.moves else { return }
        // Each frame costs the window server a blur behind the sidebar; a light this soft and slow needs few.
        let slow = CAFrameRateRange(minimum: 4, maximum: 8, preferred: 5), tile = Self.tile * art.scale
        // Two lights drift past each other, each by exactly one tile, so the loop has no seam.
        for (g, (from, to, time)) in zip(glows, [(CGPoint(x: -tile, y: 0), CGPoint(x: -tile, y: -tile), 26.0), (CGPoint(x: -tile, y: -tile), CGPoint(x: 0, y: -tile), 38)]) {
            let a = CABasicAnimation(keyPath: "position")
            (a.fromValue, a.toValue, a.duration, a.repeatCount) = (from, to, time, .infinity)
            a.preferredFrameRateRange = slow
            g.add(a, forKey: "drift")
        }
        guard art.kind == .face else { return }
        let b = CAKeyframeAnimation(keyPath: "opacity")
        (b.values, b.keyTimes, b.duration, b.repeatCount) = ([1, 1, 0, 0, 1, 1], [0, 0.955, 0.96, 0.975, 0.98, 1], 7, .infinity)
        b.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 24)
        lids.add(b, forKey: "blink")
    }

    /// The letters as a mask: one byte for each pixel. They fade towards the top, where the tabs are.
    private func draw(_ lines: [[Character]], _ cell: CGSize, _ origin: CGPoint, _ px: CGFloat, _ takes: (Int, Int) -> Bool) -> CGImage? {
        let size = bounds.size
        guard let c = CGContext(data: nil, width: Int(size.width * px), height: Int(size.height * px), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return nil }
        c.scaleBy(x: px, y: px)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        let font = NSFont.monospacedSystemFont(ofSize: cell.height * 0.83, weight: .medium)
        for (y, line) in lines.enumerated() {
            let down = Double(y) / Double(max(lines.count, 1)), shade = 0.2 + 0.8 * min(1, down * 1.25)
            let look: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor(white: 0, alpha: shade)]
            for (x, letter) in line.enumerated() where letter != " " && takes(x, y) {
                String(letter).draw(at: CGPoint(x: origin.x + CGFloat(x) * cell.width, y: size.height - origin.y - CGFloat(y + 1) * cell.height), withAttributes: look)
            }
        }
        return c.makeImage()
    }

    /// Soft patches of light, small (a pixel is about a letter wide) and the same on opposite edges.
    private static func glow(_ ink: NSColor, _ across: Int, _ down: Int, seed: Int) -> CGImage? {
        let n = 48, waves = seed == 0 ? [(1, 2, 0.0), (2, -1, 1.7), (3, 1, 4.1)] : [(2, 1, 2.6), (-1, 2, 0.4), (1, -3, 5.2)]
        guard let rgb = ink.usingColorSpace(.sRGB),
              let c = CGContext(data: nil, width: n * across, height: n * down, bitsPerComponent: 8, bytesPerRow: n * across * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let p = c.data?.bindMemory(to: UInt8.self, capacity: n * n * across * down * 4) else { return nil }
        for y in 0..<n * down { for x in 0..<n * across {
            let v = waves.map { sin(2 * .pi * (Double(x * $0.0 + y * $0.1) / Double(n)) + $0.2) }.reduce(0, +) / 3
            let t = min(1, max(0, (v - 0.1) / 0.6)), a = t * t * (3 - 2 * t), i = (y * n * across + x) * 4
            for (k, part) in [rgb.redComponent, rgb.greenComponent, rgb.blueComponent, 1].enumerated() { p[i + k] = UInt8(a * part * 255) }
        } }
        return c.makeImage()
    }
}
