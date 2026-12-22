import AppKit
import SwiftUI
import WebKit

// Float Video in a window of our own. WebKit hands the playing video to macOS's private PIPViewController; here that hand-over is
// caught, so the same video lands in `FloatPanel`, with speed, subtitles, mute, and a way to put it aside. The page notices no
// difference. If a later macOS lacks any of the methods used, nothing is caught and the system's window opens as before.

@Observable @MainActor
final class FloatingVideo {
    static let shared = FloatingVideo()

    /// What the page says about the floating video.
    struct State: Decodable, Equatable {
        var paused = false, muted = false, live = false, waiting = false, captions = false, captionsOn = false
        var time = 0.0, length = 0.0, rate = 1.0
    }
    enum Side: String { case left, right }

    var state = State()
    var hover = false
    /// Put aside: only a tab at this edge of the screen shows.
    private(set) var tucked: Side?
    @ObservationIgnored private(set) weak var tab: Tab?
    @ObservationIgnored private var frame: WKFrameInfo?
    @ObservationIgnored private(set) var panel: FloatPanel?
    @ObservationIgnored private var host: NSView?
    @ObservationIgnored private weak var system: NSViewController?
    @ObservationIgnored private var watch: Task<Void, Never>?
    @ObservationIgnored fileprivate var aspect = CGSize(width: 16, height: 9)
    @ObservationIgnored private var home = CGRect.zero

    static let speeds = [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2]
    var isOpen: Bool { panel != nil }

    // MARK: Taking over from the system

    private static var caught = false
    /// Before the first video plays; costs nothing until then.
    static func prepare() {
        guard !caught else { return }
        caught = true
        dlopen("/System/Library/PrivateFrameworks/PIP.framework/PIP", RTLD_NOW)
        let present = NSSelectorFromString("presentViewControllerAsPictureInPicture:"), dismiss = NSSelectorFromString("dismissViewController:"), ratio = NSSelectorFromString("setAspectRatio:")
        guard let system = NSClassFromString("PIPViewController"), let p = class_getInstanceMethod(system, present), let d = class_getInstanceMethod(system, dismiss),
              let r = class_getInstanceMethod(system, ratio), class_getInstanceMethod(system, NSSelectorFromString("delegate")) != nil else { return }
        let onPresent: @convention(block) (NSViewController, NSViewController) -> Void = { pip, video in MainActor.assumeIsolated { shared.open(video.view, from: pip) } }
        let onDismiss: @convention(block) (NSViewController, NSViewController) -> Void = { pip, video in MainActor.assumeIsolated { shared.dismissed(video.view, from: pip) } }
        typealias SetRatio = @convention(c) (NSViewController, Selector, CGSize) -> Void
        let old = unsafeBitCast(method_getImplementation(r), to: SetRatio.self)
        let onRatio: @convention(block) (NSViewController, CGSize) -> Void = { pip, size in
            old(pip, ratio, size)
            MainActor.assumeIsolated { shared.shape(size) }
        }
        method_setImplementation(p, imp_implementationWithBlock(onPresent))
        // Inherited from NSViewController: only this class gets another one.
        class_replaceMethod(system, dismiss, imp_implementationWithBlock(onDismiss), method_getTypeEncoding(d))
        method_setImplementation(r, imp_implementationWithBlock(onRatio))
    }

    private func open(_ video: NSView, from pip: NSViewController) {
        close()
        system = pip
        if video.frame.width > 1, video.frame.height > 1 { aspect = video.frame.size }
        let screen = NSScreen.main?.visibleFrame ?? .zero, width = UserDefaults.standard.object(forKey: "floatWidth") as? Double ?? 400
        let size = fitted(width, in: screen), corner = UserDefaults.standard.string(forKey: "floatCorner") ?? "right bottom"
        home = Self.place(size, corner: corner, in: screen)
        let panel = FloatPanel(contentRect: home, styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
        let root = FloatRoot(frame: CGRect(origin: .zero, size: size))
        let host = NSView(frame: root.bounds)
        host.autoresizingMask = [.width, .height]
        host.addSubview(video)
        video.frame = host.bounds
        video.autoresizingMask = [.width, .height]
        let controls = FloatHosting(rootView: FloatControls(float: self))
        controls.frame = root.bounds
        controls.autoresizingMask = [.width, .height]
        root.addSubview(host)
        root.addSubview(controls)
        panel.contentView = root
        panel.contentAspectRatio = size
        (self.panel, self.host) = (panel, host)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.18; panel.animator().alphaValue = 1 }
        // WebKit takes the video as floating once its view is resized along with the window, after this call has returned.
        DispatchQueue.main.async {
            host.setFrameSize(CGSize(width: size.width, height: size.height + 1))
            host.setFrameSize(root.bounds.size)
        }
        watch = Task { [weak self] in await self?.follow() }
    }

