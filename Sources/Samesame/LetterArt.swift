import AppKit
import CoreImage
import Vision

/// Turns a picture into letters. A letter is chosen by its shape, not only by how dark it is: each one is known by the ink in
/// 3 × 5 parts of its cell, and a part of the picture gets the letter whose parts are most like its own.
struct LetterArt {
    /// A picture's light (0…1) and where its subject is.
    struct Tones {
        var w: Int, h: Int, light: [Float], on: [Float]

        init?(_ image: CGImage) {
            (w, h) = (image.width, image.height)
            guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            let p = c.data!.bindMemory(to: UInt8.self, capacity: w * h * 4)
            on = (0..<w * h).map { Float(p[$0 * 4 + 3]) / 255 }
            light = (0..<w * h).map { i in p[i * 4 + 3] == 0 ? 0 : min(1, (0.3 * Float(p[i * 4]) + 0.59 * Float(p[i * 4 + 1]) + 0.11 * Float(p[i * 4 + 2])) / Float(p[i * 4 + 3])) }
        }
    }

    /// Blank to dense, though it is the shape that decides.
    static let letters = Array(" .'`,:;-~_=+*^\"!|/\\()<>?iltfjrcsvxzoaeunwmdbqpkhyg147LTYVJCUXZO0Q#MWNHKRB&8%@$")
    static let (px, py) = (3, 5)

    /// The ink in the parts of each letter's cell; the fullest part of all is 1.
    static func shapes(_ font: NSFont, _ cell: CGSize) -> [[Float]] {
        let k = 8, (w, h) = (px * k, py * k)
        var all = letters.map { l -> [Float] in
            let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
            c.scaleBy(x: CGFloat(w) / cell.width, y: CGFloat(h) / cell.height)
            put(l, font, .white, .zero, cell, c)
            let p = c.data!.bindMemory(to: UInt8.self, capacity: w * h)
            return (0..<px * py).map { i in
                var s = 0
                for y in 0..<k { for x in 0..<k { s += Int(p[(i / px * k + y) * w + i % px * k + x]) } }
                return Float(s) / Float(k * k * 255)
            }
        }
        let top = all.joined().max() ?? 1
        for i in all.indices { all[i] = all[i].map { min(1, $0 / (top * 0.8)) } }
        return all
    }

    /// Draws a letter in the middle of its cell; `at` is the cell's lower left corner.
    static func put(_ l: Character, _ font: NSFont, _ color: NSColor, _ at: CGPoint, _ cell: CGSize, _ c: CGContext) {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: String(l), attributes: [.font: font, .foregroundColor: color]))
        c.textPosition = CGPoint(x: at.x + (cell.width - CTLineGetTypographicBounds(line, nil, nil, nil)) / 2, y: at.y + (cell.height - font.capHeight) / 2)
        CTLineDraw(line, c)
    }

    let cols: Int, rows: Int
    var text: [Character], light: [Float]

    /// `dark`: light letters on a dark ground, so light is what gets drawn; otherwise the shadows are.
    init(_ t: Tones, cols: Int, cell: CGSize, shapes: [[Float]], dark: Bool) {
        let rows = max(1, Int((Double(cols) * cell.width * Double(t.h) / Double(t.w) / cell.height).rounded()))
        (self.cols, self.rows) = (cols, rows)
        text = []; light = []
        let (px, py) = (Self.px, Self.py)
        var want = [Float](repeating: 0, count: px * py)
        for r in 0..<rows { for c in 0..<cols {
            for i in want.indices {
                let x0 = (c * px + i % px) * t.w / (cols * px), x1 = max(x0 + 1, (c * px + i % px + 1) * t.w / (cols * px))
                let y0 = (r * py + i / px) * t.h / (rows * py), y1 = max(y0 + 1, (r * py + i / px + 1) * t.h / (rows * py))
                var s: Float = 0, n: Float = 0
                for y in y0..<min(y1, t.h) { for x in x0..<min(x1, t.w) { let k = y * t.w + x; s += (dark ? t.light[k] : 1 - t.light[k]) * t.on[k]; n += 1 } }
                want[i] = n > 0 ? s / n : 0
            }
            let mean = want.reduce(0, +) / Float(want.count), most = want.max()!
            // Differences inside a cell are drawn out, so that edges find letters of their shape.
            let aim = want.map { most > 0.02 ? pow($0 / most, 1.6) * pow(most, 1.15) * 0.95 : 0 }
            var best = 0, least = Float.infinity
            for (n, s) in shapes.enumerated() {
                var d: Float = 0
                for i in aim.indices { let e = s[i] - aim[i]; d += e * e }
                if d < least { (least, best) = (d, n) }
            }
            text.append(Self.letters[best]); light.append(mean)
        } }
    }
}

