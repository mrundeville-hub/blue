import SwiftUI
import WebKit

// Coming back to a tab that slept feels like coming back to one that didn't. It falls asleep with a picture of its page, which
// is there at once when the tab is opened, until the page has drawn itself; and it wakes already while the pointer rests on it.
// Pictures are only in memory, never on the disk: they show what the pages showed.

extension Tab {
    /// `still`: whether it may sleep, asked again once the picture is taken.
    func sleep(still: @escaping @MainActor () -> Bool) {
        guard isLoaded, !agent, loadError == nil, !webView.isLoading, webView.window == nil, webView.bounds.width > 0 else { return unload() }
        guard !dozing else { return }
        dozing = true
        let view = webView
        func go(_ image: CGImage?) {
            guard dozing else { return }
            dozing = false
            guard owns(view), still() else { return }
            unload()
            guard let image, asleep != nil else { return }
            Task {
                let data = await Task.detached(priority: .utility) { Self.packed(image) }.value
                if !isLoaded, asleep != nil { picture = data }
            }
        }
        view.takeSnapshot(with: nil) { image, _ in go(image?.cgImage(forProposedRect: nil, context: nil, hints: nil)) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { if self.owns(view) { go(nil) } } // a page that hangs gives none
    }

    /// About 100 KB; the picture itself is 15 MB.
    nonisolated static func packed(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let to = CGImageDestinationCreateWithData(data, "public.heic" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(to, image, [kCGImageDestinationLossyCompressionQuality: 0.6] as CFDictionary)
        return CGImageDestinationFinalize(to) ? data as Data : nil
    }

    /// Before the page loads: its picture lies over it.
    func putCover() {
        guard let picture, let from = CGImageSourceCreateWithData(picture as CFData, nil), let image = CGImageSourceCreateImageAtIndex(from, 0, nil) else { return }
        cover = image
        let set = NSSelectorFromString("_setObservedRenderingProgressEvents:")
        if webView.responds(to: set) {
            typealias Set = @convention(c) (NSObject, Selector, UInt) -> Void
            unsafeBitCast(webView.method(for: set), to: Set.self)(webView, set, 1 << 1 | 1 << 3)
        }
        let view = webView
        Task { try? await Task.sleep(for: .seconds(10)); if owns(view) { liftCover() } } // a slow site: better its own blank page than one that doesn't answer
    }

    /// WebKit tells how far a page has drawn itself: 2 is the first words or pictures, 8 as much as there was when it fell asleep.
    @objc(_webView:renderingProgressDidChange:) func drew(_ webView: WKWebView, _ events: UInt) {
        guard cover != nil else { return }
        if events & 8 != 0 { return liftCover() }
        if events & 2 != 0 { Task { try? await Task.sleep(for: .milliseconds(700)); if owns(webView) { liftCover() } } }
    }

    /// With the next frame, so that there is never a blank one between the picture and the page.
    func liftCover() {
        guard cover != nil, isLoaded else { return cover = nil }
        let after = NSSelectorFromString("_doAfterNextPresentationUpdate:"), view = webView
        if view.window != nil, view.responds(to: after) {
            typealias After = @convention(c) (NSObject, Selector, @escaping @convention(block) () -> Void) -> Void
            unsafeBitCast(view.method(for: after), to: After.self)(view, after) { [weak self] in MainActor.assumeIsolated { if self?.owns(view) == true { self?.cover = nil } } }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in if self?.owns(view) == true { self?.cover = nil } }
        } else { cover = nil }
    }

    /// Loads, silent and out of sight. What isn't opened then goes back to sleep.
    func wakeAhead(size: CGSize?) {
        guard !isLoaded, !isInternal, !agent, url != nil else { return }
        loadIfNeeded()
        ahead = true
        if let size { webView.setFrameSize(size) }
        webView.setAllMediaPlaybackSuspended(true)
        let view = webView
        Task { try? await Task.sleep(for: .seconds(20)); if ahead, owns(view) { unload() } }
    }
}

extension Browser {
    /// Sites that never sleep are there from the start: one that isn't loaded can't notify of anything.
    func wakeKept() {
        for t in tabs where !t.isLoaded && !t.agent && Prefs.keepsAwake(t.url?.host()) {
            t.browser = self
            t.loadIfNeeded()
            if t.isLoaded, let size = selected.flatMap({ $0.isLoaded ? $0.webView.bounds.size : nil }) { t.webView.setFrameSize(size) }
        }
    }

    /// The pointer came to a tab in the sidebar, or left it.
    func pointing(at tab: Tab, _ on: Bool) {
        waking?.cancel()
        guard on, !tab.isLoaded, !EnergySaver.active else { return }
        waking = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120)) // not those it only passes over
            guard !Task.isCancelled, let self else { return }
            for t in tabs where t.ahead { t.unload() } // one at a time
            tab.browser = self
            tab.wakeAhead(size: selected.flatMap { $0.isLoaded ? $0.webView.bounds.size : nil })
        }
    }
}

/// The page as it was. It takes the clicks: they were meant for what is seen, not for what comes.
struct PageCover: View {
    let image: CGImage

    var body: some View {
        Color.clear.overlay(alignment: .top) { Image(decorative: image, scale: 2).resizable().aspectRatio(contentMode: .fill) }.clipped().contentShape(.rect)
    }
}
