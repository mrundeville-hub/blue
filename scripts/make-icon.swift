// Builds Resources/AppIcon.icns: the name, white on International Klein Blue, #002FA7, in an italic that falls apart into pixels:
// "b" is smooth, "l" is made of fine pixels, "u" of larger ones, "e" of the largest. Where four letters can't be read there is only the "b".
// The color fills Apple's icon shape (an 824pt body in a 1024 canvas) with the standard soft shadow.
// Run: swift scripts/make-icon.swift [preview.png]
import AppKit

func rgb(_ hex: Int) -> CGColor { CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1) }
let blue = rgb(0x002FA7)
let white = rgb(0xFFFFFF)

/// "b" and "l" in thousandths of an em, a little heavier than the typeface has them.
let letters: [CGPath] = {
    let font = NSFont(name: "TimesNewRomanPS-ItalicMT", size: 1000)!
    var x: CGFloat = 0
    return "bl".map { letter in
        var char = Array(String(letter).utf16)[0], glyph = CGGlyph(), wide = CGSize.zero
        CTFontGetGlyphsForCharacters(font, &char, &glyph, 1)
        CTFontGetAdvancesForGlyphs(font, .horizontal, &glyph, &wide, 1)
        var place = CGAffineTransform(translationX: x, y: 0)
        x += wide.width
        let p = CTFontCreatePathForGlyph(font, glyph, &place)!, heavy = CGMutablePath()
        heavy.addPath(p)
        heavy.addPath(p.copy(strokingWithWidth: 22, lineCap: .round, lineJoin: .round, miterLimit: 1))
        return heavy
    }
}()

/// The path in squares: those it covers almost half of.
func pixels(_ path: CGPath, _ cell: CGFloat) -> CGPath {
    let b = path.boundingBox, out = CGMutablePath(), n = 8
    for y in Int((b.minY / cell).rounded(.down))...Int(b.maxY / cell) { for x in 0...Int(b.width / cell) + 1 {
        let o = CGPoint(x: b.minX + CGFloat(x) * cell, y: CGFloat(y) * cell)
        let inside = (0..<n * n).filter { path.contains(CGPoint(x: o.x + (CGFloat($0 % n) + 0.5) * cell / CGFloat(n), y: o.y + (CGFloat($0 / n) + 0.5) * cell / CGFloat(n))) }.count
        if Double(inside) / Double(n * n) >= 0.45 { out.addRect(CGRect(x: o.x, y: o.y, width: cell, height: cell)) }
    } }
    return out
}

/// So few pixels have to be placed by hand.
func drawn(_ rows: [String], _ cell: CGFloat, after left: CGFloat) -> CGPath {
    let p = CGMutablePath()
    for (y, row) in rows.enumerated() { for (x, dot) in row.enumerated() where dot == "#" {
        p.addRect(CGRect(x: left + CGFloat(x) * cell, y: CGFloat(rows.count - 1 - y) * cell, width: cell, height: cell))
    } }
    return p
}

let word: CGPath = {
    let all = CGMutablePath()
    all.addPath(letters[0])
    all.addPath(pixels(letters[1], 28))
    all.addPath(drawn([".##..##", ".##..##", ".#...#.", "##..##.", "##..##.", "##.#.##", ".##..#."], 62, after: all.boundingBox.maxX + 34))
    all.addPath(drawn(["..##", ".#.#", "###.", "#...", ".##."], 90, after: all.boundingBox.maxX + 52))
    return all
}()

/// The macOS icon outline: a superellipse-like rounded square.
func body(_ r: CGRect) -> CGPath { CGPath(roundedRect: r, cornerWidth: r.width * 0.2237, cornerHeight: r.width * 0.2237, transform: nil) }

func icon(_ size: Int, small: Bool) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!.retagging(with: .sRGB)!
    let c = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
    c.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
    c.setShadow(offset: CGSize(width: 0, height: -10 * CGFloat(size) / 1024), blur: 22 * CGFloat(size) / 1024, color: CGColor(gray: 0, alpha: 0.3))
    c.addPath(body(CGRect(x: 100, y: 100, width: 824, height: 824)))
    c.setFillColor(blue)
    c.fillPath()
    c.setShadow(offset: .zero, blur: 0, color: nil)
    let name = small ? letters[0] : word, b = name.boundingBox, k = small ? 560 / b.height : 668 / b.width
    c.translateBy(x: 512 - b.midX * k, y: 512 - b.midY * k)
    c.scaleBy(x: k, y: k)
    c.addPath(name)
    c.setFillColor(white)
    c.fillPath()
    return rep
}

func png(_ size: Int, small: Bool = false) -> Data { icon(size, small: small).representation(using: .png, properties: [:])! }

if let preview = CommandLine.arguments.dropFirst().first { try! png(512).write(to: URL(filePath: preview)) }
let set = FileManager.default.temporaryDirectory.appending(path: "AppIcon-\(UUID()).iconset")
try! FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for s in [16, 32, 128, 256, 512] {
    try! png(s, small: s == 16).write(to: set.appending(path: "icon_\(s)x\(s).png"))
    try! png(s * 2, small: s == 16).write(to: set.appending(path: "icon_\(s)x\(s)@2x.png"))
}
let p = try! Process.run(URL(filePath: "/usr/bin/iconutil"), arguments: ["-c", "icns", set.path, "-o", "Resources/AppIcon.icns"])
p.waitUntilExit()
exit(p.terminationStatus)
