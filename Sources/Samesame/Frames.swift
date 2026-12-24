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
        isPlaying = media.values.contains(where: \.audible) // Mute Tab leaves the page's own switches alone, so a muted tab stays in the sidebar's player
        if isPlaying, !before { pausedByUs = false }
        hasMedia = media.values.contains(where: \.started)
    }

    /// A new page: what the old one played is over.
    func forgetMedia() {
        media = [:]
        typed = []
        drafts = []
        docs = []
        isPlaying = false
        hasMedia = false
        pausedByUs = false
    }

    /// The frame to press play and pause in: the one that plays, else one that did. nil = the page itself.
    var mediaFrame: WKFrameInfo? {
        let all = media.values
        return (all.first(where: \.audible) ?? all.first(where: \.playing) ?? all.first { $0.started && $0.info.isMainFrame } ?? all.first(where: \.started))?.info
    }

    /// WebKit silences the whole page (SPI, so checked first). A call's voices come from an AudioContext, with no
    /// video or audio to mute, and the user's own picture in it, muted by the site, has to stay so afterwards.
    func applyMute() { if isLoaded { Self.setMuted(webView, muted || isSiteMuted) } }

    /// The tab is closed. Its page goes on playing until WebKit lets go of it, which can take seconds: one asked whether it may leave is held that long.
    func silence() {
        guard isLoaded else { return }
        Self.setMuted(webView, true)
        webView.setAllMediaPlaybackSuspended(true)
    }

    static func setMuted(_ webView: WKWebView, _ muted: Bool) {
        let set = NSSelectorFromString("_setPageMuted:")
        guard webView.responds(to: set), webView.responds(to: NSSelectorFromString("_mediaMutedState")) else { return }
        let sound: UInt = 1, recording: UInt = 2 // _WKMediaAudioMuted, _WKMediaCaptureDevicesMuted; then comes the screen
        let was = webView.value(forKey: "mediaMutedState") as? UInt ?? 0, now = was & ~sound
        guard (was != now) != muted else { return }
        // The microphone and the camera have one bit here. With one of them held back (Recording.swift) both are for a moment, never none.
        let voice = webView.microphoneCaptureState, picture = webView.cameraCaptureState, held = voice == .muted || picture == .muted
        typealias Setter = @convention(c) (NSObject, Selector, UInt) -> Void
        unsafeBitCast(webView.method(for: set), to: Setter.self)(webView, set, (muted ? sound : 0) | now | (held ? recording : 0))
        guard held else { return }
        if voice == .active { webView.setMicrophoneCaptureState(.active) }
        if picture == .active { webView.setCameraCaptureState(.active) }
    }

    /// Someone is talking, or could be: putting this page to sleep would hang up. `isPlaying` doesn't know about
    /// calls, for the same reason Mute Tab didn't.
    var inCall: Bool {
        guard isLoaded else { return false }
        if webView.microphoneCaptureState != .none || webView.cameraCaptureState != .none { return true }
        return webView.responds(to: NSSelectorFromString("_isPlayingAudio")) && webView.value(forKey: "_isPlayingAudio") as? Bool == true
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
