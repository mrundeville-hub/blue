import AppKit
import Testing
@testable import Samesame

@MainActor struct SidebarArtTests {
    private func view(_ kind: ArtKind, own: String = "", moves: Bool = true, dark: Bool = true, _ size: CGSize = CGSize(width: 230, height: 700)) -> ArtView {
        ArtKind.folder = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Resources/art").standardizedFileURL
        let v = ArtView(frame: CGRect(origin: .zero, size: size))
        v.art = .init(kind: kind, own: own, light: 0.5, moves: moves, dark: dark, scale: 1)
        v.layout()
        return v
    }

    @Test func everyPatternIsDrawn() async {
        for k in ArtKind.allCases where k != .none && k != .picture {
            let v = view(k, own: "ab\n\ncd", dark: k != .statue, CGSize(width: 120, height: 500))
            #expect(v.picture.contents != nil && !v.runs.isEmpty, "\(k)")
            #expect(v.runs.joined().allSatisfy { v.bounds.insetBy(dx: -4, dy: -4).contains($0.frame) }, "\(k)")
            _ = view(k, own: "ab", CGSize(width: 21, height: 21)) // too small: cut, not broken
            await Task.yield() // other tests watch the clock
        }
        #expect(view(.own).picture.contents == nil)
        #expect(["waves", "stars", "hills"].allSatisfy { ArtKind(rawValue: $0) != nil }) // chosen in 0.2.23
    }

    /// A letter is chosen by its shape: where the ink is matters, not only how much of it.
    @Test func lettersFollowTheShape() throws {
        let cell = CGSize(width: 12, height: 21), shapes = LetterArt.shapes(.monospacedSystemFont(ofSize: 20, weight: .medium), cell)
        func letter(_ draw: (CGContext) -> Void) throws -> Character {
            let c = try #require(CGContext(data: nil, width: 60, height: 105, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            c.setFillColor(CGColor(gray: 0, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 60, height: 105))
            c.setFillColor(CGColor(gray: 1, alpha: 1)); c.setStrokeColor(CGColor(gray: 1, alpha: 1)); c.setLineWidth(12)
            draw(c)
            let image = try #require(c.makeImage()), t = try #require(LetterArt.Tones(image))
            return LetterArt(t, cols: 1, cell: cell, shapes: shapes, dark: true).text[0]
        }
        #expect(try letter { _ in } == " ")
        #expect(try "/\u{29f8}".contains(letter { $0.strokeLineSegments(between: [CGPoint(x: 5, y: 10), CGPoint(x: 55, y: 95)]) }))
        #expect(try letter { $0.strokeLineSegments(between: [CGPoint(x: 5, y: 95), CGPoint(x: 55, y: 10)]) } == "\\")
        #expect(try "@$B&%8#WM".contains(letter { $0.fill(CGRect(x: 0, y: 0, width: 60, height: 105)) }))
    }

    @Test func anyPictureCanBeMadeReady() throws {
        let from = FileManager.default.temporaryDirectory.appending(path: "art-\(UUID()).png")
        defer { try? FileManager.default.removeItem(at: from) }
        let c = try #require(CGContext(data: nil, width: 900, height: 300, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        for x in 0..<9 { c.setFillColor(CGColor(gray: 0.4 + 0.02 * CGFloat(x), alpha: 1)); c.fill(CGRect(x: x * 100, y: 0, width: 100, height: 300)) }
        let image = try #require(c.makeImage()), png = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        try png.write(to: from)
        let data = try #require(ArtPicture.prepare(from)), ready = try #require(NSBitmapImageRep(data: data)?.cgImage), t = try #require(LetterArt.Tones(ready))
        #expect(t.w == 240)
        let seen = zip(t.light, t.on).filter { $0.1 > 0.5 }.map(\.0)
        #expect(seen.max()! > 0.9 && seen.min()! < 0.1) // a flat picture gets its full range
        try Data("not a picture".utf8).write(to: from)
        #expect(ArtPicture.prepare(from) == nil)
    }

    /// The icon and the app draw one face.
    @Test func oneFace() throws {
        let script = try String(contentsOf: URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../scripts/make-icon.swift"), encoding: .utf8)
        #expect(script.contains("let face = [\(Face.rows.map { "\"\($0)\"" }.joined(separator: ", "))]"))
        #expect(Face.rows.joined().allSatisfy { $0 == "." || Face.shades[$0] != nil })
    }

    @Test func lettersMoveOnlyWhenAsked() {
        let v = view(.statue, CGSize(width: 120, height: 700))
        #expect(v.runs.joined().allSatisfy { $0.animationKeys() == nil && $0.opacity == 0 }) // no window, nothing to see
        v.start()
        #expect(v.runs.joined().allSatisfy { $0.animationKeys() == ["light"] })
        v.stop()
        #expect(v.runs.joined().allSatisfy { $0.animationKeys() == nil })
        #expect(view(.statue, moves: false).runs.isEmpty)
        // Under the tabs both the picture and its lights are faint.
        v.under = 700
        v.start()
        func most(_ l: CALayer) -> Double { (l.animation(forKey: "light") as? CAKeyframeAnimation)?.values?.compactMap { $0 as? Double }.max() ?? 0 }
        #expect(v.runs.joined().allSatisfy { most($0) < 0.45 } && v.veiled.locations?[2] == 0)
        v.stop()
        v.under = 100
        v.start()
        #expect(v.runs.joined().allSatisfy { most($0) > 0.7 } && v.veiled.locations?[1] == 1)
    }

    @Test func glassFromClearToMatte() {
        // As it was before there was a choice.
        #expect(Paint().matte == 1 && Paint().liquid == 0 && Paint().cover == 1 && Paint().plain == 0)
        let blue = Paint(color: "002FA7", glass: true)
        #expect(blue.matte == 1 && abs(blue.cover - 0.55) < 0.001)
        // Without glass a color hides the desktop whatever the sliders say.
        let solid = Paint(color: "002FA7", clear: 1, frost: 0.2)
        #expect(solid.cover == 1 && solid.matte == 0 && solid.liquid == 0)
        // Bare, liquid, matte.
        #expect(Paint(frost: 0).liquid == 0 && Paint(frost: 0).matte == 0 && Paint(frost: 0).plain > 0.4)
        #expect(Paint(frost: 0.5).liquid == 1 && Paint(frost: 0.5).matte == 0)
        #expect(Paint(clear: 1).liquid == 1 && Paint(clear: 1).matte < 1) // thin milk keeps the blur under it
        #expect(Paint(clear: 0).plain == 1)
        #expect(Paint(color: "002FA7", glass: true, clear: 1).cover > 0)
    }
}
