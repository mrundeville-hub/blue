import SwiftUI

// What the agent knows of the user from one conversation to the next: a Markdown file for each subject, on this Mac only.
// A conversation starts with the subjects alone. The notes themselves are read with a tool, and count as something of the user's
// from then on (`carries`). Nothing is written without a yes: a page must not be able to plant a "fact" that outlives its tab.

enum Memory {
    static let onKey = "memoryOn"
    /// Tests have a folder of their own.
    @TaskLocal static var dir = Browser.dir.appending(path: "memory")
    static var on: Bool { Prefs.on(onKey) }

    struct Note: Identifiable, Equatable {
        let subject: String, text: String
        var id: String { subject }
    }

    /// A file name people can read; nothing in it leads out of the folder.
    static func clean(_ subject: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:").union(.controlCharacters).union(.newlines)
        return String(subject.components(separatedBy: bad).joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: ". ")).prefix(60))
    }
    private static func file(_ subject: String, _ dir: URL) -> URL { dir.appending(path: clean(subject) + ".md") }

    static func all(_ dir: URL = dir) -> [Note] {
        ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "md" && !$0.lastPathComponent.hasPrefix(".") }
            .map { Note(subject: $0.deletingPathExtension().lastPathComponent, text: ((try? String(contentsOf: $0, encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)) }
            .sorted { $0.subject.localizedStandardCompare($1.subject) == .orderedAscending }
    }

    static func write(_ subject: String, _ text: String, _ dir: URL = dir) throws {
        guard !clean(subject).isEmpty else { throw AgentError("a note needs a subject") }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try Data((text.trimmingCharacters(in: .whitespacesAndNewlines) + "\n").utf8).write(to: file(subject, dir), options: .atomic)
    }
    /// Another line under the subject; one it already has isn't repeated.
    static func add(_ fact: String, to subject: String, _ dir: URL = dir) throws {
        let there = file(subject, dir).path // asked of the disk, where "work" is "Work" too; one that can't be read isn't written over
        let old = FileManager.default.fileExists(atPath: there) ? try String(contentsOfFile: there, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines) : "", line = "- " + fact.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        guard !old.split(separator: "\n").contains(where: { $0 == line }) else { return }
        try write(subject, old.isEmpty ? line : old + "\n" + line, dir)
    }
    static func forget(_ subject: String, _ dir: URL = dir) { try? FileManager.default.trashItem(at: file(subject, dir), resultingItemURL: nil) }

    /// The lines that have any of the words, or stand under a subject that has: more of the words first, and words few lines have before common ones.
    static func find(_ query: String, in notes: [Note], limit: Int = 30) -> [Note] {
        let wanted = Set(words(query))
        let lines = notes.enumerated().flatMap { n, note in
            let subject = words(note.subject)
            return note.text.split(whereSeparator: \.isNewline).map { line in
                let there = subject + words(line)
                return (note: n, line: line, has: wanted.filter { w in there.contains { alike(w, $0) } })
            }
        }
        let common = lines.reduce(into: [String: Double]()) { count, l in l.has.forEach { count[$0, default: 0] += 1 } }
        func score(_ has: Set<String>) -> Double { has.reduce(0) { $0 + 1 / common[$1]! } }
        let best = lines.enumerated().filter { !$1.has.isEmpty }.map { (at: $0, note: $1.note, line: $1.line, score: score($1.has)) }
            .sorted { ($1.score, $0.at) < ($0.score, $1.at) }.prefix(limit)
        var order: [Int] = []
        for l in best where !order.contains(l.note) { order.append(l.note) }
        return order.map { n in Note(subject: notes[n].subject, text: best.filter { $0.note == n }.map { String($0.line) }.joined(separator: "\n")) }
    }
    /// The notes under a subject, all of them without one; with no such subject, the lines that have its words.
    static func read(_ subject: String, in notes: [Note]) -> [Note] {
        let named = notes.filter { subject.isEmpty || $0.subject.localizedCaseInsensitiveContains(subject) }
        return named.isEmpty ? find(subject, in: notes) : named
    }
    private static func words(_ text: some StringProtocol) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count > 1 }
    }
    /// The same word with another ending, in any language that puts endings on: “работа” and “работаю”, “flight” and “flights”.
    private static func alike(_ a: String, _ b: String) -> Bool {
        let same = zip(a, b).prefix { $0 == $1 }.count
        return a == b || same >= 3 && same * 5 >= max(a.count, b.count) * 3
    }

    /// What a conversation starts with.
    static var hint: String {
        let notes = on ? all().map(\.subject) : []
        return notes.isEmpty ? "" : "[You have notes about the user on: \(notes.joined(separator: "; ").prefix(1500)). Read one with `memory`, or look through all of them with its query, when they would help.]\n"
    }

    static let gettingToKnow = """
    Get to know me, so you can help me better later. Look only at sites I'm signed in to or have open: start with `tabs`, then my mail, calendar, documents and the profile pages of sites I use, a few pages each. \
    Only read: don't click anything that changes something, don't write or send. Then note lasting facts with `remember`, one short fact at a time under a clear subject (Work, People, Home, Travel, Shopping, Interests): \
    what I do, who I often write to and about what, what I'm working on, what I like. No passwords, codes, card or document numbers, health or anything that would hurt me if seen. Finish with a short list of what you noted.
    """

    /// `blue memory [subject or words]`
    static func command(_ args: [String]) -> Never {
        let notes = all(), wanted = args.joined(separator: " ")
        let shown = read(wanted, in: notes)
        print(shown.isEmpty ? (notes.isEmpty ? "no notes yet; they live in \(dir.path)" : "nothing on “\(wanted)”") : shown.map { "# \($0.subject)\n\($0.text)" }.joined(separator: "\n\n"))
        exit(shown.isEmpty ? 1 : 0)
    }
}

