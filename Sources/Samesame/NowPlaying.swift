import SwiftUI
import WebKit

// The small player at the foot of the sidebar, for whatever plays in a tab that isn't on screen: cover, title,
// artist; previous, pause and next under the pointer. What the site tells the system's own player (Media Session)
// is where the names, the cover and the track buttons come from.

/// What a page says it is playing.
struct Track: Equatable, Decodable {
    var title = "", artist = "", art = ""
    /// The page has its own previous / next. Without them the buttons jump 15 seconds.
    var previous = false, next = false
    /// Has a length to jump in (not a live stream).
    var seekable = false

    var cover: URL? { URL(string: art).flatMap { ["https", "http"].contains($0.scheme) ? $0 : nil } }

    /// In the page's world, before its scripts: keeps the track buttons a site registers, for ours to press.
    static let hookJS = """
    (() => {
      if (!window.MediaSession) return;
      const kept = {}, set = MediaSession.prototype.setActionHandler;
      MediaSession.prototype.setActionHandler = function (name, f) { set.call(this, name, f); kept[name] = f; };
      const main = () => { const ms = [...document.querySelectorAll('video,audio')]; return ms.find(m => !m.paused) || ms.find(m => m.currentTime > 0); };
      Object.defineProperty(window, '__ssMedia', { value: (press) => {
        const m = main();
        if (press) {
          if (kept[press]) kept[press]({ action: press });
          else if (m && isFinite(m.duration)) m.currentTime = Math.max(0, Math.min(m.duration, m.currentTime + (press === 'nexttrack' ? 15 : -15)));
          return;
        }
        const d = navigator.mediaSession.metadata, art = d && [...d.artwork].sort((a, b) => parseInt(b.sizes) - parseInt(a.sizes)).find(a => !/svg/.test(a.type));
        return JSON.stringify({ title: d?.title || '', artist: d?.artist || '', art: art?.src || '',
          previous: !!kept.previoustrack, next: !!kept.nexttrack, seekable: !!m && isFinite(m.duration) });
      } });
    })();
    """
}

extension Tab {
    func track() async -> Track {
        guard isLoaded, let s = try? await webView.evaluateJavaScript("window.__ssMedia ? __ssMedia() : ''", in: mediaFrame, contentWorld: .page) as? String else { return Track() }
        return (try? JSONDecoder().decode(Track.self, from: Data(s.utf8))) ?? Track()
    }

    func skip(_ step: Int) {
        guard isLoaded else { return }
        webView.evaluateJavaScript("window.__ssMedia && __ssMedia('\(step > 0 ? "nexttrack" : "previoustrack")')", in: mediaFrame, in: .page) { _ in }
    }
}

extension Browser {
    /// Tabs with sound that aren't on screen, and those paused from here.
    var playingAway: [Tab] { tabs.filter { ($0.isPlaying || $0.pausedByUs) && !isShown($0) } }
}

struct NowPlaying: View {
    @Environment(Browser.self) private var browser
    @State private var picked: Tab.ID?
    @AppStorage(Prefs.mediaPlayer) private var shown = true

    var body: some View {
        let playing = shown ? browser.playingAway : []
        if let tab = playing.first(where: { $0.id == picked }) ?? playing.first(where: \.isPlaying) ?? playing.first {
            PlayerCard(tab: tab, others: playing.filter { $0.id != tab.id }) { step in
                guard playing.count > 1, let i = playing.firstIndex(where: { $0.id == tab.id }) else { return }
                picked = playing[(i + step + playing.count) % playing.count].id
            } pick: { picked = $0 }
            .onAppear { picked = tab.id } // stays with this one when another starts
        }
    }
}

struct PlayerCard: View {
    @Environment(Browser.self) private var browser
    let tab: Tab
    let others: [Tab]
    var move: (Int) -> Void = { _ in }
    var pick: (Tab.ID) -> Void = { _ in }
    @State var track = Track()
    @State var hover = false
    @State private var skips = 0

