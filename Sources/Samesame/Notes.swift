import SwiftUI

// A note in a tab of its own, most often beside a page: plain text in a file, the first line is its name. A chat in the same
// split reads it and writes in it (the `note` tool). An empty one is gone once its tab is.

@Observable @MainActor
final class Note {
    let id: UUID
    var text: String { didSet { if text != oldValue { changed(self) } } }
    @ObservationIgnored fileprivate let changed: (Note) -> Void
    /// Its file is there and couldn't be read: it is neither written over nor deleted.
    @ObservationIgnored fileprivate let unread: Bool

    fileprivate init(_ id: UUID, _ text: String?, _ changed: @escaping (Note) -> Void) { (self.id, self.text, self.unread, self.changed) = (id, text ?? "", text == nil, changed) }

    var title: String { Self.title(text) }
    var isEmpty: Bool { text.allSatisfy(\.isWhitespace) }
    nonisolated static func title(_ text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline).lazy.map { $0.drop { " •☐☑\t".contains($0) } }.first { !$0.isEmpty }
        return line.map { String($0.prefix(80)).trimmingCharacters(in: .whitespaces) } ?? L("New note")
    }
}

extension Store {
    private func file(_ id: UUID) -> URL? { dir?.appending(path: "notes/\(id.uuidString).txt") }

    /// Read once; from then on it is this object everywhere.
    func note(_ id: UUID) -> Note {
        if let n = notes[id] { return n }
        let f = file(id), there = f.map { FileManager.default.fileExists(atPath: $0.path) } == true
        let n = Note(id, there ? f.flatMap { try? String(contentsOf: $0, encoding: .utf8) } : "") { [unowned self] n in
            for t in tabs where t.noteID == n.id { t.title = n.title }
            if let f = file(n.id), !n.unread { DiskWriter.shared.write(text: n.text, to: f) }
        }
        notes[id] = n
        return n
    }

    /// To the Mac's own Trash, under its name; an empty one just goes. False: it stays, for there would be no copy.
    @discardableResult
    func forget(_ note: Note) -> Bool {
        guard !note.unread else { return false }
        if let f = file(note.id) {
            if !note.isEmpty {
                var name = note.title.replacing("/", with: "-")
                while name.utf8.count > 200 { name.removeLast() }
                let named = FileManager.default.temporaryDirectory.appending(path: name + ".txt")
                guard (try? Data(note.text.utf8).write(to: named)) != nil, (try? FileManager.default.trashItem(at: named, resultingItemURL: nil)) != nil else { return false }
            }
            DiskWriter.shared.forget(f)
        }
        notes[note.id] = nil
        return true
    }

    /// Last changed first; `query` is looked for in all of the text.
    func recentNotes(_ query: String = "", _ most: Int = 3) -> [Note] {
        guard let folder = dir?.appending(path: "notes") else { return [] }
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        func date(_ f: URL) -> Date { (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast }
        return files.map { ($0, date($0)) }.sorted { $0.1 > $1.1 }.lazy.compactMap { UUID(uuidString: $0.0.deletingPathExtension().lastPathComponent) }
            .map(note).filter { !$0.isEmpty && (query.isEmpty || $0.text.localizedCaseInsensitiveContains(query)) }.prefix(most).map(\.self)
    }
}

extension Browser {
    func newNote(beside tab: Tab? = nil) { open(Tab.noteURL(), L("New note"), beside: tab) }

    func trash(_ note: Note) {
        guard store.forget(note) else { return show(L("The note couldn't be moved to Trash")) }
        for t in tabs where t.noteID == note.id { shut(t, remove: true); store.closed.removeAll { $0.url == t.url } }
        show(L("Moved to Trash"))
    }

    /// What a closed tab kept inside: a chat still working goes on in the agents' list, an empty note is forgotten.
    func leftInside(_ tab: Tab) {
        if let id = tab.noteID, !tabs.contains(where: { $0.noteID == id }), let n = store.notes[id], n.isEmpty { store.forget(n) }
        if let id = tab.chatID { leaveChat(id) }
    }
}

struct NoteView: View {
    @Environment(Browser.self) private var browser
    let tab: Tab, note: Note

