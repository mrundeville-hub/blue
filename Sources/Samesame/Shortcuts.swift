import Carbon
import SwiftUI

/// Every menu command whose keys can be changed (Settings → Shortcuts). Keys are written the way they're shown: "⇧⌘T".
enum Command: String, CaseIterable, Identifiable {
    case newTab, newWindow, newPrivateTab, newLittle, openLocation, pasteAndGo, openFile, closeTab, reopenTab
    case recentTab, previousRecentTab, nextTab, previousTab, moveTabUp, moveTabDown, pinTab, duplicateTab, renameTab, closeOthers, closeBelow, muteTab, split
    case back, forward, reload, hardReload, clearAndReload, find, findNext, findPrevious, reader, readAloud, translate, zoomIn, zoomOut, actualSize, floatVideo, capture, hideElements, siteControls, boost, textCommands, snippets
    case copyURL, copyMarkdown, savePage, savePDF, printPage, inspector, source, color
    case toggleSidebar, focusMode, keepOnTop, history, archive, bookmarks, addBookmark, settings
    case askAgent, askAgentFloating, stopAgent
    case showBlue = "showIKB" // the keys someone chose are stored under this

    var id: String { rawValue }
    static let groups = ["Tabs", "Page", "Share and Save", "Window", "Agent", "From Any App"]

    private static let table: [Command: (title: String, group: Int, keys: String)] = [
        .newTab: ("New Tab", 0, "⌘T"), .newWindow: ("New Window", 0, "⌘N"), .newPrivateTab: ("New Private Tab", 0, "⇧⌘N"),
        .openLocation: ("Open Location", 0, "⌘L"), .pasteAndGo: ("Paste and Go", 0, "⇧⌘V"), .openFile: ("Open File", 0, "⌘O"),
        .closeTab: ("Close Tab", 0, "⌘W"), .reopenTab: ("Reopen Closed Tab", 0, "⇧⌘T"),
        .recentTab: ("Recent Tab", 0, "⌃⇥"), .previousRecentTab: ("Previous Recent Tab", 0, "⌃⇧⇥"),
        .nextTab: ("Next Tab", 0, "⌥⌘↓"), .previousTab: ("Previous Tab", 0, "⌥⌘↑"),
        .moveTabUp: ("Move Tab Up", 0, "⌥⇧⌘↑"), .moveTabDown: ("Move Tab Down", 0, "⌥⇧⌘↓"),
        .pinTab: ("Pin or Unpin Tab", 0, "⌘D"), .duplicateTab: ("Duplicate Tab", 0, ""), .renameTab: ("Rename Tab", 0, ""),
        .closeOthers: ("Close Other Tabs", 0, ""), .closeBelow: ("Close Tabs Below", 0, ""), .muteTab: ("Mute or Unmute Tab", 0, "⌃M"),
        .split: ("Split View", 0, "⌃⌘\\"),
        .back: ("Back", 1, "⌘["), .forward: ("Forward", 1, "⌘]"), .reload: ("Reload", 1, "⌘R"), .hardReload: ("Reload Without Cache", 1, "⌥⌘R"),
        .clearAndReload: ("Clear Cookies and Refresh", 1, ""), .find: ("Find on Page", 1, "⌘F"), .findNext: ("Find Next", 1, "⌘G"), .findPrevious: ("Find Previous", 1, "⇧⌘G"), .reader: ("Reader", 1, "⇧⌘R"), .readAloud: ("Read Aloud", 1, ""),
        .translate: ("Translate Page", 1, ""), .zoomIn: ("Zoom In", 1, "⌘="), .zoomOut: ("Zoom Out", 1, "⌘-"), .actualSize: ("Actual Size", 1, "⌘0"),
        .floatVideo: ("Float Video", 1, "⇧⌘P"), .capture: ("Capture", 1, "⇧⌘2"), .hideElements: ("Hide Elements", 1, "⇧⌘H"),
        .siteControls: ("Site Controls", 1, "⌘E"), .boost: ("Boost This Site", 1, "⌥⌘B"),
        .textCommands: ("Commands for Selected Text", 1, "⌥⌘J"), .snippets: ("Snippets", 1, "⌘;"),
        .copyURL: ("Copy URL", 2, "⇧⌘C"), .copyMarkdown: ("Copy Markdown Link", 2, "⌥⇧⌘C"), .savePage: ("Save Page As", 2, ""),
        .savePDF: ("Export as PDF", 2, ""), .printPage: ("Print", 2, "⌘P"), .inspector: ("Web Inspector", 2, "⌥⌘I"),
        .source: ("View Source", 2, "⌥⌘U"), .color: ("Pick Color from Screen", 2, "⌃⌘C"),
        .toggleSidebar: ("Toggle Sidebar", 3, "⌘S"), .focusMode: ("Focus Mode", 3, "⇧⌘F"), .keepOnTop: ("Keep on Top", 3, ""),
        .history: ("Show History", 3, "⌘Y"), .archive: ("Show Archived Tabs", 3, "⌥⌘A"), .bookmarks: ("Show Bookmarks", 3, "⇧⌘B"),
        .addBookmark: ("Bookmark This Page", 3, "⇧⌘D"), .settings: ("Settings", 3, "⌘,"),
        .askAgent: ("Ask Agent", 4, "⌘J"), .askAgentFloating: ("Ask Agent in Floating Window", 4, "⇧⌘J"), .stopAgent: ("Stop Agent", 4, "⇧⌘."),
        .newLittle: ("New Little Window", 5, "⌥⌘N"), .showBlue: ("Show or Hide Blue", 5, ""),
    ]

