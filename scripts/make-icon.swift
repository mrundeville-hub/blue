// Builds Resources/AppIcon.icns: International Klein Blue, #002FA7, and nothing else.
// The color fills Apple's icon shape (an 824pt body in a 1024 canvas) with the standard soft shadow.
// Run: swift scripts/make-icon.swift [preview.png]
import AppKit

let blue = NSColor(srgbRed: 0, green: 0x2F / 255, blue: 0xA7 / 255, alpha: 1)

/// The macOS icon outline: a superellipse-like rounded square.
func body(_ r: CGRect) -> CGPath { CGPath(roundedRect: r, cornerWidth: r.width * 0.2237, cornerHeight: r.width * 0.2237, transform: nil) }

func icon(_ size: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!.retagging(with: .sRGB)!
    let c = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
    c.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
    c.setShadow(offset: CGSize(width: 0, height: -10 * CGFloat(size) / 1024), blur: 22 * CGFloat(size) / 1024, color: CGColor(gray: 0, alpha: 0.3))
    c.addPath(body(CGRect(x: 100, y: 100, width: 824, height: 824)))
    c.setFillColor(blue.cgColor)
    c.fillPath()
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
