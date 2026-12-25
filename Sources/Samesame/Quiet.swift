import AppKit

/// Started for an agent while Blue was closed: no window, nothing in the Dock, and none of the user's own pages, routines or watches wake.
/// It ends when the user comes to Blue; when nobody has needed it for half an hour, Blue closes itself.
@MainActor
enum Quiet {
    /// How `blue mcp` and the command start it.
    nonisolated static let flag = "--quiet"
    private(set) static var on = CommandLine.arguments.contains(flag)
    static let idle: TimeInterval = 30 * 60

    /// SwiftUI's way to the main window, which hasn't been there to hand it over.
    static var openMain: () -> Void = {}
    /// Agents' calls under way, and when the last one ended.
    private static var calls = 0, used = Date.now

    static func call<T>(_ work: () async -> T) async -> T {
        calls += 1
        defer { calls -= 1; used = .now }
        return await work()
    }

    /// An agent waits for the user: Blue is in the Dock from here on, where a click opens it.
    static func knock() { if on { NSApp.setActivationPolicy(.regular) } }

    /// The user came: from here on it is Blue as always.
    static func end(_ browser: Browser?) {
        guard on else { return }
        on = false
        NSApp.setActivationPolicy(.regular)
        guard let browser else { return }
        for w in browser.store.windows { if let t = w.selected { w.shown(t).forEach { $0.loadIfNeeded() } } }
        openMain()
        browser.wakeKept()
    }

    /// Nothing under way and nobody asked anything for a while.
    static func isDone(_ browser: Browser, now: Date = .now) -> Bool {
        calls == 0 && now.timeIntervalSince(used) > idle && !browser.agentsWorking && browser.agentApprovals.isEmpty && browser.handoffs.isEmpty
            && !browser.tasks.contains(where: \.running) && !browser.downloads.contains(where: \.running)
    }
}
