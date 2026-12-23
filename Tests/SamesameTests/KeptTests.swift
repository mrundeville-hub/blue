import Foundation
import Testing
import WebKit
@testable import Samesame

/// A folder of its own for one test.
private func folder() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appending(path: "kept-\(UUID())")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

/// Changes the JSON list in a file by hand.
private func edit(_ file: URL, _ change: (inout [[String: Any]]) -> Void) throws {
    var list = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [[String: Any]])
    change(&list)
    try JSONSerialization.data(withJSONObject: list).write(to: file)
}

@MainActor extension AgentReachTests {
    @Test func dataComesBackFromDisk() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir); Web.install(boosts: [:]) }
        let a = Browser(persist: false, dir: dir)
        a.addProfile()
        let t = Samesame.Tab(url: URL(string: "https://a.example/"), title: "A", lazy: true, profile: a.profiles[0].id)
        a.add(t, select: false)
        let f = a.newFolder(with: t)
        a.importBookmarks([.init(folder: "F", title: "B", url: URL(string: "https://b.example/")!)])
        a.boosts["c.example"] = Boost(css: "p{}")
        a.saveBoosts()
        DiskWriter.shared.flushNow()
        let b = Browser(persist: false, dir: dir)
        #expect(b.pinned(in: f).map(\.title) == ["A"] && b.pinned[0].profile == a.profiles[0].id && b.profiles == a.profiles)
        #expect(b.bookmarks == a.bookmarks && b.boosts == a.boosts)
        #expect(Set(b.store.files.values) == [.whole, .missing] && Kept.copies(of: dir.appending(path: "bookmarks.json")) == [])
    }

    @Test func oneBadRecordCostsOne() throws {
        let dir = try folder(), fm = FileManager.default
        defer { try? fm.removeItem(at: dir); Web.install(boosts: [:]) }
        let file = dir.appending(path: "bookmarks.json"), mark = { (n: Int) in Importer.Bookmark(folder: "F", title: "\(n)", url: URL(string: "https://b.example/\(n)")!) }
        let a = Browser(persist: false, dir: dir)
        a.importBookmarks((1...3).map(mark))
        DiskWriter.shared.flushNow()
        try edit(file) { $0[1]["title"] = nil }
        let damaged = try Data(contentsOf: file)
        #expect(Browser(persist: false, dir: dir).bookmarks == [mark(1), mark(3)])
        let b = Browser(persist: false, dir: dir) // the same file again: one copy is enough
        b.importBookmarks([mark(4)])
        DiskWriter.shared.flushNow()
        let copy = dir.appending(path: "bookmarks.damaged.json")
        #expect(try Data(contentsOf: copy) == damaged && Kept.copies(of: file)?.count == 1)
        // All of it unreadable: put aside too, beside the first.
        try Data("[{".utf8).write(to: file)
        let c = Browser(persist: false, dir: dir)
        c.importBookmarks([mark(5)])
        DiskWriter.shared.flushNow()
        #expect(try Data(contentsOf: copy) == damaged)
        #expect(try Data(contentsOf: dir.appending(path: "bookmarks.damaged 2.json")) == Data("[{".utf8))
        #expect(Browser(persist: false, dir: dir).bookmarks == [mark(5)])
        // Can't be read, nor copied: stays as it is.
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        let d = Browser(persist: false, dir: dir)
        d.importBookmarks([mark(6)])
        DiskWriter.shared.flushNow()
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        #expect(d.store.files["bookmarks.json"] == .locked && Browser(persist: false, dir: dir).bookmarks == [mark(5)])
    }

    @Test func oneBadTabCostsOne() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = Browser(persist: false, dir: dir)
        let tabs = ["a", "b", "c", "d"].map { Samesame.Tab(url: URL(string: "https://\($0).example/"), title: $0, lazy: true) }
        for t in tabs.reversed() { a.add(t, select: false) }
        a.setKind(tabs[3], .pinned)
        let f = a.newFolder(with: tabs[3])
        tabs[2].parent = tabs[0].id
        a.save()
        DiskWriter.shared.flushNow()
        let file = dir.appending(path: "session.json")
        #expect(Browser(persist: false, dir: dir).tabs.count == 4) // and makes a copy
        var s = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]), list = try #require(s["tabs"] as? [[String: Any]])
        list[0]["url"] = nil // "a", which "c" is under
        list[1]["split"] = 2
        list[2]["split"] = 1
        (s["tabs"], s["folders"]) = (list, [["id": 5]])
        try JSONSerialization.data(withJSONObject: s).write(to: file)
        let b = Browser(persist: false, dir: dir)
        #expect(b.tabs.map(\.title) == ["b", "c", "d"] && b.tabs[1].parent == nil && b.partner(of: b.tabs[0]) === b.tabs[1])
        #expect(b.pinned(in: nil).map(\.title) == ["d"] && b.pinned(in: f).isEmpty) // its folder is gone, the tab isn't
        #expect(Kept.copies(of: file)?.count == 1)
        try Data("{".utf8).write(to: file) // nothing in it: the last whole copy
        #expect(Browser(persist: false, dir: dir).tabs.count == 4 && Kept.copies(of: file)?.count == 2)
    }
}