/// A picture made ready to become letters: only its subject if it has one, its lines drawn out, its light from full dark to full bright.
/// Resources/art was made in the same way, with the tones set by hand.
enum ArtPicture {
    static func prepare(_ file: URL, wide: Int = 240) -> Data? {
        guard var src = CIImage(contentsOf: file, options: [.applyOrientationProperty: true]), src.extent.width >= 16, src.extent.height >= 16 else { return nil }
        let ctx = CIContext(), most = max(src.extent.width, src.extent.height)
        if most > 1600 { src = src.applyingFilter("CILanczosScaleTransform", parameters: ["inputScale": 1600 / most]) }
        let whole = src.extent.integral, handler = VNImageRequestHandler(ciImage: src), find = VNGenerateForegroundInstanceMaskRequest()
        var crop = whole, mask = CIImage(color: .white).cropped(to: whole)
        try? handler.perform([find])
        if let found = find.results?.first, let m = try? found.generateScaledMaskForImage(forInstances: found.allInstances, from: handler) {
            mask = CIImage(cvPixelBuffer: m)
            if let box = bounds(m), box.width > 40, box.height > 40 { crop = box.insetBy(dx: -box.width * 0.03, dy: -box.height * 0.03).intersection(whole) }
        }
        let gray = src.applyingFilter("CIPhotoEffectMono").clampedToExtent()
            .applyingFilter("CIUnsharpMask", parameters: ["inputRadius": crop.width / 28, "inputIntensity": 0.9])
            .applyingFilter("CIUnsharpMask", parameters: ["inputRadius": crop.width / 160, "inputIntensity": 0.8])
        // Letters are few: a very tall picture is cut to what a sidebar can show.
        let scale = CGFloat(wide) / crop.width, h = max(1, min(wide * 4, Int(crop.height * scale)))
        func small(_ i: CIImage) -> [UInt8] {
            var b = [UInt8](repeating: 0, count: wide * h * 4)
            let t = i.cropped(to: crop).transformed(by: .init(translationX: -crop.minX, y: -crop.minY)).applyingFilter("CILanczosScaleTransform", parameters: ["inputScale": scale])
            ctx.render(t, toBitmap: &b, rowBytes: wide * 4, bounds: CGRect(x: 0, y: 0, width: wide, height: h), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
            return b
        }
        let (t, m) = (small(gray), small(mask))
        let sorted = (0..<wide * h).filter { m[$0 * 4] > 128 }.map { Double(t[$0 * 4]) / 255 }.sorted()
        guard let first = sorted.first, let last = sorted.last, last > first else { return nil }
        let lo = sorted[sorted.count * 2 / 100], hi = max(sorted[sorted.count * 98 / 100], lo + 0.01)
        func level(_ v: Double) -> Double { min(1, max(0, (v - lo) / (hi - lo))) }
        let mean = sorted.map(level).reduce(0, +) / Double(sorted.count), gamma = min(2.4, max(0.7, log(0.4) / log(min(0.95, max(0.05, mean)))))
        var out = [UInt8](repeating: 0, count: wide * h * 4)
        for i in 0..<wide * h {
            let v = UInt8(pow(level(Double(t[i * 4]) / 255), gamma) * Double(m[i * 4]))
            for k in 0..<3 { out[i * 4 + k] = v }
            out[i * 4 + 3] = m[i * 4]
        }
        let c = CGContext(data: &out, width: wide, height: h, bitsPerComponent: 8, bytesPerRow: wide * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        return c?.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }

    /// Where the mask is, in Core Image's coordinates (from below).
    private static func bounds(_ m: CVPixelBuffer) -> CGRect? {
        CVPixelBufferLockBaseAddress(m, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(m, .readOnly) }
        guard CVPixelBufferGetPixelFormatType(m) == kCVPixelFormatType_OneComponent32Float, let base = CVPixelBufferGetBaseAddress(m) else { return nil }
        let (w, h, row) = (CVPixelBufferGetWidth(m), CVPixelBufferGetHeight(m), CVPixelBufferGetBytesPerRow(m))
        var (x0, x1, y0, y1) = (w, -1, h, -1)
        for y in 0..<h {
            let p = (base + y * row).assumingMemoryBound(to: Float.self)
            for x in 0..<w where p[x] > 0.5 { (x0, x1, y0, y1) = (min(x0, x), max(x1, x), min(y0, y), max(y1, y)) }
        }
        return x1 < x0 ? nil : CGRect(x: x0, y: h - 1 - y1, width: x1 - x0 + 1, height: y1 - y0 + 1)
    }
}