    private func dismissed(_ video: NSView, from pip: NSViewController) {
        video.removeFromSuperview()
        close()
        // Told a moment later, as the system does: sooner, and WebKit takes it for the user's close and pauses.
        DispatchQueue.main.async {
            let done = NSSelectorFromString("pipDidClose:")
            if let delegate = pip.value(forKey: "delegate") as? NSObject, delegate.responds(to: done) { delegate.perform(done, with: pip) }
        }
    }

    private func close() {
        watch?.cancel()
        panel?.orderOut(nil)
        (panel, host, tab, frame, watch, tucked, hover, state) = (nil, nil, nil, nil, nil, nil, false, State())
    }

    // MARK: The page's side

    /// `find`: the floating video of this document, whichever way it was sent out.
    private static let js = """
        const v = document.pictureInPictureElement || [...document.querySelectorAll('video')].find(v => v.webkitPresentationMode === 'picture-in-picture');
        if (!v) return '';
        const yt = document.querySelector('.ytp-subtitles-button'), youtube = yt && yt.offsetParent && yt.getAttribute('aria-disabled') !== 'true' && !/unavailable/i.test(yt.title);
        const tracks = [...v.textTracks].filter(t => /captions|subtitles/.test(t.kind));
        const jump = t => { v.currentTime = Math.max(0, isFinite(v.duration) ? Math.min(v.duration - 0.1, t) : t); };
        switch (verb) {
          case 'play': v.paused ? await v.play().catch(() => {}) : v.pause(); break;
          case 'pause': v.pause(); break;
          case 'skip': jump(v.currentTime + value); break;
          case 'seek': jump(value); break;
          case 'rate': v.playbackRate = value; break;
          case 'mute': v.muted = !v.muted; if (!v.muted && v.volume === 0) v.volume = 0.5; break;
          // Drawn by WebKit in the video itself, YouTube's too.
          case 'captions': if (youtube) yt.click(); else { const on = tracks.some(t => t.mode === 'showing'); tracks.forEach((t, i) => t.mode = !on && i === 0 ? 'showing' : 'disabled'); } break;
          case 'back': document.pictureInPictureElement ? await document.exitPictureInPicture().catch(() => {}) : v.webkitSetPresentationMode('inline'); return '';
        }
        const on = youtube ? yt.getAttribute('aria-pressed') === 'true' : tracks.some(t => t.mode === 'showing');
        return JSON.stringify({ paused: v.paused, muted: v.muted || v.volume === 0, live: !isFinite(v.duration), waiting: !v.paused && v.readyState < 3, captions: !!youtube || tracks.length > 0, captionsOn: on,
          time: v.currentTime || 0, length: isFinite(v.duration) ? v.duration : 0, rate: v.playbackRate });
        """

    private static func ask(_ verb: String, _ value: Double, _ tab: Tab, _ frame: WKFrameInfo?) async -> State? {
        guard tab.isLoaded, let s = try? await tab.webView.callAsyncJavaScript(js, arguments: ["verb": verb, "value": value], in: frame, contentWorld: .defaultClient) as? String, !s.isEmpty else { return nil }
        return try? JSONDecoder().decode(State.self, from: Data(s.utf8))
    }

    func send(_ verb: String, _ value: Double = 0) {
        guard let tab else { return }
        let frame = frame
        Task { if let s = await Self.ask(verb, value, tab, frame), self.tab === tab { state = s } }
    }

    /// Finds the page the video came from, then keeps up with it; more often only while it shows.
    private func follow() async {
        for _ in 0..<15 where tab == nil && !Task.isCancelled {
            for t in Agent.browser?.store.windows.flatMap(\.tabs) ?? [] where t.isLoaded && !t.media.isEmpty && tab == nil {
                for f in [t.mediaFrame, nil] + t.media.values.map(\.info) { if let s = await Self.ask("", 0, t, f) { (tab, frame, state) = (t, f, s); break } }
            }
            if tab == nil { try? await Task.sleep(for: .milliseconds(200)) }
        }
        var gone = 0
        while !Task.isCancelled, isOpen {
            try? await Task.sleep(for: .milliseconds(hover ? 250 : 1500))
            guard !Task.isCancelled else { return }
            if system == nil { return close() } // the page went away without a word
            guard let tab else { continue }
            if let s = await Self.ask("", 0, tab, frame) { gone = 0; if s != state { state = s } } else { gone += 1; if gone > 3, !tab.isLoaded { return close() } }
        }
    }

