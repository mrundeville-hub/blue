import AppKit
import Carbon.HIToolbox
import WebKit

// Real mouse and keyboard events for agents, handed straight to the web view: pages see trusted input (menus,
// popups and editors that ignore `el.click()` work), while the user's own pointer and focus stay where they are.

@MainActor
enum Input {
    enum Mouse {
        case move, click(Press = Press())
        /// Files let go over it.
        case drop([URL])
    }
    /// What kind of click: "double", "right", "shift", "cmd", also together: "cmd+shift".
    struct Press {
        var right = false, double = false, flags: NSEvent.ModifierFlags = []
        var isPlain: Bool { !right && !double && flags.isEmpty }

        init() {}
        init(_ how: String) throws {
            for p in how.lowercased().split(whereSeparator: { $0 == "+" || $0 == " " }) {
                switch p {
                case "left", "single", "click": break
                case "right": right = true
                case "double": double = true
                case "cmd", "command", "meta": flags.insert(.command)
                case "shift": flags.insert(.shift)
                case "alt", "option": flags.insert(.option)
                default: throw AgentError("how: double, right, shift, cmd or alt, also together: “cmd+shift”")
                }
            }
        }
    }
    /// These events are an agent's, not the user's.
    private(set) static var sending = false

    /// `x`,`y` in the page's CSS pixels; `width` is the page's innerWidth, so page zoom is accounted for.
    static func mouse(_ kind: Mouse, _ view: WKWebView, x: Double, y: Double, width: Double) {
        guard view.window != nil, width > 0, !Task.isCancelled else { return }
        let p = point(view, x: x, y: y, width: width)
        send(.mouseMoved, view, at: p)
        guard case .click(let press) = kind else { return }
        for n in press.double ? [1, 2] : [1] {
            send(press.right ? .rightMouseDown : .leftMouseDown, view, at: p, press.flags, count: n)
            send(press.right ? .rightMouseUp : .leftMouseUp, view, at: p, press.flags, count: n)
        }
    }

    /// The page's pixels → the window's.
    static func point(_ view: WKWebView, x: Double, y: Double, width: Double) -> NSPoint {
        let scale = view.bounds.width / width
        return view.convert(NSPoint(x: x * scale, y: y * scale), to: nil)
    }

    static func send(_ type: NSEvent.EventType, _ view: WKWebView, at p: NSPoint, _ flags: NSEvent.ModifierFlags = [], count: Int = 1) {
        let down = [.leftMouseDown, .leftMouseDragged, .rightMouseDown].contains(type), right = type == .rightMouseDown
        guard let window = view.window, let e = NSEvent.mouseEvent(with: type, location: p, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                                   context: nil, eventNumber: 0, clickCount: type == .mouseMoved ? 0 : count, pressure: down ? 1 : 0) else { return }
        _ = buttons
        (sending, held) = (true, right ? 2 : down ? 1 : 0)
        defer { (sending, held) = (false, 0) }
        switch type {
        case .leftMouseDown: view.mouseDown(with: e)
        case .leftMouseDragged: view.mouseDragged(with: e)
        case .leftMouseUp: view.mouseUp(with: e)
        case .rightMouseDown: view.rightMouseDown(with: e)
        case .rightMouseUp: view.rightMouseUp(with: e)
        default: // `mouseMoved` of a web view hears only its own tracking area
            let move = NSSelectorFromString("_simulateMouseMove:")
            if view.responds(to: move) { view.perform(move, with: e) } else { view.mouseMoved(with: e) }
        }
    }

