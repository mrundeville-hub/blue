import AppKit
import Testing
@testable import Samesame

@MainActor struct SidebarArtTests {
    @Test func patternsFillTheSidebar() {
        for k in ArtKind.allCases {
            for (cols, rows) in [(34, 60), (3, 2), (0, 0), (72, 9)] {
                let l = k.lines(cols, rows, own: "ab\n\ncd")
                #expect(l.count == (cols == 0 ? 0 : rows) && l.allSatisfy { $0.count == cols })
            }
            #expect(k.lines(34, 60) == k.lines(34, 60)) // the same picture every time
            #expect((k == .none || k == .own) == k.lines(34, 60).joined().allSatisfy { $0 == " " })
        }
        let own = ArtKind.own.lines(8, 4, own: "ab\n\ncdef").map { String($0) }
        #expect(own == ["        ", "  ab    ", "        ", "  cdef  "])
        #expect(ArtKind.own.lines(3, 2, own: "one\ntwo\nthree").map { String($0) } == ["two", "thr"]) // too big: cut, not broken
    }

    /// The icon and the app draw one face.
    @Test func oneFace() throws {
        let script = try String(contentsOf: URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../scripts/make-icon.swift"), encoding: .utf8)
        #expect(script.contains("let face = [\(Face.rows.map { "\"\($0)\"" }.joined(separator: ", "))]"))
        #expect(Face.rows.joined().allSatisfy { $0 == "." || Face.shades[$0] != nil })
    }

    @Test func lettersMoveOnlyWhenAsked() {
        let v = ArtView(frame: CGRect(x: 0, y: 0, width: 230, height: 600))
        v.art = .init(kind: .waves, own: "", light: 0.5, moves: true, dark: false, scale: 1)
        v.layout()
        #expect(v.letters.contents != nil)
        #expect(v.glows.allSatisfy { $0.animationKeys() == nil }) // no window, nothing to see
        v.start()
        #expect(v.glows.allSatisfy { $0.animationKeys() == ["drift"] })
        v.art = .init(kind: .waves, own: "", light: 0.5, moves: false, dark: false, scale: 1)
        v.layout()
        v.start()
        #expect(v.glows.allSatisfy { $0.animationKeys() == nil && $0.isHidden })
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