    var title: String { named(Self.table[self]!.title) }
    var group: String { Self.groups[Self.table[self]!.group] }
    var standard: String { Self.table[self]!.keys }
}

@Observable @MainActor
final class Shortcuts {
    static let shared = Shortcuts()
    private static let key = "shortcuts"
    /// Changed ones only; "" = none.
    private(set) var custom = UserDefaults.standard.dictionary(forKey: Shortcuts.key) as? [String: String] ?? [:]

    subscript(_ c: Command) -> String { custom[c.rawValue] ?? c.standard }

    /// nil = back to the standard keys.
    func set(_ c: Command, _ keys: String?) {
        custom[c.rawValue] = keys == c.standard ? nil : keys
        save()
    }

    func resetAll() { custom = [:]; save() }

    private func save() {
        UserDefaults.standard.set(custom, forKey: Self.key)
        GlobalHotKey.refresh()
    }

    /// Who has these keys already.
    func owner(of keys: String, besides c: Command) -> Command? { Command.allCases.first { $0 != c && self[$0] == keys } }

    /// macOS's own and the ones that never change.
    static let taken: Set<String> = Set(["⌘Q", "⌘H", "⌥⌘H", "⌘M", "⌘C", "⌘V", "⌘X", "⌘A", "⌘Z", "⇧⌘Z", "⌘⇥", "⌘␣"] + (1...9).map { "⌘\($0)" })

    /// The help text of a button that does the same, for `KeyTip`: "Capture, ⇧⌘2".
    func tip(_ c: Command, _ title: String? = nil) -> String {
        let t = title ?? c.title
        return self[c].isEmpty ? t : t + ", " + self[c]
    }
}

