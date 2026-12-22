import WebKit

// Sound and selected text live in embedded frames too (a YouTube player in an article, an editor in a frame).

/// What one frame of a page plays: as `Web.mediaJS` reports it.
struct FrameMedia {
    let info: WKFrameInfo
    var audible = false, started = false, playing = false
}

extension Tab {
    /// A frame said what it plays; the tab plays when any of them does.
    func heard(_ id: String, _ m: FrameMedia) {
        media[id] = m
        if m.playing || m.audible { FloatingVideo.prepare() }
        let before = isPlaying
        isPlaying = media.values.contains { $0.audible || muted && $0.playing } // muted here: still playing, and still in the sidebar's player
        if isPlaying, !before { pausedByUs = false }
        hasMedia = media.values.contains(where: \.started)
        if muted, m.audible { mute(in: m.info) } // a frame or a page that came after Mute Tab
    }

    /// A new page: what the old one played is over.
    func forgetMedia() {
        media = [:]
        typed = []
        isPlaying = false
        hasMedia = false
        pausedByUs = false
    }

    /// The frame to press play and pause in: the one that plays, else one that did. nil = the page itself.
    var mediaFrame: WKFrameInfo? {
        let all = media.values
        return (all.first(where: \.audible) ?? all.first(where: \.playing) ?? all.first { $0.started && $0.info.isMainFrame } ?? all.first(where: \.started))?.info
    }

    func applyMute() {
        mute(in: nil)
        for m in media.values where !m.info.isMainFrame { mute(in: m.info) }
    }

    private func mute(in frame: WKFrameInfo?) {
        Task { _ = try? await webView.callAsyncJavaScript("""
            window.__ssMuted = muted;
            const apply = () => document.querySelectorAll('video,audio').forEach(m => m.muted = window.__ssMuted);
            apply();
            if (!window.__ssMuteObserver) {
              window.__ssMuteObserver = new MutationObserver(apply);
              window.__ssMuteObserver.observe(document.documentElement, { childList: true, subtree: true });
            }
            """, arguments: ["muted": muted], in: frame, contentWorld: .page) }
    }

    /// Every frame below the top one. WebKit's frame tree is SPI, so its presence is checked; without it there are none.
    func frameInfos() async -> [WKFrameInfo] {
        let get = NSSelectorFromString("_frames:"), webView = webView
        guard webView.responds(to: get) else { return [] }
        return await withCheckedContinuation { c in
            let done: @convention(block) (NSObject?) -> Void = { root in
                var out: [WKFrameInfo] = []
                func walk(_ node: NSObject) {
                    if let i = node.value(forKey: "info") as? WKFrameInfo, !i.isMainFrame { out.append(i) }
                    for child in node.value(forKey: "childFrames") as? [NSObject] ?? [] where out.count < 40 { walk(child) }
                }
                if let root { walk(root) }
                c.resume(returning: out)
            }
            typealias Get = @convention(c) (NSObject, Selector, Any) -> Void
            unsafeBitCast(webView.method(for: get), to: Get.self)(webView, get, done)
        }
    }
}
