import SwiftUI
import WebKit

// The address bar takes the colour the page shows right under it. What a site declares (theme-color) or paints behind everything
// is often another one (Slack: white under a dark purple top), so the page's top edge itself is looked at.

extension Tab {
    /// Seen before, so the bar starts with the right colour while the page loads.
    private static var known: [String: NSColor] = [:]
    private var place: String { webView.url?.host() ?? "" }

    /// WebKit's word for it, until the page is looked at.
    func pageColored(_ color: NSColor?) {
        let host = place
        guard color != declaredColor || host != coloredHost else { return }
        let moved = host != coloredHost
        (declaredColor, coloredHost) = (color, host)
        if moved || themeColor == nil || !isLoading { themeColor = Self.known[host] ?? color }
        lookAtTop(after: 0.3)
    }

    /// Looks once the page has been still for that long: after loading, a click, scrolling.
    func lookAtTop(after seconds: Double) {
        topDue = .now + seconds
        guard topTask == nil else { return }
        topTask = Task { [weak self] in
            while let due = self?.topDue, due > .now { try? await Task.sleep(for: .seconds(due.timeIntervalSinceNow)) }
            guard let self else { return }
            topTask = nil
            guard isLoaded, !isInternal, browser?.isShown(self) == true || browser?.peek === self || Little.all.contains(where: { $0.tab === self }), webView.window?.occlusionState.contains(.visible) == true, webView.bounds.width > 50, loadError == nil else { return }
            let host = place, c = WKSnapshotConfiguration()
            c.rect = CGRect(x: 0, y: 0, width: webView.bounds.width, height: 8)
            c.afterScreenUpdates = false
            guard let image = try? await webView.takeSnapshot(configuration: c), host == place,
                  let color = image.cgImage(forProposedRect: nil, context: nil, hints: nil).flatMap(Self.main) ?? declaredColor else { return }
            if !isPrivate { Self.known[host] = color }
            if color != themeColor { themeColor = color }
        }
    }

    /// The colour most of the picture has; nil when none does (a photo, a gradient).
    nonisolated static func main(_ image: CGImage) -> NSColor? {
        let (w, h) = (128, 8)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.interpolationQuality = .none
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let p = c.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        var count: [UInt32: Int] = [:]
        for i in 0..<(w * h) where p[i * 4 + 3] == 255 { count[UInt32(p[i * 4]) << 16 | UInt32(p[i * 4 + 1]) << 8 | UInt32(p[i * 4 + 2]), default: 0] += 1 }
        guard let top = count.max(by: { $0.value < $1.value })?.key else { return nil }
        func part(_ v: UInt32, _ shift: UInt32) -> Int { Int(v >> shift & 255) }
        // Shades next to it count too: a faint gradient or shadow is still one colour.
        let near = count.filter { k, _ in [0, 8, 16].allSatisfy { abs(part(k, $0) - part(top, $0)) <= 6 } }.values.reduce(0, +)
        guard near * 2 >= w * h else { return nil }
        return NSColor(srgbRed: CGFloat(part(top, 16)) / 255, green: CGFloat(part(top, 8)) / 255, blue: CGFloat(part(top, 0)) / 255, alpha: 1)
    }
}