@MainActor extension AgentReachTests {
    @Test func deletedProfilesGo() async throws {
        let dir = try folder(), mine = KeptSignIns.file, file = dir.appending(path: "profiles.json")
        KeptSignIns.file = dir.appending(path: "sign-ins.plist")
        defer { KeptSignIns.file = mine; try? FileManager.default.removeItem(at: dir); Web.install(boosts: [:]) }
        func onDisk(_ id: UUID) async -> Bool { await WKWebsiteDataStore.allDataStoreIdentifiers.contains(id) }
        func use(_ id: UUID) async { await Web.store(profile: id, isPrivate: false).httpCookieStore.setCookie(HTTPCookie(properties: [.domain: "a.example", .path: "/", .name: "n", .value: "v"])!) }
        let a = Browser(persist: false, dir: dir)
        a.addProfile()
        a.addProfile()
        let (stays, goes, old) = (a.profiles[0].id, a.profiles[1].id, UUID()) // `old`: left behind by an earlier version
        do { // held by nobody but the browser
            let t = Samesame.Tab(url: nil, lazy: true, profile: goes)
            a.add(t, select: false)
            t.webView.loadHTMLString("<title>In</title>", baseURL: URL(string: "https://a.example/"))
            #expect(try await until { t.title == "In" })
        }
        for id in [stays, goes] { await use(id) }
        #expect(await onDisk(goes))
        #expect(!a.isGone(old)) // there was no list at the start: nobody can say
        await KeptSignIns.keep()
        func kept() throws -> Set<String> { Set(try #require(try PropertyListSerialization.propertyList(from: Data(contentsOf: KeptSignIns.file), format: nil) as? [String: Any]).keys) }
        #expect(try kept().isSuperset(of: [stays.uuidString, goes.uuidString]))
        // Deleted: WebKit lets go of it only some seconds later.
        a.deleteProfile(goes)
        await KeptSignIns.keep()
        #expect(try !kept().contains(goes.uuidString) && kept().contains(stays.uuidString))
        #expect(try await until(12) { await !onDisk(goes) })
        DiskWriter.shared.flushNow()

        // At the next start: what nobody has goes, and only that.
        do { _ = await WKWebsiteDataStore(forIdentifier: old).httpCookieStore.allCookies() }
        #expect(await onDisk(old))
        let b = Browser(persist: false, dir: dir)
        let lost = Samesame.Tab(url: URL(string: "https://a.example/"), lazy: true, profile: old)
        b.add(lost, select: false)
        #expect(!b.isGone(old)) // a tab still lives there
        b.shut(lost)
        #expect(b.isGone(old) && !b.isGone(stays))
        await b.removeAbandoned([stays, old])
        #expect(await !onDisk(old))
        #expect(await onDisk(stays))

        // A list read in part: nothing goes, nor later, when the file is whole again but one profile short.
        let list = try Data(contentsOf: file)
        try edit(file) { $0.append(["id": old.uuidString]) }
        let c = Browser(persist: false, dir: dir)
        #expect(c.profiles.map(\.id) == [stays] && !c.isGone(old))
        c.renameProfile(stays, to: "Work")
        DiskWriter.shared.flushNow()
        let d = Browser(persist: false, dir: dir)
        #expect(d.store.files["profiles.json"] == .whole && !d.isGone(old))
        // Not read at all, or not there.
        for f in try #require(Kept.copies(of: file)) { try FileManager.default.removeItem(at: f) }
        try list.write(to: file)
        #expect(Browser(persist: false, dir: dir).isGone(old))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        #expect(!Browser(persist: false, dir: dir).isGone(old))
        try FileManager.default.removeItem(at: file)
        #expect(!Browser(persist: false, dir: dir).isGone(old))
        await Web.removeProfileData(stays)
    }
}

/// The lists kept in the settings.
@MainActor @Test func settingsKeepWhatTheyCantRead() throws {
    let key = "test-\(UUID())", d = UserDefaults.standard
    defer { d.removeObject(forKey: key); d.removeObject(forKey: key + ".damaged") }
    let old = Data(#"[{"id":"\#(UUID())","name":"one","prompt":"x"},{"name":5}]"#.utf8)
    d.set(old, forKey: key)
    let skills: [Skill] = try #require(Kept.value(key))
    #expect(skills.map(\.name) == ["one"])
    Kept.set(skills + [Skill(name: "two")], key)
    #expect((Kept.value(key) as [Skill]?)?.map(\.name) == ["one", "two"] && d.array(forKey: key + ".damaged") as? [Data] == [old])
    Kept.set(nil as [Skill]?, key)
    #expect(d.data(forKey: key) == nil && d.array(forKey: key + ".damaged")?.count == 1) // nothing damaged this time
}

@MainActor @Test func walletIsNeverWrittenOverUnread() throws {
    var aside: [Data] = []
    func open(_ status: OSStatus, _ data: Data?, copies: Bool = true) -> (Autofill.Wallet, locked: Bool) { Autofill.open(status, data) { aside.append($0); return copies } }
    let wallet = Autofill.Wallet(people: [Person(name: "Ana")], cards: [Card(name: "Ana", number: "4242")], codes: [try #require(CodeSource("JBSWY3DPEHPK3PXP", host: "a.example"))])
    let data = try JSONEncoder().encode(wallet)
    #expect(open(errSecSuccess, data) == (wallet, false) && open(errSecItemNotFound, nil) == (.init(), false) && aside.isEmpty)
    #expect(open(errSecAuthFailed, nil) == (.init(), true) && open(errSecInteractionNotAllowed, nil).locked && aside.isEmpty) // refused: something is there
    var json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    json["cards"] = [["name": 1]]
    let bad = try JSONSerialization.data(withJSONObject: json)
    #expect(open(errSecSuccess, bad) == (.init(people: wallet.people, codes: wallet.codes), false) && aside == [bad])
    #expect(open(errSecSuccess, bad, copies: false).locked && open(errSecSuccess, Data("?".utf8), copies: false) == (.init(), true))
}

@Test func chatsAndNotesAreNotWrittenOverUnread() throws {
    let dir = try folder(), file = dir.appending(path: "chats.json")
    defer { try? FileManager.default.removeItem(at: dir) }
    for q in ["one", "two"] { ChatHistory.save(.init(id: UUID(), date: .now, items: [.init(role: .user, text: q)]), to: file) }
    try edit(file) { $0[0]["date"] = nil }
    ChatHistory.save(.init(id: UUID(), date: .now, items: [.init(role: .user, text: "three")]), to: file)
    #expect(ChatHistory.all(file).map(\.title) == ["three", "one"] && Kept.copies(of: file)?.count == 1)
    ChatHistory.clear(file)
    #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty) // "Delete All" means the copies too

    let note = dir.appending(path: "Work.md"), odd = Data([0xFF, 0xFE, 0xFD])
    try odd.write(to: note)
    #expect(throws: (any Error).self) { try Memory.add("likes blue", to: "Work", dir) }
    #expect(try Data(contentsOf: note) == odd)
}