    /// WebKit doesn't take the pressed button from the event but asks the Mac about the user's own: pages would see a drag with no button down.
    /// So while one of these events is handed over, and only then, the answer is the agent's.
    nonisolated(unsafe) private static var held = 0
    private static let buttons: Void = {
        let get = #selector(getter: NSEvent.pressedMouseButtons)
        guard let m = class_getClassMethod(NSEvent.self, get) else { return }
        typealias Get = @convention(c) (AnyClass, Selector) -> Int
        let own = unsafeBitCast(method_getImplementation(m), to: Get.self)
        let mine: @convention(block) (AnyClass) -> Int = { held != 0 && Thread.isMainThread ? held : own($0, get) }
        method_setImplementation(m, imp_implementationWithBlock(mine))
    }()

    /// Files dropped at a point; false = the page doesn't take them there.
    static func drop(_ files: [URL], _ view: WKWebView, x: Double, y: Double, width: Double) async -> Bool {
        guard view.window != nil, width > 0 else { return false }
        let board = NSPasteboard.withUniqueName() // the user's own stay as they are
        board.writeObjects(files as [NSURL])
        defer { Task { try? await Task.sleep(for: .seconds(5)); board.releaseGlobally() } } // the page reads it in its own time
        let drag = PageDrag(view, board, at: point(view, x: x, y: y, width: width))
        return await !drag.over().isEmpty && drag.drop()
    }

    private static let named: [String: (Int, String)] = [
        "enter": (kVK_Return, "\r"), "return": (kVK_Return, "\r"), "escape": (kVK_Escape, "\u{1b}"), "esc": (kVK_Escape, "\u{1b}"),
        "tab": (kVK_Tab, "\t"), "space": (kVK_Space, " "), "backspace": (kVK_Delete, "\u{7f}"), "delete": (kVK_ForwardDelete, "\u{F728}"),
        "arrowup": (kVK_UpArrow, "\u{F700}"), "arrowdown": (kVK_DownArrow, "\u{F701}"), "arrowleft": (kVK_LeftArrow, "\u{F702}"), "arrowright": (kVK_RightArrow, "\u{F703}"),
        "up": (kVK_UpArrow, "\u{F700}"), "down": (kVK_DownArrow, "\u{F701}"), "left": (kVK_LeftArrow, "\u{F702}"), "right": (kVK_RightArrow, "\u{F703}"),
        "home": (kVK_Home, "\u{F729}"), "end": (kVK_End, "\u{F72B}"), "pageup": (kVK_PageUp, "\u{F72C}"), "pagedown": (kVK_PageDown, "\u{F72D}"),
    ]
    private static let letters: [Character: Int] = [
        "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D, "e": kVK_ANSI_E, "f": kVK_ANSI_F, "g": kVK_ANSI_G, "h": kVK_ANSI_H, "i": kVK_ANSI_I,
        "j": kVK_ANSI_J, "k": kVK_ANSI_K, "l": kVK_ANSI_L, "m": kVK_ANSI_M, "n": kVK_ANSI_N, "o": kVK_ANSI_O, "p": kVK_ANSI_P, "q": kVK_ANSI_Q, "r": kVK_ANSI_R,
        "s": kVK_ANSI_S, "t": kVK_ANSI_T, "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X, "y": kVK_ANSI_Y, "z": kVK_ANSI_Z, "/": kVK_ANSI_Slash,
    ]

    /// "Enter", "ArrowDown", "shift+Tab", "cmd+a", or one character.
    static func parse(_ key: String) throws -> (code: Int, text: String, flags: NSEvent.ModifierFlags) {
        var parts = key.count == 1 ? [key] : key.split(separator: "+").map(String.init)
        let last = parts.popLast() ?? ""
        var flags: NSEvent.ModifierFlags = []
        for p in parts {
            switch p.lowercased() {
            case "cmd", "command", "meta": flags.insert(.command)
            case "shift": flags.insert(.shift)
            case "alt", "option": flags.insert(.option)
            case "ctrl", "control": flags.insert(.control)
            default: throw AgentError("unknown modifier \(p)")
            }
        }
        if let (code, text) = named[last.lowercased()] { return (code, text, flags) }
        guard last.count == 1, let c = last.lowercased().first else { throw AgentError("unknown key \(key): use Enter, Escape, Tab, ArrowDown, cmd+a or one character") }
        // Enter and Delete have names; as raw characters they would slip past the question what the key does.
        guard c.unicodeScalars.allSatisfy({ ![.control, .privateUse, .lineSeparator, .paragraphSeparator, .format].contains($0.properties.generalCategory) }) else { throw AgentError("name the key: Enter, Escape, Tab, Delete") }
        return (letters[c] ?? 0, last, flags)
    }

