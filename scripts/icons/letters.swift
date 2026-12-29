// The logo as shapes, into the current folder: word.svg, b.svg (heavier, alone) and b.png, its mask for mesh.py. Run by draw.py.
import AppKit
func glyph(_ f: String, _ l: Character, _ x: inout CGFloat) -> CGPath { let font = NSFont(name: f, size: 1000)!
  var ch = Array(String(l).utf16)[0], g = CGGlyph(), w = CGSize.zero; CTFontGetGlyphsForCharacters(font, &ch, &g, 1); CTFontGetAdvancesForGlyphs(font, .horizontal, &g, &w, 1)
  var t = CGAffineTransform(translationX: x, y: 0); x += w.width; return CTFontCreatePathForGlyph(font, g, &t)! }
func pixels(_ path: CGPath, _ cell: CGFloat) -> CGPath {
  let b = path.boundingBox, n = 8; var on = Set<[Int]>()
  for y in Int((b.minY / cell).rounded(.down))...Int(b.maxY / cell) { for x in Int((b.minX / cell).rounded(.down))...Int(b.maxX / cell) {
    let o = CGPoint(x: CGFloat(x) * cell, y: CGFloat(y) * cell)
    let c = (0..<n*n).filter { path.contains(CGPoint(x: o.x + (CGFloat($0 % n) + 0.5) * cell / CGFloat(n), y: o.y + (CGFloat($0 / n) + 0.5) * cell / CGFloat(n))) }.count
    if Double(c) / Double(n*n) >= 0.45 { on.insert([x, y]) } } }
  var out: CGPath = CGMutablePath()   // united, so the glass has one edge and no seams
  for p in on { out = out.union(CGPath(rect: CGRect(x: CGFloat(p[0]) * cell - 0.01, y: CGFloat(p[1]) * cell - 0.01, width: cell + 0.02, height: cell + 0.02), transform: nil)) }
  return out }
func d(_ p: CGPath) -> String { var s = ""; func f(_ q: CGPoint) -> String { String(format: "%.2f %.2f", q.x, q.y) }
  p.applyWithBlock { e in let q = e.pointee.points; switch e.pointee.type { case .moveToPoint: s += "M" + f(q[0]); case .addLineToPoint: s += "L" + f(q[0]); case .addQuadCurveToPoint: s += "Q" + f(q[0]) + " " + f(q[1])
    case .addCurveToPoint: s += "C" + f(q[0]) + " " + f(q[1]) + " " + f(q[2]); case .closeSubpath: s += "Z"; @unknown default: break } }; return s }
func save(_ name: String, _ paths: [CGPath], in box: CGRect, width: CGFloat? = nil, height: CGFloat? = nil) {
  let k = width.map { $0 / box.width } ?? height! / box.height
  var t = CGAffineTransform(translationX: 512, y: 512).scaledBy(x: k, y: -k).translatedBy(x: -box.midX, y: -box.midY)
  let body = paths.map { "<path d=\"\(d($0.copy(using: &t)!))\"/>" }.joined()
  try! "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"1024\" height=\"1024\" viewBox=\"0 0 1024 1024\"><g fill=\"#ffffff\">\(body)</g></svg>".write(toFile: name, atomically: true, encoding: .utf8) }
var x: CGFloat = 0; let g = "blue".map { glyph("HoeflerText-Italic", $0, &x) }
let word = [g[0], pixels(g[1], 18), pixels(g[2], 45), pixels(g[3], 90)]
let box = word.reduce(CGRect.null) { $0.union($1.boundingBox) }
save("word.svg", word, in: box, width: 819)
x = 0; let b = glyph("HoeflerText-BlackItalic", "b", &x); save("b.svg", [b], in: b.boundingBox, height: 640)
let edge = b.boundingBox, k: CGFloat = 2, pad: CGFloat = 60
let mask = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int((edge.width + 2 * pad) * k), pixelsHigh: Int((edge.height + 2 * pad) * k), bitsPerSample: 8, samplesPerPixel: 1,
                            hasAlpha: false, isPlanar: false, colorSpaceName: .deviceWhite, bytesPerRow: 0, bitsPerPixel: 0)!
let c = NSGraphicsContext(bitmapImageRep: mask)!.cgContext
c.scaleBy(x: k, y: k); c.translateBy(x: pad - edge.minX, y: pad - edge.minY); c.addPath(b); c.setFillColor(gray: 1, alpha: 1); c.fillPath()
try! mask.representation(using: .png, properties: [:])!.write(to: URL(filePath: "b.png"))
