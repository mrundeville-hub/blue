import AppKit
import PDFKit
import SwiftUI
import Testing
@testable import Samesame

private func png(_ side: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    return rep.representation(using: .png, properties: [:])!
}

@MainActor private func folder(_ work: (URL) async throws -> Void) async throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: "chatfiles-\(UUID())")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    try await work(dir)
}

@MainActor extension AgentReachTests {
    @Test func readsFilesForTheChat() async throws {
        try await folder { dir in
            func read(_ name: String, _ data: Data) throws -> ChatFile {
                let f = dir.appending(path: name)
                try data.write(to: f)
                return try ChatFile.read(f)
            }
            #expect(try read("a.csv", Data("город;сумма".utf8)).text == "город;сумма")
            #expect(try read("old.csv", "Привет, это обычный русский текст из старой программы".data(using: .windowsCP1251)!).text.hasPrefix("Привет"))
            #expect(try read("wide.txt", "Привет".data(using: .utf16)!).text == "Привет")
            #expect(try read("code.swift", Data("let a = 1".utf8)).text == "let a = 1")
            #expect(try read("drawing.svg", Data("<svg xmlns='http://www.w3.org/2000/svg'/>".utf8)).text.hasPrefix("<svg"))
            let words = NSAttributedString(string: "Договор аренды")
            let docx = try words.data(from: NSRange(location: 0, length: words.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML])
            #expect(try read("a.docx", docx).text.contains("Договор аренды"))

            let big = try read("photo.png", png(3000)), seen = try #require(NSBitmapImageRep(data: big.pictures[0]))
            #expect(big.text.isEmpty && big.pictures.count == 1 && seen.pixelsWide == ChatFile.side)
            #expect(try #require(seen.colorAt(x: 5, y: 5)?.usingColorSpace(.sRGB)).redComponent > 0.95) // nothing there is white, not black

            // A PDF's words, and the pages of a scan as pictures.
            let view = NSTextView(frame: CGRect(x: 0, y: 0, width: 300, height: 100))
            view.string = "Invoice 42"
            #expect(try read("bill.pdf", view.dataWithPDF(inside: view.bounds)).text.contains("Invoice 42"))
            let scan = PDFDocument()
            for i in 0..<7 { let page = try #require(NSImage(data: png(200))); scan.insert(try #require(PDFPage(image: page)), at: i) }
            let pages = try read("scan.pdf", scan.dataRepresentation() ?? Data())
            #expect(pages.pictures.count == 5 && pages.text.contains("5 of its 7"))

            let long = try read("long.txt", Data(String(repeating: "a", count: ChatFile.letters + 1).utf8))
            #expect(long.text.count < ChatFile.letters + 100 && long.text.contains("Only the beginning"))
            for (name, data) in ["a.zip": Data([0x50, 0x4B, 3, 4, 0, 0]), "broken.png": Data("x".utf8), "broken.pdf": Data("x".utf8), "empty.txt": Data()] { #expect(throws: ChatFile.Failure.self) { try read(name, data) } }
            #expect(throws: ChatFile.Failure.self) { try ChatFile.read(dir) }
        }
    }

    @Test func filesReachTheAgent() async throws {
        let note = ChatFile(name: "plan.txt", text: "Buy milk"), photo = ChatFile(name: "cat.png", pictures: [try #require(ChatFile.picture(png(10)))])
        func got(_ c: ChatSession, _ files: [ChatFile]) async throws -> (kinds: [String], text: String) {
            let answer = try #require(JSONSerialization.jsonObject(with: Data(try await said(c, "files", files).text.utf8)) as? [String: Any])
            c.items.removeAll { $0.role == .assistant } // the script repeats what it got
            return (answer["kinds"] as? [String] ?? [], answer["text"] as? String ?? "")
        }
        try await chat("fake-acp.py", as: "agent") { c in
            let first = try await got(c, [note, photo])
            #expect(first.kinds == ["text", "image/jpeg"] && first.text.contains("“plan.txt”") && first.text.contains("Buy milk") && first.text.contains("“cat.png”, as a picture"))
            #expect(try await !got(c, []).text.contains("Buy milk")) // the agent has it already
            // Its process rested meanwhile: the new one gets the files again.
            c.rest()
            let again = try await got(c, [])
            #expect(again.kinds == ["text", "image/jpeg"] && again.text.contains("Buy milk"))
            // On disk are only their names, and the agent is told so.
            let data = try JSONEncoder().encode(c.saved)
            #expect(!String(decoding: data, as: UTF8.self).contains("Buy milk"))
            c.open(try JSONDecoder().decode(ChatHistory.Chat.self, from: data))
            #expect(c.items[0].files?.map(\.name) == ["plan.txt", "cat.png"])
            let later = try await got(c, [])
            #expect(later.kinds == ["text"] && later.text.contains("“plan.txt” earlier") && !later.text.contains("Buy milk"))
            // A file alone is a message too.
            c.reset()
            c.send(" ", tab: nil, files: [note])
            #expect(c.running && c.title == "plan.txt" && ChatBlock.group(c.items).count == 1)
        }
        try await chat("fake-acp.py", as: "blind") { c in
            let refused = try await said(c, "files", [photo])
            #expect(refused.role == .error && refused.text.contains("can't see pictures"))
            c.rest() // the picture above is no reason to refuse what comes after it
            let after = try await got(c, [note])
            #expect(after.kinds == ["text"] && after.text.contains("Buy milk"))
        }
        try await chat("fake-pi.py", as: "pi") { c in
            #expect(try await said(c, "files", [photo]).text == #"[["image", "image/jpeg"]]"#)
            c.choose(AgentChoice(command: c.choice.command, model: "two/lab/big"))
            let refused = try await said(c, "files", [photo])
            #expect(refused.role == .error)
            #expect(try await said(c, "files", [note]).text == "[]")
        }
    }

    @Test func atNamesATab() {
        for (text, word) in ["@": "", "compare @git": "git", "a @one and @two": "two"] { #expect(ChatDraft.mention(text).map(String.init) == word) }
        for text in ["", "me@site.com", "@one and", "hello"] { #expect(ChatDraft.mention(text) == nil) }
        let urls = ["https://github.com/a", "https://news.example/", "https://bank.example/"], titles = ["A library", "News of the day", "My account"]
        let tabs = zip(urls, titles).map { Samesame.Tab(url: URL(string: $0), title: $1, lazy: true, isPrivate: $1 == "My account") }
        tabs.forEach { b.add($0, select: false) }
        let d = ChatDraft()
        func found(_ text: String) -> [String] { d.text = text; return d.matches(b).map(\.displayTitle) }
        #expect(found("@LIBR") == ["A library"] && found("@github") == ["A library"] && found("@account").isEmpty && found("@durov").isEmpty)
        #expect(Set(found("@")) == ["A library", "News of the day"])
        d.closed = true
        #expect(d.matches(b).isEmpty)
        d.text = "compare @lib"
        d.pick(tabs[0])
        #expect(d.text == "compare @A library " && d.matches(b).isEmpty)
        d.text += "with @"
        d.pick(tabs[1])
        #expect(d.text == "compare @A library with @News of the day " && d.attached(b).map(\.id) == [tabs[0].id, tabs[1].id])
        #expect(ChatSession.about(nil, d.attached(b)).components(separatedBy: "attached").count == 3)
    }

    @Test func pasteTakesFilesAndPictures() async throws {
        try await folder { dir in
            let board = NSPasteboard(name: .init("blue-test-\(UUID())")), d = ChatDraft(), file = dir.appending(path: "a.txt")
            ChatDraft.board = board
            defer { ChatDraft.board = .general; board.releaseGlobally() }
            @MainActor func read() async throws { for _ in 0..<100 where d.reading > 0 { try await Task.sleep(for: .milliseconds(20)) } }
            try Data("hi".utf8).write(to: file)
            board.clearContents(); board.setString("just text", forType: .string)
            #expect(!d.paste(b))
            board.setData(png(10), forType: .png) // a cell of a table: text first
            #expect(!d.paste(b))
            board.clearContents(); board.setData(png(10), forType: .png)
            #expect(d.paste(b) && !d.ready)
            try await read()
            board.clearContents(); board.writeObjects([file as NSURL])
            #expect(d.paste(b))
            try await read()
            #expect(d.files.map(\.text) == ["", "hi"] && d.files[0].pictures.count == 1 && d.ready)
            board.clearContents(); board.writeObjects([dir as NSURL])
            #expect(d.paste(b))
            try await read()
            #expect(d.files.count == 2 && b.toast?.contains(dir.lastPathComponent) == true)
            // Dragged in: a file from Finder and a picture from a page.
            d.files = []
            let picture = NSItemProvider()
            picture.registerDataRepresentation(for: .png) { done in done(png(10), nil); return nil }
            #expect(d.drop([NSItemProvider(object: file as NSURL), picture], b))
            for _ in 0..<100 where d.files.count < 2 { try await Task.sleep(for: .milliseconds(20)) }
            #expect(Set(d.files.map(\.name)) == ["a.txt", L("Picture") + ".jpg"])
        }
    }

    /// The keys as they come from the keyboard.
    @Test func theListTakesTheKeys() async throws {
        let tabs = ["One", "Two"].map { Samesame.Tab(url: URL(string: "https://\($0.lowercased()).example/"), title: $0, lazy: true) }
        tabs.forEach { b.add($0, select: false) }
        tabs[0].lastActive = .now
        tabs[1].lastActive = .now - 60
        let d = ChatDraft()
        var sent = 0, left = 0
        let w = KeyWindow(contentRect: CGRect(x: -4000, y: 0, width: 340, height: 200), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: Field(d: d) { sent += 1 }.onExitCommand { left += 1 }.environment(b))
        w.makeKeyAndOrderFront(nil)
        defer { w.orderOut(nil) }
        for _ in 0..<50 where !(w.firstResponder is NSTextView) { try await Task.sleep(for: .milliseconds(20)) }
        func press(_ code: UInt16, _ s: String) async throws {
            w.sendEvent(try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: code)))
            try await Task.sleep(for: .milliseconds(60))
        }
        try await press(19, "@")
        #expect(d.text == "@" && d.matches(b).map(\.title) == ["One", "Two"])
        try await press(125, "\u{F701}")
        #expect(d.marked == 1)
        try await press(36, "\r")
        #expect(d.text == "@Two " && d.tabs == [tabs[1].id] && sent == 0)
        try await press(19, "@") // goes on at the end of what was put in
        #expect(d.text == "@Two @")
        try await press(48, "\t")
        #expect(d.text == "@Two @One " && d.tabs.count == 2)
        try await press(19, "@")
        try await press(53, "\u{1B}")
        #expect(d.closed && d.matches(b).isEmpty)
        try await press(36, "\r")
        #expect(sent == 1)
        #expect(left == 0)
        try await press(53, "\u{1B}")
        #expect(left == 1) // without a list Esc is for whoever holds the field

        // ⌘V, on a Russian keyboard too.
        let board = NSPasteboard(name: .init("blue-test-\(UUID())"))
        ChatDraft.board = board
        defer { ChatDraft.board = .general; board.releaseGlobally() }
        board.clearContents(); board.setData(png(10), forType: .png)
        for letter in ["v", "м"] {
            NSApplication.shared.sendEvent(try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: letter, charactersIgnoringModifiers: letter, isARepeat: false, keyCode: 9)))
            for _ in 0..<50 where d.reading > 0 { try await Task.sleep(for: .milliseconds(20)) }
        }
        #expect(d.files.count == 2)
        let other = NSWindow(contentRect: CGRect(x: -4000, y: 0, width: 100, height: 100), styleMask: .borderless, backing: .buffered, defer: false)
        other.isReleasedWhenClosed = false
        NSApplication.shared.sendEvent(try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: other.windowNumber, context: nil, characters: "v", charactersIgnoringModifiers: "v", isARepeat: false, keyCode: 9)))
        #expect(d.reading == 0) // pasted in another window
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["REAL_AGENT"] != nil)) func aRealAgentSeesThem() async throws {
        let photo = try ChatFile.read(URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../docs/search.webp").standardizedFileURL)
        let c = ChatSession(.task, choice: AgentChoice(command: AgentChoice.commandCode))
        c.knowsUser = false
        c.send("Without tools, in one line: which word is typed in the search field on the picture, and what number is in the file?", tab: nil, files: [photo, ChatFile(name: "n.txt", text: "The number is 7319")])
        for _ in 0..<900 where c.running { try await Task.sleep(for: .milliseconds(100)) }
        print("REAL", c.items.map(\.text))
        c.reset()
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SNAP"] != nil)) func snapChatFiles() async throws {
        for (u, t) in [("https://github.com/a/b", "a/b: a small library"), ("https://news.ycombinator.com/", "Hacker News"), ("https://en.wikipedia.org/wiki/Hokusai", "Hokusai")] { b.add(Samesame.Tab(url: URL(string: u), title: t, lazy: true), select: false) }
        let photo = try ChatFile.read(URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../docs/window.webp").standardizedFileURL), plan = ChatFile(name: "План поездки.docx", text: "x")
        try await snap("files-empty", CGSize(width: 340, height: 420), dark: false, ChatView())
        let d = ChatDraft()
        d.text = "Сравни @"
        try await snap("files-list", CGSize(width: 340, height: 160), dark: false, Field(d: d).padding(12))
        b.chat.items = [.init(role: .user, text: "Что тут важно?", files: [photo, plan]), .init(role: .assistant, text: "Две вещи: сроки и цена."), .init(role: .user, text: "", files: [plan])]
        try await snap("files-chat", CGSize(width: 340, height: 420), dark: true, ChatView())
    }
}

private struct Field: View {
    let d: ChatDraft
    var send = {}
    @FocusState private var f: Bool
    var body: some View { ChatField(draft: d, prompt: "Ask about this page, or give a task…", axis: .vertical, focused: $f) { send() }.onAppear { f = true } }
}

private final class KeyWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}