    static func press(_ key: String, _ view: WKWebView) throws {
        let (code, text, flags) = try parse(key)
        try Task.checkCancellation()
        guard let window = view.window else { return }
        sending = true
        defer { sending = false }
        window.makeFirstResponder(view)
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                           context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: UInt16(code)) else { return }
            if type == .keyUp { view.keyUp(with: e) } else if !flags.contains(.command) || !view.performKeyEquivalent(with: e) { view.keyDown(with: e) }
        }
    }
}

/// A drag inside one page that the user's pointer knows nothing of: this is what macOS would tell the web view about it.
@MainActor
final class PageDrag: NSObject, @MainActor NSDraggingInfo {
    private let view: WKWebView
    let draggingPasteboard: NSPasteboard
    var draggingLocation: NSPoint
    let draggingSource: Any?, draggingSourceOperationMask: NSDragOperation
    private var entered = false

    init(_ view: WKWebView, _ board: NSPasteboard, at: NSPoint, from source: Any? = nil, _ mask: NSDragOperation = .every) {
        (self.view, draggingPasteboard, draggingLocation, draggingSource, draggingSourceOperationMask) = (view, board, at, source, mask)
    }

    func move(to p: NSPoint) {
        draggingLocation = p
        _ = entered ? view.draggingUpdated(self) : view.draggingEntered(self)
        entered = true
    }

    /// Stays at a point until the page has said whether it takes this here: its answer to one step comes with a later one.
    func over() async -> NSDragOperation {
        for _ in 0..<10 {
            move(to: draggingLocation)
            try? await Task.sleep(for: .milliseconds(30))
        }
        return view.draggingUpdated(self)
    }

    func drop() -> Bool { view.prepareForDragOperation(self) && view.performDragOperation(self) }

    var draggingDestinationWindow: NSWindow? { view.window }
    var draggedImageLocation: NSPoint { draggingLocation }
    var draggedImage: NSImage? { nil }
    var draggingSequenceNumber: Int { ObjectIdentifier(self).hashValue }
    var draggingFormation = NSDraggingFormation.default, animatesToDestination = false, numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func resetSpringLoading() {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
}

/// A confirm() or prompt() waiting in a tab an agent works in: the page is frozen until it's answered.
@MainActor
final class PageDialog {
    let message: String, isPrompt: Bool
    private var answered: CheckedContinuation<String?, Never>?

    init(_ message: String, isPrompt: Bool) { (self.message, self.isPrompt) = (message, isPrompt) }

    /// nil = cancelled. Nobody answers for a minute: cancelled, so the page isn't stuck for good.
    func wait() async -> String? {
        await withCheckedContinuation { c in
            answered = c
            Task { try? await Task.sleep(for: .seconds(60)); answer(nil) }
        }
    }

    func answer(_ text: String?) { answered?.resume(returning: text); answered = nil }
}

extension Agent {
    // MARK: Frames

    /// Every frame below the top one that can be seen and used (ads and trackers are mostly 0 or 1 pixel).
    static func frames(_ t: Tab) async -> [Frame] {
        var out: [Frame] = []
        for info in await t.frameInfos() where !isClosed(info.securityOrigin.host) {
            t.frameCount += 1 // a frame that already has a tag keeps it
            guard let s = try? await page(t, "return frameState()", in: Frame(info: info, tag: "f\(t.frameCount)", path: [])) as? [String: Any],
                  s["usable"] as? Bool == true, let tag = s["tag"] as? String, let path = s["path"] as? [Int] else { continue }
            out.append(Frame(info: info, tag: tag, path: path))
        }
        return out
    }