    // MARK: What the buttons do

    func togglePlay() { send("play") }
    func toTab() { send("back"); fallBack() }
    func stop() {
        if tab == nil { return fallBack() }
        send("pause"); send("back")
    }
    /// Without a page to ask, WebKit is told the window was closed.
    private func fallBack() {
        guard tab == nil, let pip = system, let video = host?.subviews.first else { return }
        dismissed(video, from: pip)
    }
    func showTab() {
        guard let tab, let browser = tab.browser else { return }
        send("back")
        browser.selectedID = tab.id
        browser.raise()
    }
    func faster(_ step: Int) {
        let i = Self.speeds.lastIndex { $0 <= state.rate + 0.01 } ?? 0
        send("rate", Self.speeds[max(0, min(Self.speeds.count - 1, i + step))])
    }

    // MARK: Where it is

    private func shape(_ size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        aspect = size
        guard let panel, tucked == nil else { return }
        let new = fitted(panel.frame.width, in: (panel.screen ?? .main)?.visibleFrame ?? .zero)
        panel.contentAspectRatio = new
        if abs(new.height - panel.frame.height) > 1 { panel.setContentSize(new); settle() }
    }
    private func fitted(_ width: CGFloat, in screen: CGRect) -> CGSize {
        let ratio = max(0.4, min(3, aspect.width / aspect.height))
        var w = max(ratio < 1 ? 180 : 280, min(width, screen.width * 0.7))
        w = min(w, screen.height * 0.8 * ratio)
        return CGSize(width: w.rounded(), height: (w / ratio).rounded())
    }
    nonisolated static func place(_ size: CGSize, corner: String, in s: CGRect) -> CGRect {
        CGRect(x: corner.contains("left") ? s.minX + 16 : s.maxX - size.width - 16, y: corner.contains("top") ? s.maxY - size.height - 16 : s.minY + 16, width: size.width, height: size.height)
    }
    /// Where a window let go of at `frame`, moving at `speed` points a second, comes to rest: a corner, or past a side edge.
    nonisolated static func rest(_ frame: CGRect, speed: CGVector, in s: CGRect) -> (corner: String, tuck: Side?) {
        let to = CGPoint(x: frame.midX + speed.dx * 0.18, y: frame.midY + speed.dy * 0.18)
        let tuck: Side? = to.x < s.minX ? .left : to.x > s.maxX ? .right : nil
        return ((to.x < s.midX ? "left" : "right") + (to.y > s.midY ? " top" : " bottom"), tuck)
    }

    func settle(_ speed: CGVector = .zero) {
        guard let panel, tucked == nil, let screen = panel.screen ?? .main else { return }
        let (corner, side) = Self.rest(panel.frame, speed: speed, in: screen.visibleFrame)
        home = Self.place(panel.frame.size, corner: corner, in: screen.visibleFrame)
        UserDefaults.standard.set(corner, forKey: "floatCorner")
        UserDefaults.standard.set(Double(panel.frame.width), forKey: "floatWidth")
        if let side { tuck(side) } else { panel.glide(to: home) }
    }

    /// Aside, still playing. The window shrinks to a tab instead of hanging off the edge, where another display may begin.
    func tuck(_ to: Side? = nil) {
        guard let panel, let host, tucked == nil, let s = (panel.screen ?? .main)?.visibleFrame else { return }
        let side = to ?? (panel.frame.midX < s.midX ? .left : .right)
        tucked = side
        host.autoresizingMask = []
        panel.minSize = CGSize(width: 1, height: 1)
        panel.resizeIncrements = CGSize(width: 1, height: 1) // drops the fixed shape
        panel.glide(to: CGRect(x: side == .left ? s.minX : s.maxX - 26, y: min(max(home.midY - 32, s.minY), s.maxY - 64), width: 26, height: 64))
    }
    func untuck() {
        guard let panel, let host, tucked != nil else { return }
        tucked = nil
        panel.glide(to: home) { [weak self] in
            guard let self, self.panel === panel, tucked == nil else { return }
            host.frame = CGRect(origin: .zero, size: panel.frame.size)
            host.autoresizingMask = [.width, .height]
            panel.contentAspectRatio = home.size
        }
    }
    func resize(to width: CGFloat) {
        guard let panel, tucked == nil, let s = (panel.screen ?? .main)?.visibleFrame else { return }
        let size = fitted(width, in: s), f = panel.frame
        panel.setFrame(CGRect(x: f.midX - size.width / 2, y: f.midY - size.height / 2, width: size.width, height: size.height), display: true)
    }
}

