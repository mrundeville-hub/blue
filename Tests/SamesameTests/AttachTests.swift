import AppKit
import SwiftUI
import Testing
import WebKit
@testable import Samesame

@Test func filesAPageTakes() {
    for (accept, yes, no) in [
        (Accepts(), ["a.pdf", "b.png", "c"], []), (Accepts(types: ["image/*"]), ["b.PNG", "c.heic", "d.jpg"], ["a.pdf", "c", "m.mp4"]),
        (Accepts(types: ["application/pdf"], extensions: ["docx"]), ["a.pdf", "a.DOCX"], ["b.png"]), (Accepts(types: ["video/*", "audio/*"]), ["m.mp4", "s.mp3"], ["b.png"]), (Accepts(types: ["*/*"]), ["c", "a.zip"], []),
    ] as [(Accepts, [String], [String])] {
        for f in yes { #expect(accept.takes(f), "\(accept) \(f)") }
        for f in no { #expect(!accept.takes(f), "\(accept) \(f)") }
    }
}

@MainActor @Test func pasteIsOfferedByKindAlone() {
    let board = NSPasteboard(name: .init("blue.test.\(UUID())"))
    defer { board.releaseGlobally() }
    board.clearContents()
    board.setString("words", forType: .string)
    #expect(!Recent.canPaste(Accepts(), board))
    board.clearContents()
    board.declareTypes([.png], owner: nil) // promised, never given: it isn't read
    #expect(Recent.canPaste(Accepts(types: ["image/*"]), board) && !Recent.canPaste(Accepts(types: ["application/pdf"]), board))
    board.clearContents()
    board.declareTypes([.fileURL, .tiff], owner: nil) // a file copied in Finder brings its icon
    #expect(!Recent.canPaste(Accepts(), board))
}

@MainActor extension AgentReachTests {
    @Test func recentThingsAreOffered() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "attach-\(UUID())"), shots = dir.appending(path: "shots")
        try FileManager.default.createDirectory(at: shots, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir); NSOpenPanel.answer = nil }
        func file(_ name: String, in d: URL, age: Double, shot: Bool = false) throws -> URL {
            let f = d.appending(path: name)
            try Data("x".utf8).write(to: f)
            try FileManager.default.setAttributes([.creationDate: Date.now - age], ofItemAtPath: f.path)
            if shot { #expect(setxattr(f.path, "com.apple.metadata:kMDItemIsScreenCapture", "1", 1, 0, 0) == 0) }
            return f
        }
        func item(_ f: URL, isPrivate: Bool = false) -> DownloadItem { let d = DownloadItem(file: f, isPrivate: isPrivate); d.done = true; return d }
        b.downloads = [item(try file("report.pdf", in: dir, age: 60)), item(try file("old.pdf", in: dir, age: 90_000)), item(dir.appending(path: "gone.pdf")), item(try file("secret.pdf", in: dir, age: 5), isPrivate: true), DownloadItem(file: try file("half.pdf", in: dir, age: 5))]
        _ = try file("Screenshot.png", in: shots, age: 30, shot: true)
        _ = try file("photo.png", in: shots, age: 20)
        func names(_ a: Accepts) async -> [String] { await Recent.all(for: a, downloads: b.downloads, screenshots: shots).map(\.name).filter { !$0.hasPrefix("capture") } }
        #expect(await names(Accepts()) == ["Screenshot.png", "report.pdf"])
        #expect(await names(Accepts(types: ["image/*"])) == ["Screenshot.png"])
        // Blue's own capture, before and after it is saved.
        let id = UUID()
        Recent.keep(id, "capture.png", Data("png".utf8))
        let own = try #require(await Recent.all(for: Accepts(), downloads: [], screenshots: nil).first)
        #expect(try own.name == "capture.png" && Data(contentsOf: #require(own.url())) == Data("png".utf8))
        Recent.saved(id, try file("capture 2.png", in: dir, age: 1))
        #expect(await Recent.all(for: Accepts(), downloads: [], screenshots: nil).first?.png == nil)

        // A page asks; one click in the row and the page has the file.
        let t = try await load("<input type=file id=f accept='.pdf' style='position:absolute;left:0;top:0;width:200px;height:60px'><script>f.onchange = () => document.title = f.files[0].name</script>", "https://a.example/")
        let w = FrontWindow(t.webView)
        defer { w.close() }
        var rows = 0
        NSOpenPanel.answer = { panel in
            guard let row = (panel.accessoryView as? NSHostingView<AttachRow>)?.rootView else { return .cancel }
            rows += 1
            #expect(row.recent.map(\.name) == ["report.pdf"] && !row.multiple)
            row.done(row.recent.compactMap { $0.url() })
            return .cancel
        }
        press(t)
        #expect(try await until { t.title == "report.pdf" })
        #expect(rows == 1)
        // The same click in an agent's tab: the plain panel.
        var plain = 0
        t.agent = true
        NSOpenPanel.answer = { if $0.accessoryView == nil { plain += 1 }; return .cancel }
        press(t)
        #expect(try await until { plain == 1 })
    }
}