    struct Frame { let info: WKFrameInfo, tag: String, path: [Int] }

    /// Where a control is: its frame (nil = the page itself) and its ref there. `anything`: else whatever says these words; `first`: of several the uppermost.
    static func locate(_ t: Tab, _ target: String, field: Bool = false, anything: Bool = false, first: Bool = false) async throws -> (frame: Frame?, ref: String) {
        if let m = target.wholeMatch(of: /(f\d+)?e\d+/) {
            guard let tag = m.1 else { return (nil, target) }
            guard let f = await frames(t).first(where: { $0.tag == tag }) else { throw AgentError("\(target) is no longer on the page; take a snapshot") }
            return (f, target)
        }
        let anything = anything && (t.agent || t.lent[session] == place(t) || mode == .rarely) // what a tab of the user's says is told after a yes
        // Pages go on building themselves after they become readable: a control that isn't there yet
        // (or a field that is still only its button) gets a moment.
        let deadline = Date.now + 2.5
        var found = [(Frame?, String)]()
        while true {
            // The page itself wins; frames are searched only when it has no such control.
            var right = false
            found = []
            for f in [nil] + (await frames(t)).map(Optional.some) {
                guard let hit = (try? await page(t, "const hit = seek(name, field); return hit.refs.length || !anything ? hit : seekWords(name)", ["name": target, "field": field, "anything": anything], in: f)) as? [String: Any],
                      let refs = hit["refs"] as? [String], !refs.isEmpty else { continue }
                found += refs.map { (f, $0) }
                right = right || hit["right"] as? Bool == true
                if f == nil { break }
            }
            if !found.isEmpty, right || !field { break }
            guard Date.now < deadline, t.dialog == nil else { break }
            try await Task.sleep(for: .milliseconds(80))
        }
        guard let top = found.first else { throw AgentError("no control named “\(target)”; take a snapshot") }
        guard first || found.count == 1 else {
            var lines: [String] = []
            for (f, r) in found.prefix(8) { lines.append((try? await page(t, "return line(find(ref))", ["ref": r], in: f)) as? String ?? r) }
            throw AgentError("“\(target)” fits \(found.count) controls, use a ref: " + lines.joined(separator: "; "))
        }
        return (top.0, top.1)
    }

    // MARK: Pointer