    var body: some View {
        NoteText(note: note, tab: tab, browser: browser, selected: browser.selectedID == tab.id)
            .id(note.id) // another note in the same tab gets a text of its own
            .overlay { if browser.hidesPrivate { EmptyNote(icon: "eye-slash", title: "The note is hidden").frame(maxWidth: .infinity, maxHeight: .infinity).background(.background) } }
    }
}

struct NoteBar: View {
    @Environment(Browser.self) private var browser
    let tab: Tab, note: Note

    var body: some View {
        PaneBar(tab: tab) { browser.selectedID = tab.id } tools: {
            BarButton(icon: "list-checks", help: L("Checklist"), fg: .primary) { browser.selectedID = tab.id; NoteText.Editor.of(tab)?.toggleChecklist() }
            Menu {
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(note.text, forType: .string)
                    browser.show(L("Copied"))
                }
                Button("New Note") { browser.newNote() }
                Divider()
                Button("Move to Trash") { browser.trash(note) }
            } label: { Image(nsImage: Icon.sized("dots-three", 17)) }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                .frame(width: 30, height: 30).accessibilityLabel("Note menu")
        } name: { Text(browser.hidesPrivate ? L("Note") : note.title) }
    }
}

/// Plain text with a little help: "- " makes a list, "[] " a box to tick, ↩ goes on with either.
struct NoteText: NSViewRepresentable {
    let note: Note, tab: Tab, browser: Browser, selected: Bool

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView(), view = Editor(usingTextLayoutManager: true)
        view.autoresizingMask = .width
        view.isVerticallyResizable = true
        view.minSize = .zero
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        view.isRichText = false
        view.allowsUndo = true
        view.drawsBackground = false
        view.usesFindBar = true
        view.isIncrementalSearchingEnabled = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticLinkDetectionEnabled = true
        (view.note, view.tab, view.browser) = (note, tab, browser)
        view.string = note.text
        view.restyle()
        view.delegate = view
        view.setAccessibilityLabel(L("Note"))
        scroll.documentView = view
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? Editor else { return }
        if view.string != note.text { view.put(note.text, in: NSRange(location: 0, length: (view.string as NSString).length)) } // the agent wrote; ⌘Z takes it back
        if selected != view.selected { view.selected = selected; if selected { view.takeKeys() } }
    }

    final class Editor: NSTextView, NSTextViewDelegate {
        var note: Note?
        weak var tab: Tab?
        weak var browser: Browser?
        var selected = false
        static let box = "☐ ", ticked = "☑ ", bullet = "• "

        private static let all = NSHashTable<Editor>.weakObjects()
        static func of(_ tab: Tab) -> Editor? { all.allObjects.first { $0.tab === tab && $0.window != nil } }

        func takeKeys() { DispatchQueue.main.async { [self] in if selected, browser?.commandBar == nil { window?.makeFirstResponder(self) } } }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); Self.all.add(self); if selected { takeKeys() } }
        override func becomeFirstResponder() -> Bool {
            if let tab, let browser, !browser.focus(tab) { return false }
            return super.becomeFirstResponder()
        }
        /// A page's width of text, in the middle of a wide pane.
        override func setFrameSize(_ size: NSSize) {
            super.setFrameSize(size)
            let side = max(18, (size.width - 660) / 2)
            if textContainerInset.width != side { textContainerInset = NSSize(width: side, height: 14) }
        }

        // MARK: Looks

        func restyle() {
            guard let s = textStorage else { return }
            let text = s.string as NSString, style = NSMutableParagraphStyle()
            style.lineSpacing = 3
            style.paragraphSpacing = 2
            let plain: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.labelColor, .paragraphStyle: style]
            s.beginEditing()
            s.setAttributes(plain, range: NSRange(location: 0, length: s.length))
            var named = false
            text.enumerateSubstrings(in: NSRange(location: 0, length: s.length), options: .byParagraphs) { line, range, _, _ in
                guard let line, !line.isEmpty else { return }
                if !named { named = true; if !line.hasPrefix(Self.box), !line.hasPrefix(Self.ticked), !line.hasPrefix(Self.bullet) { s.addAttribute(.font, value: NSFont.systemFont(ofSize: 18, weight: .semibold), range: range) } }
                let bare = line.drop { $0 == "\t" }, mark = [Self.box, Self.ticked, Self.bullet].first { bare.hasPrefix($0) }
                guard let mark else { return }
                let hang = style.mutableCopy() as! NSMutableParagraphStyle, wide = (mark as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 14)]).width
                hang.headIndent = wide + CGFloat(line.count - bare.count) * 28
                s.addAttribute(.paragraphStyle, value: hang, range: range)
                if mark == Self.ticked { s.addAttributes([.foregroundColor: NSColor.tertiaryLabelColor], range: range) }
            }
            s.endEditing()
            typingAttributes = plain
        }

        func textDidChange(_ notification: Notification) {
            if !hasMarkedText() { restyle() }
            note?.text = string
        }

        /// A change that ⌘Z takes back.
        func put(_ new: String, in range: NSRange) {
            guard shouldChangeText(in: range, replacementString: new) else { return }
            textStorage?.replaceCharacters(in: range, with: new)
            didChangeText()
        }

        // MARK: Lists

        private func line(_ at: Int) -> (range: NSRange, text: String) {
            let s = string as NSString, r = s.paragraphRange(for: NSRange(location: min(at, s.length), length: 0))
            return (r, s.substring(with: r).trimmingCharacters(in: .newlines))
        }

        override func insertText(_ string: Any, replacementRange: NSRange) {
            super.insertText(string, replacementRange: replacementRange)
            guard string as? String == " " else { return }
            let caret = selectedRange().location, (range, _) = line(caret), start = (self.string as NSString).substring(with: NSRange(location: range.location, length: caret - range.location))
            let bare = start.drop { $0 == "\t" }
            guard let mark = ["- ": Self.bullet, "* ": Self.bullet, "[] ": Self.box, "[ ] ": Self.box, "[x] ": Self.ticked][String(bare)] else { return }
            put(mark, in: NSRange(location: caret - bare.utf16.count, length: bare.utf16.count))
        }

        override func insertNewline(_ sender: Any?) {
            let caret = selectedRange(), (range, text) = line(caret.location), tabs = text.prefix { $0 == "\t" }, bare = text.dropFirst(tabs.count)
            guard caret.length == 0, let mark = [Self.box, Self.ticked, Self.bullet].first(where: { bare.hasPrefix($0) }), caret.location >= range.location + tabs.utf16.count + mark.utf16.count else { return super.insertNewline(sender) }
            if bare == mark { return put("", in: NSRange(location: range.location, length: text.utf16.count)) } // an empty one ends the list
            super.insertText("\n" + tabs + (mark == Self.ticked ? Self.box : mark), replacementRange: caret)
        }

        /// The chosen lines get boxes, or lose them when they all have one.
        func toggleChecklist() {
            window?.makeFirstResponder(self)
            let s = string as NSString, range = s.paragraphRange(for: selectedRange()), ends = s.substring(with: range).hasSuffix("\n")
            var lines = s.substring(with: range).components(separatedBy: "\n")
            if ends { lines.removeLast() }
            let boxed = lines.filter { !$0.isEmpty }.allSatisfy { $0.hasPrefix(Self.box) || $0.hasPrefix(Self.ticked) } && lines.contains { !$0.isEmpty }
            let new = lines.map { l -> String in
                let bare = [Self.box, Self.ticked, Self.bullet].first { l.hasPrefix($0) }.map { String(l.dropFirst($0.count)) } ?? l
                return boxed ? bare : l.isEmpty && lines.count > 1 ? l : l.hasPrefix(Self.ticked) ? l : Self.box + bare
            }.joined(separator: "\n")
            put(new + (ends ? "\n" : ""), in: range)
            setSelectedRange(NSRange(location: range.location + new.utf16.count, length: 0))
        }

        /// A click on a box ticks it.
        override func mouseDown(with event: NSEvent) {
            let point = convert(event.locationInWindow, from: nil), at = characterIndexForInsertion(at: point), (range, text) = line(at)
            let tabs = text.prefix { $0 == "\t" }.utf16.count, bare = text.dropFirst(tabs)
            if bare.hasPrefix("☐") || bare.hasPrefix("☑"), at <= range.location + tabs + 1, let window {
                let box = convert(window.convertFromScreen(firstRect(forCharacterRange: NSRange(location: range.location + tabs, length: 1), actualRange: nil)), from: nil)
                if box.insetBy(dx: -3, dy: -3).contains(point) { return put(bare.hasPrefix("☐") ? "☑" : "☐", in: NSRange(location: range.location + tabs, length: 1)) }
            }
            super.mouseDown(with: event)
        }

        // MARK: A tab held over it

        override func draggingEntered(_ info: any NSDraggingInfo) -> NSDragOperation { drag(info) ?? super.draggingEntered(info) }
        override func draggingUpdated(_ info: any NSDraggingInfo) -> NSDragOperation { drag(info) ?? super.draggingUpdated(info) }
        override func draggingExited(_ info: (any NSDraggingInfo)?) { browser?.dropBeside = nil; super.draggingExited(info) }
        override func prepareForDragOperation(_ info: any NSDraggingInfo) -> Bool { drag(info).map { !$0.isEmpty } ?? super.prepareForDragOperation(info) }
        override func performDragOperation(_ info: any NSDraggingInfo) -> Bool { tab.flatMap { browser?.dropped(info, on: $0) } ?? super.performDragOperation(info) }
        private func drag(_ info: any NSDraggingInfo) -> NSDragOperation? { tab.flatMap { browser?.dragged(info, over: $0, in: self) } }
    }
}

