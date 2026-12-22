import Foundation
@testable import Samesame
import Testing
import WebKit

extension AgentReachTests {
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