/// Above every app and on every Space; takes keys once clicked, without bringing Blue forward.
final class FloatPanel: NSPanel, NSWindowDelegate {
    override init(contentRect: NSRect, styleMask: NSWindow.StyleMask, backing: NSWindow.BackingStoreType, defer flag: Bool) {
        super.init(contentRect: contentRect, styleMask: styleMask, backing: backing, defer: flag)
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        (hidesOnDeactivate, isReleasedWhenClosed, isOpaque, hasShadow, backgroundColor) = (false, false, false, true, .clear)
        minSize = CGSize(width: 180, height: 100)
        title = L("Floating video")
        delegate = self
    }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func glide(to frame: CGRect, then: @escaping @MainActor () -> Void = {}) {
        NSAnimationContext.runAnimationGroup({
            $0.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.28
            $0.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
            animator().setFrame(frame, display: true)
        }, completionHandler: { MainActor.assumeIsolated(then) })
    }

    func windowDidEndLiveResize(_ notification: Notification) { FloatingVideo.shared.settle() }

    override func keyDown(with e: NSEvent) {
        let f = FloatingVideo.shared
        if f.tucked != nil { return f.untuck() }
        switch (e.keyCode, e.charactersIgnoringModifiers ?? "") {
        case (49, _): f.togglePlay()
        case (123, _): f.send("skip", -15)
        case (124, _): f.send("skip", 15)
        case (53, _): f.stop()
        case (36, _): f.showTab()
        case (8, _): f.send("captions")
        case (46, _): f.send("mute")
        case (43, _): f.faster(-1)
        case (47, _): f.faster(1)
        default: super.keyDown(with: e)
        }
    }

    // Two fingers carry it, as a drag does.
    private var speed = CGVector.zero
    override func sendEvent(_ e: NSEvent) {
        guard e.type == .scrollWheel, FloatingVideo.shared.tucked == nil else { return super.sendEvent(e) }
        guard e.momentumPhase.isEmpty else { return }
        if e.phase == .ended || e.phase == .cancelled { FloatingVideo.shared.settle(speed); speed = .zero; return }
        setFrameOrigin(CGPoint(x: frame.minX + e.scrollingDeltaX, y: frame.minY - e.scrollingDeltaY))
        speed = CGVector(dx: e.scrollingDeltaX * 60, dy: -e.scrollingDeltaY * 60)
    }
}

/// Rounds the window and tells when the pointer is over it, whichever app is in front.
private final class FloatRoot: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.backgroundColor = .black
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }
    override func mouseEntered(with event: NSEvent) { FloatingVideo.shared.hover = true }
    override func mouseExited(with event: NSEvent) { FloatingVideo.shared.hover = false }
}

private final class FloatHosting<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct FloatControls: View {
    let float: FloatingVideo
    @State private var scrub: Double?
    @State private var from: (mouse: CGPoint, window: CGPoint)?
    @State private var last: (at: Date, mouse: CGPoint, speed: CGVector)?
    @State private var pinch: CGFloat?