// MARK: The agents' tool

extension Agent {
    /// Adds to a note of the user's, or changes the very words named; without `text` it is read. The one in the split needs no question.
    static func note(_ tool: String, _ args: [String: Any]) async throws -> String {
        guard let browser else { throw AgentError("browser not ready") }
        let named = args["tab"] == nil ? nil : try target(args), text = args["text"] as? String ?? "", old = args["replace"] as? String ?? "", inside = !session.hasPrefix("outside ")
        var tab = named ?? browser.selected.flatMap { browser.panes($0).first { $0.noteID != nil } }
        if tab == nil, inside, tool == "note", let beside = browser.selected { // none is open: a new one beside the page
            browser.newNote(beside: browser.hasRoom(beside) ? beside : nil)
            tab = browser.selected
            if let tab { lend(tab, to: session) }
        }
        guard let tab, let id = tab.noteID else { throw AgentError("that tab isn't a note; see tabs") }
        let note = browser.store.note(id), reading = tool == "text"
        if tab.lent[session] != "note \(id)", !reading || tab.lent[session] != "read \(id)" { // a yes to reading isn't one to writing, and that is for the words shown
            let what = reading ? L("read your note “\(note.title)”") : old.isEmpty ? L("add to your note “\(note.title)”") : L("change your note “\(note.title)”")
            guard await browser.askAgent(what, host: L("your notes"), always: false, detail: reading ? nil : (old.isEmpty ? "" : "− \(old)\n+ ") + text, kind: "note") else { throw AgentError("The user declined: \(what). Ask them what to do instead.") }
            tab.lent[session] = "read \(id)"
        }
        if reading {
            carried[session, default: .init()].add(.init(from: [L("your notes")], deep: [L("your notes")]))
            return "[A note of the user's]\n" + part(of: note.text, from: args["from"] as? Int ?? 0, query: args["query"] as? String ?? "")
        }
        if !old.isEmpty {
            guard note.text.components(separatedBy: old).count == 2 else { throw AgentError("‘replace’ must be words that stand in the note exactly once; read it with text") }
            note.text = note.text.replacing(old, with: text, maxReplacements: 1)
        } else {
            guard !text.isEmpty else { throw AgentError("missing 'text'") }
            let boxes = text.replacing(#/(?m)^(\s*)[-*] \[ ?\] /#) { "\($0.1)\(NoteText.Editor.box)" }
                .replacing(#/(?m)^(\s*)[-*] \[[xX]\] /#) { "\($0.1)\(NoteText.Editor.ticked)" }.replacing(#/(?m)^(\s*)[-*] /#) { "\($0.1)\(NoteText.Editor.bullet)" }
            note.text += (note.isEmpty || note.text.hasSuffix("\n") ? "" : "\n") + boxes
        }
        return "written in tab \(tab.num)"
    }
}
