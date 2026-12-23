import AppKit
import Carbon.HIToolbox
import WebKit

// Real mouse and keyboard events for agents, handed straight to the web view: pages see trusted input (menus,
// popups and editors that ignore `el.click()` work), while the user's own pointer and focus stay where they are.

@MainActor
enum Input {
    enum Mouse { case move, click }
    /// These events are an agent's, not the user's.
    private(set) static var sending = false

    /// `x`,`y` in the page's CSS pixels; `width` is the page's innerWidth, so page zoom is accounted for.
    static func mouse(_ kind: Mouse, _ view: WKWebView, x: Double, y: Double, width: Double) {
        guard let window = view.window, width > 0, !Task.isCancelled else { return }
        sending = true
        defer { sending = false }
        let scale = view.bounds.width / width
        let point = view.convert(NSPoint(x: x * scale, y: y * scale), to: nil)
        func event(_ type: NSEvent.EventType, _ clicks: Int) -> NSEvent? {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: type == .leftMouseDown ? 1 : 0)
        }
        if let e = event(.mouseMoved, 0) { view.mouseMoved(with: e) }
        guard kind == .click, let down = event(.leftMouseDown, 1), let up = event(.leftMouseUp, 1) else { return }
        view.mouseDown(with: down)
        view.mouseUp(with: up)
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

    /// Where a control is: its frame (nil = the page itself) and its ref there.
    static func locate(_ t: Tab, _ target: String, field: Bool = false) async throws -> (frame: Frame?, ref: String) {
        if let m = target.wholeMatch(of: /(f\d+)?e\d+/) {
            guard let tag = m.1 else { return (nil, target) }
            guard let f = await frames(t).first(where: { $0.tag == tag }) else { throw AgentError("\(target) is no longer on the page; take a snapshot") }
            return (f, target)
        }
        // Pages go on building themselves after they become readable: a control that isn't there yet
        // (or a field that is still only its button) gets a moment.
        let deadline = Date.now + 2.5
        var found = [(Frame?, String)]()
        while true {
            // The page itself wins; frames are searched only when it has no such control.
            var right = false
            found = []
            for f in [nil] + (await frames(t)).map(Optional.some) {
                guard let hit = (try? await page(t, "return seek(name, field)", ["name": target, "field": field], in: f)) as? [String: Any],
                      let refs = hit["refs"] as? [String], !refs.isEmpty else { continue }
                found += refs.map { (f, $0) }
                right = right || hit["right"] as? Bool == true
                if f == nil { break }
            }
            if !found.isEmpty, right || !field { break }
            guard Date.now < deadline, t.dialog == nil else { break }
            try await Task.sleep(for: .milliseconds(80))
        }
        guard let first = found.first else { throw AgentError("no control named “\(target)”; take a snapshot") }
        guard found.count == 1 else {
            var lines: [String] = []
            for (f, r) in found.prefix(8) { lines.append((try? await page(t, "return line(find(ref))", ["ref": r], in: f)) as? String ?? r) }
            throw AgentError("“\(target)” fits \(found.count) controls, use a ref: " + lines.joined(separator: "; "))
        }
        return (first.0, first.1)
    }

    // MARK: Pointer

    /// Brings the control into view, checks nothing lies over it, and moves or clicks there.
    static func point(_ t: Tab, _ kind: Input.Mouse, _ frame: Frame?, _ ref: String) async throws {
        // Something passing over it (a closing menu, a fading overlay) gets a second to go.
        var aimed: [String: Any]?
        for attempt in 0..<10 {
            aimed = try await page(t, "return aim(find(ref), kind)", ["ref": ref, "kind": kind == .click ? "click" : "move"], in: frame) as? [String: Any]
            guard aimed?["covered"] as? Bool == true, attempt < 9 else { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        guard let spot = aimed else { return }
        if let why = spot["refuse"] as? String { throw AgentError(why) }
        guard spot["script"] as? Bool != true, var x = spot["x"] as? Double, var y = spot["y"] as? Double, var width = spot["w"] as? Double else {
            if kind == .click { _ = try await page(t, "find(ref).click()", ["ref": ref], in: frame) } // nothing to point at (0 × 0, hidden input)
            return
        }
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
        Input.mouse(kind, t.webView, x: x, y: y, width: width)
        guard kind == .click else { return }
        // The event crosses to the page's process. If no click arrived there, it's safe to click by script instead.
        for _ in 0..<20 {
            if t.dialog != nil { return }
            guard let landed = try? await page(t, "return S.landed", in: frame) as? Bool else { return } // the page is already leaving
            if landed { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        _ = try? await page(t, "find(ref).click()", ["ref": ref], in: frame)
    }
}