struct MemorySettings: View {
    @Environment(Browser.self) private var browser
    @AppStorage(Routines.aboutKey) private var about = ""
    @AppStorage(Memory.onKey) private var on = true
    @State private var notes = Memory.all()
    @State private var open: Memory.Note.ID?
    @State private var text = ""
    @State private var subject = ""
    @State private var sure = false

    var body: some View {
        Form {
            Section {
                TextField("About you", text: $about, prompt: Text("I live in Almaty, answer in Russian, prices in tenge…").foregroundStyle(.tertiary), axis: .vertical).lineLimit(3...10).labelsHidden()
            } header: { Text("About You") } footer: {
                Text("Every new conversation starts with it, whichever agent answers.").font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle(isOn: $on) { Named(L("Keep notes"), L("The agent can note a fact for later, and asks you each time.")) }
                HStack {
                    Named(L("Get to Know Me"), L("The agent looks through the sites you're signed in to, only reading, and offers what to note."))
                    Spacer()
                    Button("Start") {
                        let chat = browser.adopt(ChatSession(.task))
                        chat.readOnly = true
                        browser.addTask(chat)
                        chat.send(Memory.gettingToKnow, tab: nil)
                        browser.openTask(chat)
                        browser.raise()
                    }
                    .disabled(!on || AI.level == .off)
                }
            }
            Section {
                if notes.isEmpty { Text("Nothing noted yet.").foregroundStyle(.secondary) }
                ForEach(notes) { n in
                    Removable(help: L("Forget"), remove: { Memory.forget(n.subject); reload() }) {
                        Named(n.subject, open == n.id ? "" : String(n.text.replacingOccurrences(of: "- ", with: "").replacingOccurrences(of: "\n", with: " · ").prefix(120)))
                        Spacer()
                        Button(open == n.id ? "Save" : "Edit") {
                            if open == n.id { try? Memory.write(n.subject, text); open = nil; reload() } else { (open, text) = (n.id, n.text) }
                        }
                    }
                    if open == n.id { TextField("Note", text: $text, axis: .vertical).lineLimit(3...16).labelsHidden() }
                }
                HStack {
                    TextField("Subject", text: $subject, prompt: Text("New subject").foregroundStyle(.tertiary)).labelsHidden().onSubmit(new)
                    Button("New Note", action: new).disabled(Memory.clean(subject).isEmpty)
                }
            } header: { Text("Notes") } footer: {
                Text("Markdown files on this Mac, one for each subject. What an agent reads of them goes to the maker of its model, like anything you write to it.").font(.caption).foregroundStyle(.secondary)
            }
            Section {
                HStack {
                    Button("Show in Finder") {
                        try? FileManager.default.createDirectory(at: Memory.dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                        NSWorkspace.shared.open(Memory.dir)
                    }
                    Spacer()
                    Button("Forget Everything…", role: .destructive) { sure = true }.disabled(notes.isEmpty)
                        .confirmationDialog("Forget all \(notes.count) notes?", isPresented: $sure) { Button("Move to Trash", role: .destructive) { notes.forEach { Memory.forget($0.subject) }; reload() } }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func reload() { notes = Memory.all() }
    private func new() {
        let typed = Memory.clean(subject)
        let s = notes.first { $0.subject.caseInsensitiveCompare(typed) == .orderedSame }?.subject ?? typed // "work" is the file "Work" on this disk
        guard !s.isEmpty else { return }
        if !notes.contains(where: { $0.subject == s }) { try? Memory.write(s, "") }
        reload()
        (open, text, subject) = (s, notes.first { $0.subject == s }?.text ?? "", "")
    }
}
