// Builds Resources/AppIcon.icns: a face of ten pixels, white on International Klein Blue, #002FA7.
// The eyes are wide open; the light runs along the mouth and up into the smile. The app has the same face (Face in SidebarArt.swift).
// The color fills Apple's icon shape (an 824pt body in a 1024 canvas) with the standard soft shadow.
// Run: swift scripts/make-icon.swift [preview.png]
import AppKit

func rgb(_ hex: Int) -> CGColor { CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1) }
let blue = rgb(0x002FA7)
let face = ["#...#", "#...#", ".....", "....#", "-oo#."]
let shades: [Character: CGColor] = ["#": rgb(0xFFFFFF), "o": rgb(0xDDE6FB), "-": rgb(0xA9BCEB)]

/// The macOS icon outline: a superellipse-like rounded square.
func body(_ r: CGRect) -> CGPath { CGPath(roundedRect: r, cornerWidth: r.width * 0.2237, cornerHeight: r.width * 0.2237, transform: nil) }

func icon(_ size: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!.retagging(with: .sRGB)!
    let c = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
    c.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
    c.setShadow(offset: CGSize(width: 0, height: -10 * CGFloat(size) / 1024), blur: 22 * CGFloat(size) / 1024, color: CGColor(gray: 0, alpha: 0.3))
    c.addPath(body(CGRect(x: 100, y: 100, width: 824, height: 824)))
    c.setFillColor(blue)
    c.fillPath()
    // The pixels stand on the screen's own, so they are sharp at every size.
    c.setShadow(offset: .zero, blur: 0, color: nil)
    c.scaleBy(x: 1024 / CGFloat(size), y: 1024 / CGFloat(size))
    let p = max(1, (CGFloat(size) * 0.805 * 0.6 / 5).rounded()), left = ((CGFloat(size) - p * 5) / 2).rounded(.down), top = CGFloat(size) - left
    for (y, row) in face.enumerated() { for (x, letter) in row.enumerated() {
        guard let shade = shades[letter] else { continue }
        c.setFillColor(shade)
        c.fill(CGRect(x: left + CGFloat(x) * p, y: top - CGFloat(y + 1) * p, width: p, height: p))
    } }
    return rep
}

func png(_ size: Int) -> Data { icon(size).representation(using: .png, properties: [:])! }

if let preview = CommandLine.arguments.dropFirst().first { try! png(512).write(to: URL(filePath: preview)) }
let set = FileManager.default.temporaryDirectory.appending(path: "AppIcon-\(UUID()).iconset")
try! FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for s in [16, 32, 128, 256, 512] {
    try! png(s).write(to: set.appending(path: "icon_\(s)x\(s).png"))
    try! png(s * 2).write(to: set.appending(path: "icon_\(s)x\(s)@2x.png"))
}
let p = try! Process.run(URL(filePath: "/usr/bin/iconutil"), arguments: ["-c", "icns", set.path, "-o", "Resources/AppIcon.icns"])
p.waitUntilExit()
exit(p.terminationStatus)
