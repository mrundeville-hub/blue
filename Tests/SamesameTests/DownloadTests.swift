import Foundation
@testable import Samesame
import Testing
import WebKit

/// "Save As" over a file: says where, as the panel does.
@MainActor private final class Over: NSObject, WKDownloadDelegate {
    let place: (WKDownload) -> URL
    init(_ place: @escaping (WKDownload) -> URL) { self.place = place }
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? { place(download) }
}

extension AgentReachTests {
    /// The file being replaced stays until the new one is all here, and for good when it never comes.
    @Test func replacedFileStaysUntilTheEnd() async throws {
        Agent.browser = b
        let p = Process(), out = Pipe()
        p.executableURL = URL(filePath: "/usr/bin/env")
        p.arguments = ["python3", "-I", URL(filePath: #filePath).deletingLastPathComponent().appending(path: "slow-server.py").path]
        p.standardOutput = out
        try p.run()
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), file = dir.appending(path: "big.bin"), old = Data("old".utf8)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { p.terminate(); try? FileManager.default.removeItem(at: dir); b.downloads = [] }
        let port = String(decoding: out.fileHandleForReading.availableData, as: UTF8.self).split(separator: "\n")[0]
        let t = Samesame.Tab(url: nil, lazy: true)
        b.add(t, select: false)
        func here() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: dir.path) }
        for step in ["cancelled", "finished", "gone meanwhile"] {
            if step != "gone meanwhile" { try old.write(to: file) }
            let over = Over { [b] in b.startDownload($0, file: file, from: t) }
            await t.webView.fetch(URLRequest(url: URL(string: "http://127.0.0.1:\(port)/file")!)) { $0.delegate = over }
            #expect(try await until(30) { b.downloads.first.map { $0.progress > 0.2 } ?? false })
            let item = try #require(b.downloads.first)
            #expect(item.name == "big.bin" && item.running && item.file != file)
            if step != "gone meanwhile" { #expect(try Data(contentsOf: file) == old) }
            if step == "cancelled" {
                b.remove(item)
                #expect(try await until { try here() == ["big.bin"] })
                #expect(try Data(contentsOf: file) == old)
                continue
            }
            if step == "gone meanwhile" { try FileManager.default.removeItem(at: file) }
            #expect(try await until(10) { item.done })
            #expect(item.file == file && item.name == "big.bin")
            #expect(try here() == ["big.bin"] && Data(contentsOf: file).count == 1 << 22)
            b.downloads = []
        }
    }

    /// However busy the app is, a download is followed from its first step.
    @Test func noDownloadIsLost() async throws {
        var asked = 0
        let over = Over { _ in asked += 1; return URL(filePath: "/dev/null/no") }, page = WKWebView()
        for _ in 0..<20 {
            for _ in 0..<20 { Task { @MainActor in usleep(300) } }
            await page.fetch(URLRequest(url: URL(string: "data:application/octet-stream,abc")!)) { $0.delegate = over }
        }
        #expect(try await until { asked == 20 })
    }

    /// Pause, go on where it stopped, also from what was written down; a server that can't do that gives it all again.
    @Test func downloadsGoOn() async throws {
        Agent.browser = b
        let p = Process(), out = Pipe(), lines = LineReader()
        p.executableURL = URL(filePath: "/usr/bin/env")
        p.arguments = ["python3", "-I", URL(filePath: #filePath).deletingLastPathComponent().appending(path: "slow-server.py").path]
        p.standardOutput = out
        try p.run()
        defer { p.terminate() }
        func said() -> [String] { lines.feed(out.fileHandleForReading.availableData) }
        let port = try #require(said().first)
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let before = UserDefaults.standard.string(forKey: Prefs.downloadsPath)
        UserDefaults.standard.set(dir.path, forKey: Prefs.downloadsPath)
        UserDefaults.standard.set(false, forKey: Prefs.askWhereToSave)
        defer { UserDefaults.standard.removeObject(forKey: Prefs.askWhereToSave); UserDefaults.standard.set(before, forKey: Prefs.downloadsPath); try? FileManager.default.removeItem(at: dir); b.downloads = [] }
        let whole = Data((0..<1 << 22).map { UInt8($0 * 7 % 251) })

        for path in ["file", "plain"] {
            b.downloads = []
            let t = Samesame.Tab(url: URL(string: "http://127.0.0.1:\(port)/\(path)"))
            b.add(t, select: false)
            func wait(_ what: @MainActor () -> Bool) async throws { for _ in 0..<200 where !what() { try await Task.sleep(for: .milliseconds(20)) } }
            try await wait { b.downloads.first.map { $0.progress > 0.2 } ?? false }
            let item = try #require(b.downloads.first)
            await b.pause(item)
            let at = item.progress
            #expect(item.paused && !item.running && at > 0.1 && at < 0.95 && (item.resume != nil) == (path == "file"))
            try await Task.sleep(for: .milliseconds(150))
            #expect(item.progress == at)
            b.close(t, remove: true) // the tab isn't needed any more
            await b.resume(item)
            try await wait { item.done || item.failed }
            let got = try Data(contentsOf: item.file)
            #expect(item.done && got == whole, "\(path)")
            #expect(said().last.map { $0.hasPrefix("/\(path) ") && ($0 == "/\(path) 0") == (path == "plain") } == true)
        }
    }
}
