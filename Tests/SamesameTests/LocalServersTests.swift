import Foundation
import Testing
@testable import Samesame

@MainActor struct LocalServersTests {
    @Test func textThatMeansAServer() {
        for (text, ports) in ["lo": "", "Localhost": "", "localhost:": "", "localhost:51": "51", "http://localhost:3000": "3000", "127.0": "", "127.0.0.1:80": "80", "5173": "5173", "30": "30"] { #expect(LocalServer.ports(for: text) == ports, "\(text)") }
        for text in ["", "l", "log", "lorem", "7", "1", "517300", "3.14", "10 usd", "localhost:3000/a", "https://localhost", "github.com"] { #expect(LocalServer.ports(for: text) == nil, "\(text)") }
    }

    /// Real processes: one serves a folder, the other listens and is no web server.
    @Test func serversOnThisMac() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "servers-\(UUID())"), shop = dir.appending(path: "shop"), box = dir.appending(path: "box")
        for d in [shop, box] { try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
        var running: [Process] = []
        defer { running.forEach { $0.terminate() }; try? FileManager.default.removeItem(at: dir) }
        func start(_ arguments: [String], in folder: URL) throws -> Lines {
            let p = Process(), out = Pipe()
            p.executableURL = URL(filePath: "/usr/bin/python3")
            (p.arguments, p.currentDirectoryURL, p.standardOutput, p.standardError) = (["-u"] + arguments, folder, out, FileHandle.nullDevice)
            try p.run()
            running.append(p)
            return Lines(out.fileHandleForReading)
        }
        func until(_ ok: () async -> Bool) async throws { for _ in 0..<200 { if await ok() { return }; try await Task.sleep(for: .milliseconds(50)) }; Issue.record("not in ten seconds") }
        let web = try start(["-m", "http.server", "0", "--bind", "127.0.0.1"], in: shop)
        let mute = try start(["-c", "import socket\ns = socket.create_server(('127.0.0.1', 0)); print(s.getsockname()[1])\nwhile 1:\n  c, _ = s.accept(); print('asked', c.recv(99)); c.send(b'-ERR what?'); c.close()"], in: box)
        try await until { !web.all.isEmpty && !mute.all.isEmpty }
        let port = try #require(web.all[0].firstMatch(of: /port (\d+)/)?.1), other = mute.all[0]
        // Only by their own ports: the Mac's other servers are nobody's test.
        try await until { await LocalServer.find(String(port)) == [LocalServer(port: Int(port)!, place: "shop")] }
        #expect(LocalServer.listeners().contains { String($0.port) == other && $0.folder == "box" })
        for _ in 0..<2 { #expect(await LocalServer.find(other).isEmpty) }
        #expect(mute.all.count == 2) // asked once, for good
    }

    @Test func serversStandOverPages() {
        let shop = LocalServer(port: 5173, place: "shop"), api = LocalServer(port: 8000, place: "api")
        let open = Suggestion(url: api.url, title: "API", tab: Tab(url: api.url, lazy: true)), past = Suggestion(url: shop.url, title: "Shop"), page = Suggestion(url: URL(string: "http://localhost:5173/cart")!, title: "Cart")
        let list = CommandBar.with([shop, api], [open, past, page])
        #expect(list.map(\.title) == ["localhost:5173", "API", "Cart"])
        #expect(list[0].place == "shop" && Set(list.map(\.id)).count == 3)
    }
}
