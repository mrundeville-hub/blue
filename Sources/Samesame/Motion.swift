import SwiftUI
import WebKit

// Small movements that say what happened: a file flies to the downloads, a peek grows into a tab, a tab gives way under
// the finger. Off until switched on in Settings → Appearance. And the page itself goes along when its tab is dragged.

private var moves: Bool { UserDefaults.standard.bool(forKey: Prefs.animations) }

// MARK: A download flies to its button

struct Flight: Identifiable {
    let id = UUID()
    /// In the window, from its top left corner.
    let from: CGPoint
}

extension Browser {
    /// From where the pointer is on the page, or else its middle. Only a page on the user's screen: an agent's download flies nowhere.
    func fly(from tab: Tab) {
        guard moves, tab.isLoaded, !tab.agent, let window, window.isVisible, tab.webView.window === window, let content = window.contentView else { return }
        let page = tab.webView.convert(tab.webView.bounds, to: nil), mouse = window.mouseLocationOutsideOfEventStream
        let at = page.contains(mouse) ? mouse : CGPoint(x: page.midX, y: page.midY)
        let flight = Flight(from: CGPoint(x: at.x, y: content.bounds.height - at.y))
        flights.append(flight)
        Task { try? await Task.sleep(for: .seconds(FlyingFile.time)); flights.removeAll { $0.id == flight.id } }
    }
}

/// Where the downloads button is; nil: the sidebar is hidden.
struct DownloadsSpot: PreferenceKey {
    static let defaultValue: Anchor<CGPoint>? = nil
    static func reduce(value: inout Anchor<CGPoint>?, nextValue: () -> Anchor<CGPoint>?) { value = value ?? nextValue() }
}

struct FlightLayer: View {
    @Environment(Browser.self) private var browser
    let spot: Anchor<CGPoint>?
    private let look = Look()