/// "⇧⌘T" ⇄ SwiftUI's shortcut, a key press, and a Carbon hot key.
enum Keys {
    private static let mods: [(Character, SwiftUI.EventModifiers, NSEvent.ModifierFlags, Int)] = [
        ("⌃", .control, .control, controlKey), ("⌥", .option, .option, optionKey), ("⇧", .shift, .shift, shiftKey), ("⌘", .command, .command, cmdKey)]
    private static let named: [(Character, KeyEquivalent, Int)] = [
        ("⇥", .tab, kVK_Tab), ("↩", .return, kVK_Return), ("␣", .space, kVK_Space), ("⌫", .delete, kVK_Delete), ("⎋", .escape, kVK_Escape),
        ("↑", .upArrow, kVK_UpArrow), ("↓", .downArrow, kVK_DownArrow), ("←", .leftArrow, kVK_LeftArrow), ("→", .rightArrow, kVK_RightArrow)]
    private static let functionKeys = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12]

    private static func split(_ s: String) -> (mods: [Character], key: String) {
        let m = s.prefix { c in s.count > 1 && mods.contains { $0.0 == c } }
        return (Array(m), String(s.dropFirst(m.count)))
    }

    static func shortcut(_ s: String) -> KeyboardShortcut? {
        let (m, key) = split(s)
        guard let c = key.first else { return nil }
        let flags = mods.filter { m.contains($0.0) }.reduce(into: SwiftUI.EventModifiers()) { $0.insert($1.1) }
        if key.count > 1, key.first == "F", let n = Int(key.dropFirst()) {
            return KeyboardShortcut(KeyEquivalent(Character(UnicodeScalar(NSF1FunctionKey + n - 1)!)), modifiers: flags)
        }
        return KeyboardShortcut(named.first { $0.0 == c }?.1 ?? KeyEquivalent(Character(key.lowercased())), modifiers: flags)
    }

    /// nil = not usable alone (a plain letter would stop typing).
    static func written(_ e: NSEvent) -> String? {
        let m = String(mods.filter { e.modifierFlags.contains($0.2) }.map(\.0)), code = Int(e.keyCode)
        if let n = functionKeys.firstIndex(of: code) { return m + "F\(n + 1)" }
        guard m.contains("⌘") || m.contains("⌃") || m.contains("⌥") else { return nil }
        if let k = named.first(where: { $0.2 == code }) { return m + String(k.0) }
        return letter(code).map { m + $0.uppercased() }
    }

    static func shown(_ key: String, _ flags: NSEvent.ModifierFlags) -> String { String(mods.filter { flags.contains($0.2) }.map(\.0)) + key.uppercased() }

    static func carbon(_ s: String) -> (code: UInt32, mods: UInt32)? {
        let (m, key) = split(s)
        guard !key.isEmpty else { return nil }
        let flags = mods.filter { m.contains($0.0) }.reduce(0) { $0 | $1.3 }
        let code = key.count > 1 ? Int(key.dropFirst()).map { functionKeys[$0 - 1] } : named.first { String($0.0) == key }?.2 ?? (0..<50).first { letter($0)?.uppercased() == key }
        return code.map { (UInt32($0), UInt32(flags)) }
    }

    /// The Latin letter on a key, whatever layout is on (⌘Е on a Russian one is ⌘T).
    private static func letter(_ code: Int) -> String? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let p = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(p).takeUnretainedValue() as Data
        var dead: UInt32 = 0, n = 0, chars = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes {
            UCKeyTranslate($0.bindMemory(to: UCKeyboardLayout.self).baseAddress!, UInt16(code), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                           OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &n, &chars)
        }
        let s = String(utf16CodeUnits: chars, count: n)
        return status == noErr && !s.isEmpty && s.unicodeScalars.allSatisfy { $0.value > 32 && $0.value < 127 } ? s : nil
    }
}

extension View {
    @MainActor func shortcut(_ c: Command) -> some View { keyboardShortcut(Keys.shortcut(Shortcuts.shared[c])) }
}

/// Keys that work in any app: a Little window (while its switch is on) and showing Blue.
@MainActor
enum GlobalHotKey {
    private static var refs: [EventHotKeyRef] = []
    private static let actions: [(Command, @MainActor () -> Void)] = [
        (.newLittle, { if let b = Agent.browser { Little.open(nil, browser: b) } }),
        (.showBlue, { if NSApp.isActive { NSApp.hide(nil) } else { NSApp.unhide(nil); Agent.browser?.raise() } }),
    ]

    static func start() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            let i = Int(id.id)
            DispatchQueue.main.async { MainActor.assumeIsolated { GlobalHotKey.actions[i].1() } }
            return noErr
        }, 1, &spec, nil, nil)
        refresh()
    }

    static func refresh() {
        refs.forEach { UnregisterEventHotKey($0) }
        refs = []
        guard Agent.browser != nil else { return } // tests
        for (i, (command, _)) in actions.enumerated() where command != .newLittle || Prefs.littleFromAnyApp {
            guard let k = Keys.carbon(Shortcuts.shared[command]) else { continue }
            var ref: EventHotKeyRef?
            RegisterEventHotKey(k.code, k.mods, EventHotKeyID(signature: OSType(0x5353_484B), id: UInt32(i)), GetApplicationEventTarget(), 0, &ref) // 'SSHK'
            if let ref { refs.append(ref) }
        }
    }
}