    var body: some View {
        HStack(spacing: 8) {
            cover.frame(width: 30, height: 30).clipShape(.rect(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 1) {
                Text(track.title.isEmpty ? tab.displayTitle : track.title).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                Text(track.artist.isEmpty ? Browser.boostHost(tab.url) ?? "" : track.artist).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if hover {
                HStack(spacing: 0) {
                    if track.previous || track.seekable { button(track.previous ? "skip-back-fill" : "rewind-fill", track.previous ? L("Previous") : L("Back 15 seconds")) { skip(-1) } }
                    playButton
                    if track.next || track.seekable { button(track.next ? "skip-forward-fill" : "fast-forward-fill", track.next ? L("Next") : L("Forward 15 seconds")) { skip(1) } }
                }
            } else if tab.isPlaying {
                Icon("waveform", size: 15).foregroundStyle(.secondary).frame(width: 24)
            } else { playButton }
        }
        .padding(.leading, 6).padding(.trailing, 6).frame(height: 42)
        .background(.regularMaterial, in: .rect(cornerRadius: 12))
        .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
        .contentShape(.rect)
        .onHover { hover = $0 }
        .onTapGesture { browser.selectedID = tab.id }
        .background(SwipeReader(active: hover, move: move))
        .contextMenu { menu }
        .accessibilityElement(children: .contain).accessibilityLabel("Now playing: \(tab.displayTitle)")
        .accessibilityAction(named: "Previous") { skip(-1) }.accessibilityAction(named: "Next") { skip(1) }
        // Titles change without a new page (playlists, radio), so ask while the card is up.
        .task(id: "\(tab.id) \(tab.title) \(tab.isPlaying) \(skips)") {
            guard tab.isLoaded else { return }
            repeat {
                let now = await tab.track()
                if now != track { track = now }
                try? await Task.sleep(for: .seconds(skips > 0 ? 1 : 3))
            } while tab.isPlaying && !Task.isCancelled
        }
    }

    @ViewBuilder private var cover: some View {
        if let url = track.cover, !tab.isPrivate { // a private tab's covers would land in the shared cache
            AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { icon }
        } else { icon }
    }
    private var icon: some View {
        Favicon(url: tab.faviconURL, ephemeral: tab.isPrivate).frame(width: 30, height: 30).background(.primary.opacity(0.06))
    }

    private var playButton: some View {
        button(tab.isPlaying ? "pause-fill" : "play-fill", tab.isPlaying ? L("Pause") : L("Play")) { tab.toggleMedia() }
    }

    private func skip(_ step: Int) { tab.skip(step); skips += 1 }

    private func button(_ icon: String, _ name: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Icon(icon, size: 14).frame(width: 24, height: 28).contentShape(.rect) }
            .buttonStyle(.plain).accessibilityLabel(name).help(name)
    }

    @ViewBuilder private var menu: some View {
        Button("Show Tab") { browser.selectedID = tab.id }
        Divider()
        Button(tab.isPlaying ? "Pause" : "Play") { tab.toggleMedia() }
        if track.previous || track.seekable { Button(track.previous ? "Previous" : "Back 15 Seconds") { skip(-1) } }
        if track.next || track.seekable { Button(track.next ? "Next" : "Forward 15 Seconds") { skip(1) } }
        Button(tab.muted ? "Unmute Tab" : "Mute Tab") { browser.toggleMute(tab) }
        Button("Float Video") { tab.pictureInPicture(true) }
        if !others.isEmpty {
            Divider()
            ForEach(others) { t in Button(String(t.displayTitle.prefix(50))) { pick(t.id) } }
        }
        Divider()
        Button("Close Tab") { browser.close(tab) }
    }
}

/// A two-finger swipe sideways over the card goes to the next tab that plays.
private struct SwipeReader: NSViewRepresentable {
    let active: Bool
    let move: (Int) -> Void

    @MainActor final class Coordinator {
        var monitor: Any?
        var travelled: CGFloat = 0
        var move: (Int) -> Void = { _ in }

        func watch(_ on: Bool) {
            guard on != (monitor != nil) else { return }
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil; return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] e in
                MainActor.assumeIsolated {
                    guard let self, e.momentumPhase.isEmpty else { return }
                    if e.phase == .began { self.travelled = 0 }
                    self.travelled += e.scrollingDeltaX
                    if e.phase == .ended, abs(self.travelled) > 30 { self.move(self.travelled < 0 ? 1 : -1) }
                }
                return e
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) { context.coordinator.move = move; context.coordinator.watch(active) }
    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) { coordinator.watch(false) }
}