    var body: some View {
        let s = float.state
        ZStack {
            Color.black.opacity(0.001).contentShape(.rect)
                .gesture(TapGesture(count: 2).onEnded { float.togglePlay() })
                .simultaneousGesture(drag)
                .simultaneousGesture(MagnifyGesture().onChanged { g in
                    let w = pinch ?? float.panel?.frame.width ?? 400
                    pinch = w
                    float.resize(to: w * g.magnification)
                }.onEnded { _ in pinch = nil; float.settle() })
            if let side = float.tucked {
                Button { float.untuck() } label: {
                    Icon(side == .left ? "caret-right" : "caret-left", size: 14).frame(maxWidth: .infinity, maxHeight: .infinity).background(.black.opacity(0.75)).contentShape(.rect)
                }
                .help(L("Bring the video back")).accessibilityLabel("Bring the video back")
            } else {
                if float.hover || scrub != nil { controls(s).transition(.opacity) }
            }
        }
        .buttonStyle(.plain).foregroundStyle(.white)
        .animation(.easeOut(duration: 0.15), value: float.hover)
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder private func controls(_ s: FloatingVideo.State) -> some View {
        LinearGradient(stops: [.init(color: .black.opacity(0.6), location: 0), .init(color: .black.opacity(0.25), location: 0.35), .init(color: .black.opacity(0.25), location: 0.65), .init(color: .black.opacity(0.7), location: 1)],
                       startPoint: .top, endPoint: .bottom).allowsHitTesting(false)
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                button("x", L("Close and pause")) { float.stop() }
                button("minus", L("Put aside, still playing")) { float.tuck() }
                Spacer(minLength: 0)
                Menu {
                    ForEach(FloatingVideo.speeds, id: \.self) { r in
                        Toggle(Self.speed(r), isOn: Binding(get: { abs(s.rate - r) < 0.01 }, set: { _ in float.send("rate", r) }))
                    }
                } label: { Text(Self.speed(s.rate)).font(.system(size: 12, weight: .semibold).monospacedDigit()).frame(minWidth: 26, minHeight: 26).padding(.horizontal, 3).contentShape(.rect) }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help(L("Speed")).accessibilityLabel("Speed")
                if s.captions {
                    Button { float.send("captions") } label: {
                        Text("CC").font(.system(size: 10, weight: .bold)).foregroundStyle(s.captionsOn ? .black : .white).padding(.horizontal, 4).frame(height: 16)
                            .background(s.captionsOn ? .white : .clear, in: .rect(cornerRadius: 4)).overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(.white, lineWidth: 1.2) }
                            .frame(width: 32, height: 26).contentShape(.rect)
                    }
                    .help(L("Subtitles")).accessibilityLabel("Subtitles")
                }
                button(s.muted ? "speaker-slash" : "speaker-high-fill", s.muted ? L("Unmute") : L("Mute")) { float.send("mute") }
                button("picture-in-picture", L("Back to its tab")) { float.showTab() }
            }
            Spacer(minLength: 0)
            if s.live { Text("Live").font(.system(size: 11, weight: .semibold)).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 4).frame(height: 26) } else if s.length > 0 { bar(s) }
        }
        .padding(6)
        HStack(spacing: 22) {
            if !s.live { button("rewind-fill", L("Back 15 seconds"), 20, 36) { float.send("skip", -15) } }
            if s.waiting { ProgressView().controlSize(.small).frame(width: 46, height: 46) } else {
                button(s.paused ? "play-fill" : "pause-fill", s.paused ? L("Play") : L("Pause"), 30, 46) { float.togglePlay() }
            }
            if !s.live { button("fast-forward-fill", L("Forward 15 seconds"), 20, 36) { float.send("skip", 15) } }
        }
    }

    private func bar(_ s: FloatingVideo.State) -> some View {
        let at = scrub ?? s.time
        return HStack(spacing: 8) {
            Text(Self.clock(at))
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.35))
                    Capsule().fill(.white).frame(width: max(4, g.size.width * min(1, at / s.length)))
                }
                .frame(height: 4).frame(maxHeight: .infinity).contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { scrub = max(0, min(1, $0.location.x / g.size.width)) * s.length }
                    .onEnded { _ in if let scrub { float.state.time = scrub; float.send("seek", scrub) }; scrub = nil })
            }
            Text("−" + Self.clock(s.length - at))
        }
        .font(.system(size: 11, weight: .medium).monospacedDigit()).frame(height: 26).padding(.horizontal, 4)
        .accessibilityElement(children: .ignore).accessibilityLabel("Position").accessibilityValue(Self.clock(at))
        .accessibilityAdjustableAction { float.send("skip", $0 == .increment ? 15 : -15) }
    }

    /// The window follows the pointer; let go, it glides to a corner.
    private var drag: some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .global)
            .onChanged { _ in
                guard let panel = float.panel, float.tucked == nil else { return }
                let m = NSEvent.mouseLocation, start = from ?? (m, panel.frame.origin)
                if let l = last { let dt = max(0.004, -l.at.timeIntervalSinceNow); last = (.now, m, CGVector(dx: (m.x - l.mouse.x) / dt, dy: (m.y - l.mouse.y) / dt)) } else { last = (.now, m, .zero) }
                from = start
                panel.setFrameOrigin(CGPoint(x: start.window.x + m.x - start.mouse.x, y: start.window.y + m.y - start.mouse.y))
            }
            .onEnded { _ in
                let l = last
                (from, last) = (nil, nil)
                float.settle(l.map { -$0.at.timeIntervalSinceNow < 0.1 ? $0.speed : .zero } ?? .zero) // held still before letting go: no throw
            }
    }

    private func button(_ icon: String, _ name: String, _ size: CGFloat = 15, _ box: CGFloat = 26, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Icon(icon, size: size).frame(width: box, height: box).contentShape(.rect) }.help(name).accessibilityLabel(name)
    }

    static func speed(_ r: Double) -> String { r.formatted(.number.precision(.fractionLength(0...2))) + "×" }
    static func clock(_ s: Double) -> String {
        let t = Int(max(0, s)), h = t / 3600
        return h > 0 ? String(format: "%d:%02d:%02d", h, t / 60 % 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
    }
}