// MARK: Settings → Shortcuts

/// Shows a command's keys; a click records new ones. Esc leaves them, ⌫ removes them.
struct ShortcutRecorder: View {
    let command: Command
    @State private var shortcuts = Shortcuts.shared

    var body: some View {
        KeyRecorder(title: command.title, keys: shortcuts[command], standard: shortcuts.custom[command.rawValue] == nil ? nil : command.standard) { keys in
            var was: String?
            if let keys, !keys.isEmpty {
                if let other = shortcuts.owner(of: keys, besides: command) { shortcuts.set(other, ""); was = other.title }
                if let other = TextCommands.owner(of: keys) { TextCommands.all = TextCommands.all.map { var c = $0; if c.id == other.id { c.keys = nil }; return c }; was = other.name }
            }
            shortcuts.set(command, keys)
            return was
        }
    }
}

struct KeyRecorder: View {
    let title: String, keys: String
    /// What the button beside it goes back to; nil = nothing was changed.
    var standard: String?
    /// nil = the standard ones, "" = none. Answers with who had them before.
    let set: (String?) -> String?
    @State private var monitor: Any?
    @State private var problem: String?

    var body: some View {
        HStack(spacing: 8) {
            if let problem { Text(problem).font(.caption).foregroundStyle(.orange) }
            if monitor == nil, let standard {
                Button { _ = set(nil); problem = nil } label: { Icon("arrow-u-up-left", size: 13) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).tip(L("Back to \(standard.isEmpty ? "none" : standard)")).accessibilityLabel("Reset")
            }
            Button { if monitor == nil { record() } else { stop() } } label: {
                Text(monitor != nil ? L("Type keys…") : keys.isEmpty ? L("Add") : keys)
                    .foregroundStyle(monitor != nil ? AnyShapeStyle(Color.accentColor) : keys.isEmpty ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                    .frame(minWidth: 56)
            }
            .accessibilityLabel("\(title), \(keys.isEmpty ? "no shortcut" : keys)")
        }
        .onDisappear(perform: stop)
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    private func record() {
        problem = nil
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { e in
            MainActor.assumeIsolated {
                if e.type == .leftMouseDown { DispatchQueue.main.async { stop() }; return }
                let bare = e.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
                if bare, e.keyCode == UInt16(kVK_Escape) { stop(); return }
                if bare, e.keyCode == UInt16(kVK_Delete) { _ = set(""); stop(); return }
                guard let keys = Keys.written(e) else { problem = L("Add ⌘, ⌥ or ⌃"); return }
                if Shortcuts.taken.contains(keys) { problem = L("\(keys) is taken"); return }
                if let other = set(keys) { problem = L("Was “\(other)”") }
                stop()
            }
            return e.type == .keyDown ? nil : e
        }
    }
}

struct ShortcutsSettings: View {
    @State private var shortcuts = Shortcuts.shared
    @State private var query = ""

    var body: some View {
        let q = query.lowercased()
        Form {
            Section {
                TextField("Search", text: $query, prompt: Text("Name or keys, like ⌘T").foregroundStyle(.tertiary)).labelsHidden()
            }
            ForEach(Command.groups, id: \.self) { group in
                let shown = Command.allCases.filter { $0.group == group && (q.isEmpty || $0.title.lowercased().contains(q) || shortcuts[$0].lowercased().contains(q)) }
                if !shown.isEmpty {
                    Section(named(group)) {
                        ForEach(shown) { c in LabeledContent(c.title) { ShortcutRecorder(command: c) } }
                        if group == "Tabs", q.isEmpty { LabeledContent("Go to Tab 1–8, Last Tab") { Text("⌘1 – ⌘9").foregroundStyle(.secondary) } }
                    }
                }
            }
            Section {
                HStack {
                    Text("Click keys to change them, ⌫ removes them, Esc leaves them.").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Reset All") { shortcuts.resetAll() }.disabled(shortcuts.custom.isEmpty)
                }
            }
        }
        .formStyle(.grouped)
    }
}