    var body: some View {
        GeometryReader { g in
            let hidden = CGPoint(x: look.onTop || look.sidebarRight ? g.size.width - 26 : 26, y: look.onTop ? 22 : g.size.height - 20) // where it would be
            ForEach(browser.flights) { FlyingFile(from: $0.from, to: spot.map { g[$0] } ?? hidden) }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct FlyingFile: View {
    static let time = 0.75
    let from: CGPoint, to: CGPoint
    @State private var t: CGFloat = 0

    var body: some View {
        Icon("file-text", size: 20).foregroundStyle(.black.opacity(0.8)).frame(width: 36, height: 36)
            .background(.white, in: .rect(cornerRadius: 9)).shadow(color: .black.opacity(0.25), radius: 6, y: 2)
            .modifier(Arc(t: t, from: from, to: to))
            .onAppear { withAnimation(.timingCurve(0.45, 0, 0.35, 1, duration: Self.time - 0.05)) { t = 1 } }
    }

    private struct Arc: ViewModifier, Animatable {
        var t: CGFloat
        let from: CGPoint, to: CGPoint
        nonisolated var animatableData: CGFloat { get { t } set { t = newValue } }

        func body(content: Self.Content) -> some View {
            let top = CGPoint(x: (from.x + to.x) / 2, y: min(from.y, to.y) - 40), a = (1 - t) * (1 - t), b = 2 * t * (1 - t), c = t * t
            content.scaleEffect(1 - 0.55 * t).opacity(t < 0.85 ? 1 : (1 - t) / 0.15)
                .position(x: a * from.x + b * top.x + c * to.x, y: a * from.y + b * top.y + c * to.y)
        }
    }
}

// MARK: A peek grows into a tab

extension Browser {
    /// Whether "Open as Tab" shows the card on its way.
    func grows(from card: CGRect) -> Bool { moves && !card.isEmpty && !contentFrame.isEmpty }
}

/// The tab's pane as it will stand, seen through the card while that grows to its place. The page is laid out once, at the start.
struct GrowingPane: View {
    let tab: Tab, from: CGRect, to: CGRect
    let done: () -> Void
    @State private var t: CGFloat = 0

    var body: some View {
        Pane(tab: tab, split: false).frame(width: to.width, height: to.height)
            .modifier(Growth(t: t, from: from, to: to))
            .onAppear { withAnimation(.snappy(duration: 0.3)) { t = 1 } completion: { done() } }
    }

    private struct Growth: ViewModifier, Animatable {
        var t: CGFloat
        let from: CGRect, to: CGRect
        nonisolated var animatableData: CGFloat { get { t } set { t = newValue } }

        func body(content: Self.Content) -> some View {
            func at(_ side: KeyPath<CGRect, CGFloat>) -> CGFloat { from[keyPath: side] + (to[keyPath: side] - from[keyPath: side]) * t }
            return content.scaleEffect(at(\.width) / to.width, anchor: .topLeading)
                .frame(width: at(\.width), height: at(\.height), alignment: .topLeading)
                .background(.background).clipShape(.rect(cornerRadius: Look().corners))
                .shadow(color: .black.opacity(0.3 * (1 - t)), radius: 30)
                .position(x: at(\.midX), y: at(\.midY))
        }
    }
}

// MARK: A tab under the finger

/// The left button, and the page of the tab it went down on: a picture for the drag that may follow.
@MainActor @Observable final class Press {
    static let shared = Press()
    private(set) var down = false
    private(set) var picture: CGImage?
    @ObservationIgnored private var held: Tab.ID?
    @ObservationIgnored private var start = CGPoint.zero

    func watch() {
        NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { e in
            MainActor.assumeIsolated { Press.shared.take(e) }
            return e
        }
    }

    /// A drag ends without a word to the app, so the tab comes up as soon as one begins.
    func take(_ e: NSEvent) {
        switch e.type {
        case .leftMouseDown: (down, start, held, picture) = (!e.modifierFlags.contains(.control), e.locationInWindow, nil, nil)
        case .leftMouseDragged: if down, hypot(e.locationInWindow.x - start.x, e.locationInWindow.y - start.y) > 3 { down = false }
        default: letGo()
        }
    }

    func letGo() { (down, held, picture) = (false, nil, nil) }

    func hold(_ tab: Tab, _ browser: Browser) {
        guard !browser.hides(tab), !tab.isInternal else { return }
        held = tab.id
        if let cover = tab.cover { picture = cover } else if tab.isLoaded, tab.webView.bounds.width > 0 {
            let c = WKSnapshotConfiguration()
            (c.snapshotWidth, c.afterScreenUpdates) = (NSNumber(value: Double(DragCard.width)), false)
            tab.webView.takeSnapshot(with: c) { [id = tab.id] image, _ in
                if self.held == id { self.picture = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) }
            }
        } else if let data = tab.picture, let from = CGImageSourceCreateWithData(data as CFData, nil) {
            picture = CGImageSourceCreateThumbnailAtIndex(from, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: DragCard.width * 2] as CFDictionary)
        }
    }

    func picture(of tab: Tab) -> CGImage? { held == tab.id ? picture : nil }
}

/// A tab in the sidebar gives way a little under a click, not under one on its buttons.
struct PressIn: ViewModifier {
    @Environment(Browser.self) private var browser
    let tab: Tab
    var onButtons = false
    @State private var over = false

    func body(content: Self.Content) -> some View {
        let down = over && !onButtons && Press.shared.down // only the one under the pointer listens to the button
        content.scaleEffect(down && moves ? 0.97 : 1).animation(.snappy(duration: down ? 0.08 : 0.2), value: down)
            .onHover {
                over = $0
                if $0, Press.shared.down, NSEvent.pressedMouseButtons & 1 == 0 { Press.shared.letGo() } // a menu kept the button's coming up to itself
            }
            .onChange(of: down) { if down { Press.shared.hold(tab, browser) } }
    }
}

/// What the pointer carries: the page, under its name.
struct DragCard: View {
    static let width: CGFloat = 200
    let tab: Tab, browser: Browser

    var body: some View {
        let picture = browser.hides(tab) ? nil : Press.shared.picture(of: tab)
        VStack(spacing: 0) {
            HStack(spacing: 6) { TabIcon(tab: tab); Text(tab.displayTitle).lineLimit(1).concealed(browser.hides(tab)) }
                .font(.system(size: 12, weight: .medium)).padding(.horizontal, 8).frame(width: Self.width, height: 28, alignment: .leading)
            if let picture { PageCover(image: picture).frame(width: Self.width, height: 124) }
        }
        .background(Color(nsColor: .windowBackgroundColor)).clipShape(.rect(cornerRadius: 9))
        .overlay { RoundedRectangle(cornerRadius: 9).stroke(.black.opacity(0.12), lineWidth: 0.5) }
        .compositingGroup().shadow(color: .black.opacity(0.25), radius: 7, y: 3).padding(12)
        .environment(browser)
    }
}