    /// A point the page library finds (`aim` and the like), in its frame's own pixels and in the page's. nil = there is nothing to point at.
    static func spot(_ t: Tab, _ frame: Frame?, _ find: String, _ args: [String: Any]) async throws -> (own: (x: Double, y: Double), top: (x: Double, y: Double, width: Double))? {
        // Something passing over it (a closing menu, a fading overlay) gets a second to go.
        var aimed: [String: Any]?
        for attempt in 0..<10 {
            aimed = try await page(t, find, args, in: frame) as? [String: Any]
            guard aimed?["covered"] as? Bool == true, attempt < 9 else { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        if let why = aimed?["refuse"] as? String { throw AgentError(why) }
        guard let aimed, aimed["script"] as? Bool != true, var x = aimed["x"] as? Double, var y = aimed["y"] as? Double, var width = aimed["w"] as? Double else { return nil }
        let own = (x, y)
        // A frame's own coordinates → the page's: add where each frame sits in the one around it.
        if let frame {
            let all = await frames(t)
            for depth in stride(from: frame.path.count - 1, through: 0, by: -1) {
                let outer = depth == 0 ? nil : all.first { $0.path == Array(frame.path.prefix(depth)) }
                guard let at = try await page(t, "return holder(index, x, y)", ["index": frame.path[depth], "x": x, "y": y], in: outer) as? [String: Any],
                      let ox = at["x"] as? Double, let oy = at["y"] as? Double, let w = at["w"] as? Double else { throw AgentError("can't reach the frame this control is in") }
                if let why = at["refuse"] as? String { throw AgentError(why) }
                (x, y, width) = (ox, oy, w)
            }
        }
        return (own, (x, y, width))
    }

    /// Brings the control into view, checks nothing lies over it, and moves, clicks or drops there. false = it doesn't take what was dropped.
    @discardableResult static func point(_ t: Tab, _ kind: Input.Mouse, _ frame: Frame?, _ ref: String) async throws -> Bool {
        var press: Input.Press?
        if case .click(let p) = kind { press = p }
        let click = press != nil
        guard let (x, y, width) = try await spot(t, frame, "return aim(find(ref), kind)", ["ref": ref, "kind": click ? "click" : "move"])?.top else {
            guard press?.isPlain != false else { throw AgentError("there is nothing of it to point at") }
            if click { _ = try await page(t, "find(ref).click()", ["ref": ref], in: frame) } // nothing to point at (0 × 0, hidden input)
            return click
        }
        if case .drop(let files) = kind { return await Input.drop(files, t.webView, x: x, y: y, width: width) }
        t.menuless = press?.right == true
        Input.mouse(kind, t.webView, x: x, y: y, width: width)
        guard click, press?.isPlain == true else { return true }
        // The event crosses to the page's process. If no click arrived there, it's safe to click by script instead.
        for _ in 0..<20 {
            if t.dialog != nil { return true }
            guard let landed = try? await page(t, "return S.landed", in: frame) as? Bool else { return true } // the page is already leaving
            if landed { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        _ = try? await page(t, "find(ref).click()", ["ref": ref], in: frame)
        return true
    }

    // MARK: A point of the screenshot

    /// The screenshot's width in pixels; its numbers are what `at` means.
    static func shotWidth(_ t: Tab) -> Double { min(1280, t.webView.bounds.width) }

    /// What lies at a point of the screenshot: the control there, or whatever is, in its frame, and the point in the page's pixels.
    static func under(_ t: Tab, _ at: String) async throws -> (frame: Frame?, ref: String, x: Double, y: Double, width: Double) {
        let n = at.split(whereSeparator: { $0 == "," || $0 == " " }).compactMap { Double($0) }
        guard n.count == 2 else { throw AgentError("at: “x,y” in the pixels of the last screenshot") }
        guard let width = try await page(t, "return innerWidth") as? Double, width > 0 else { throw AgentError("the page isn't ready") }
        let k = width / shotWidth(t), (px, py) = (n[0] * k, n[1] * k)
        var (x, y) = (px, py), frame: Frame?
        while true {
            guard let hit = try await page(t, "return under(x, y)", ["x": x, "y": y], in: frame) as? [String: Any] else { throw AgentError("there is nothing at \(at): look at a new screenshot") }
            if let why = hit["refuse"] as? String { throw AgentError(why) }
            if let ref = hit["ref"] as? String { return (frame, ref, px, py, width) }
            guard let i = hit["index"] as? Int, let ix = hit["x"] as? Double, let iy = hit["y"] as? Double else { throw AgentError("there is nothing at \(at): look at a new screenshot") }
            let path = (frame?.path ?? []) + [i]
            guard let inner = await frames(t).first(where: { $0.path == path }) else { throw AgentError("what is at \(at) belongs to a site that is closed to agents: leave it to the user") }
            (frame, x, y) = (inner, ix, iy)
        }
    }

    /// Clicks the point itself, if what the user or the rules said yes to is still there.
    static func point(_ t: Tab, at: String, _ ref: String, _ press: Input.Press) async throws -> Frame? {
        let now = try await under(t, at)
        guard now.ref == ref else { throw AgentError("The page changed under \(at). Look at a new screenshot.") }
        t.menuless = press.right
        Input.mouse(.click(press), t.webView, x: now.x, y: now.y, width: now.width)
        return now.frame
    }
}
