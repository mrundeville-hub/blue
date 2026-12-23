import SwiftUI

// An agent putting the user's tabs in order: into folders, pinned or not, one after another, or aside into the archive.
// The user sees all of it before any of it happens, in Blue's words and not the agent's, and Undo beside Today takes it back.
// Nothing is closed for good, and tabs it isn't shown (private, closed sites) it can't name either.

extension Agent {
    static func arrange(_ args: [String: Any], in browser: Browser) async throws -> String {
        func object(_ key: String) -> [String: Any] {
            args[key] as? [String: Any] ?? (args[key] as? String).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] } ?? [:]
        }
        func tabs(_ value: Any?) throws -> [Tab] {
            let text = (value as? String).map { $0.split { !$0.isNumber }.map(String.init) as [Any] }
            return try (value as? [Any] ?? text ?? (value as? Int).map { [$0] } ?? []).map { v in
                guard let n = v as? Int ?? (v as? String).flatMap(Int.init), let t = browser.tabs.first(where: { $0.num == n }), !t.isPrivate, !isClosed(t.url?.host() ?? "") else { throw AgentError("no tab \(v); see tabs") }
                guard !t.agent else { throw AgentError("tab \(n) is yours, not in the user's sidebar: show gives it to them") }
                return t
            }
        }
        /// By its name, or by its path ("Work / Bills") where two have the same.
        func folder(_ name: String) throws -> Folder? {
            let own = browser.folders.filter { $0.feed == nil }, hits = own.filter { browser.path($0) == name }.nonEmpty ?? own.filter { $0.name == name }
            guard hits.count < 2 else { throw AgentError("there are \(hits.count) folders “\(name)”: " + hits.map(browser.path).joined(separator: ", ")) }
            return hits.first
        }
        func short(_ s: String) -> String { String(plain(s).trimmingCharacters(in: .whitespaces).prefix(60)) }

        var into: [(name: String, folder: Folder?, tabs: [Tab])] = [], named: [(folder: Folder, name: String)] = []
        for (name, list) in object("folders").sorted(by: { $0.key < $1.key }) { into.append((short(name), try folder(name), try tabs(list))) }
        for (old, new) in object("rename").sorted(by: { $0.key < $1.key }) {
            guard let f = try folder(old) else { throw AgentError("no folder “\(old)”; there are: " + browser.folders.map(browser.path).joined(separator: ", ")) }
            named.append((f, short("\(new)")))
        }
        let pin = try tabs(args["pin"]), unpin = try tabs(args["unpin"]), order = try tabs(args["order"])
        var aside: [Tab] = [], stay: [Tab] = []
        for t in try tabs(args["archive"]) { if !browser.isShown(t), !t.isPlaying, !t.inCall, await !t.hasUnfinishedText() { aside.append(t) } else { stay.append(t) } }
        let moved = into.flatMap(\.tabs) + pin + unpin + aside + stay
        guard Set(moved.map(\.num)).count == moved.count, Set(order.map(\.num)).count == order.count, !order.contains(where: aside.contains) else { throw AgentError("a tab is named twice: give each one place") }
        guard !into.contains(where: { $0.name.isEmpty }), !named.contains(where: { $0.name.isEmpty }) else { throw AgentError("a folder needs a name") }

        func lines(_ list: [Tab]) -> [String] { list.map { "  \(short($0.displayTitle)) — \($0.url?.host() ?? "")" } }
        var plan: [String] = []
        for i in into { plan += [i.folder == nil ? L("New folder “\(i.name)”:") : L("To the folder “\(short(browser.path(i.folder!)))”:")] + lines(i.tabs) }
        for n in named { plan.append(L("The folder “\(short(n.folder.name))” becomes “\(n.name)”")) }
        for (title, list) in [(L("Pin:"), pin), (L("No longer pinned:"), unpin), (L("Aside, into the archive:"), aside), (L("In this order:"), order)] where !list.isEmpty { plan += [title] + lines(list) }
        let left = stay.isEmpty ? "" : " Not archived, because in use or with unfinished text: \(stay.map { "\($0.num)" }.joined(separator: ", "))."
        guard !plan.isEmpty else { throw AgentError("nothing to do." + (left.isEmpty ? " Give folders, rename, pin, unpin, archive or order" : left)) }
        guard await browser.askAgent(L("rearrange your tabs like this. Undo, above Today's tabs, takes it back"), host: L("your tabs"), always: false, detail: plan.joined(separator: "\n"), kind: "arrange") else {
            throw AgentError("The user declined to have the tabs rearranged. Ask them what to do instead.")
        }

        let were = browser.tabs.map { (tab: $0, kind: $0.kind, folder: $0.folder, home: $0.homeURL, parent: $0.parent, window: $0.windowID) }
        var made: [Folder.ID] = []
        let here = { (t: Tab) in browser.tabs.contains { $0 === t } } // closed while the user was thinking
        aside = aside.filter { here($0) && !browser.isShown($0) && !$0.isPlaying }
        withAnimation {
            for n in named { browser.updateFolder(n.folder.id) { $0.name = n.name } }
            for i in into {
                let known = i.folder.flatMap { f in browser.folders.first { $0.id == f.id } }, f = known ?? Folder(name: i.name)
                if known == nil { browser.folders.append(f); made.append(f.id) }
                for t in i.tabs where here(t) { browser.move(t.id, before: nil, kind: .pinned, folder: f.id) }
            }
            for t in pin where here(t) && t.kind != .pinned { browser.move(t.id, before: nil, kind: .pinned) }
            for t in unpin where here(t) && t.kind != .today { browser.move(t.id, before: nil, kind: .today) }
            browser.put(order.filter(here))
            browser.archiveTabs(aside)
            aside.forEach { $0.unload() } // Undo keeps them, but not their pages
            browser.save()
        }
        // What the user does meanwhile stays, except the order of the tabs.
        browser.undoTidy = { [weak browser, made, aside] in
            guard let browser else { return }
            withAnimation {
                for t in aside where !here(t) {
                    guard let i = browser.archive.firstIndex(where: { $0.url == t.url && $0.profile == t.profile }) else { continue } // taken out by the user
                    browser.archive.remove(at: i)
                    browser.tabs.insert(t, at: 0) // its place comes below
                }
                for w in were where here(w.tab) {
                    if moved.contains(where: { $0 === w.tab }) { (w.tab.kind, w.tab.homeURL, w.tab.windowID) = (w.kind, w.home, w.window); w.tab.folder = browser.folders.contains { $0.id == w.folder } ? w.folder : nil }
                    if w.tab.kind == .today { w.tab.parent = w.parent }
                }
                browser.put(were.map(\.tab).filter(here))
                for n in named { browser.updateFolder(n.folder.id) { if $0.name == n.name { $0.name = n.folder.name } } }
                made.forEach(browser.deleteFolder)
                browser.write(browser.archive, to: "archive.json")
                browser.save()
            }
            browser.undoTidy = nil
        }
        return "done, and the user can undo it.\(left)"
    }
}

private extension Array { var nonEmpty: Self? { isEmpty ? nil : self } }

extension Browser {
    /// These tabs in this order, in the places they have now.
    func put(_ order: [Tab]) {
        let spots = tabs.indices.filter { i in order.contains { $0 === tabs[i] } }
        for (i, t) in zip(spots, order) { tabs[i] = t }
    }
}
