import SwiftUI

// A page seen before that now answers "not found", or whose site is no more: Blue has the text of the last visit and offers it.
// The site's own page stays until the user asks.

struct PageCopy {
    let url: URL
    let title: String
    /// As in PageLines.swift.
    let lines: String
    let at: Date
    var shown = false

    var day: String { at.formatted(.dateTime.day().month(.wide).year()) }

    /// How much of its words the text has, 0…1: some sites answer "not found" and show the page all the same.
    func isIn(_ text: String) -> Double {
        func words(_ s: String) -> Set<Substring> { Set(s.lowercased().split { !$0.isLetter }.filter { $0.count > 3 }) }
        let mine = words(lines)
        return mine.isEmpty ? 1 : Double(mine.intersection(words(text)).count) / Double(mine.count)
    }
}

extension Tab {
    var copyHere: PageCopy? { copy.flatMap { c in Self.place(copyFor) == Self.place(url) ? c : nil } }
}

extension Browser {
    /// A page that answered with an error and was seen before without one. True: it isn't a visit, so what is kept of it stays, title and date too.
    func missed(_ tab: Tab, _ url: URL, title: String?) -> Bool {
        guard let status = tab.refused[Tab.place(url) ?? ""], PageText.takes(tab, url) else { return false }
        let first = tab.webView.backForwardList.currentItem?.initialURL // before the site led on to its "not found" page
        guard let copy = [url, first].lazy.compactMap({ $0 }).compactMap({ self.historyStore.copy(of: $0, in: tab.profile) }).first else { return false }
        Task {
            let view = tab.webView
            await PageLines.settled(view)
            let now = (try? await view.callAsyncJavaScript("return document.body?.innerText ?? ''", contentWorld: .defaultClient)) as? String ?? ""
            guard tab.owns(view), tab.url == url else { return }
            if copy.isIn(now) > 0.5 { visited(tab, url, title: title) } else if status == 404 || status == 410 { (tab.copy, tab.copyFor) = (copy, url) }
        }
        return true
    }
}

/// Over the page once the user asked for it: plainly not the site's.
struct CopyView: View {
    let copy: PageCopy
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Icon("archive", size: 18).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Blue's copy from \(copy.day)").fontWeight(.semibold)
                    Text("The text of your last visit, kept on this Mac. The page itself is gone.").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 12)
                Button("Close", action: close)
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
            .background(.primary.opacity(0.05))
            PlainText(text: Self.text(copy))
        }
        .font(.system(size: 13))
        .background(Color(nsColor: .windowBackgroundColor))
    }

    static func text(_ copy: PageCopy) -> NSAttributedString {
        let out = NSMutableAttributedString()
        func add(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor = .labelColor, after: CGFloat = 8) {
            let p = NSMutableParagraphStyle()
            (p.paragraphSpacing, p.lineHeightMultiple) = (after, 1.15)
            out.append(NSAttributedString(string: s + "\n", attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .paragraphStyle: p]))
        }
        if !copy.title.isEmpty { add(copy.title, 22, .bold, after: 2) }
        add(copy.url.absoluteString, 12, .regular, .secondaryLabelColor, after: 16)
        for l in Line.all(copy.lines) where l.text != copy.title { add(l.text, l.heading ? 16 : 14, l.heading ? .semibold : .regular) }
        return out
    }
}

/// Long text to read, select and copy; SwiftUI's own takes seconds for as much.
private struct PlainText: NSViewRepresentable {
    let text: NSAttributedString

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        (view.isEditable, view.drawsBackground, view.usesFindBar) = (false, false, true)
        view.textStorage?.setAttributedString(text)
        return scroll
    }

    /// A column of a readable width in the middle.
    func updateNSView(_ scroll: NSScrollView, context: Context) {}
    func sizeThatFits(_ proposal: ProposedViewSize, nsView scroll: NSScrollView, context: Context) -> CGSize? {
        if let w = proposal.width, let view = scroll.documentView as? NSTextView { view.textContainerInset = NSSize(width: max(20, (w - 680) / 2), height: 24) }
        return proposal.replacingUnspecifiedDimensions()
    }
}
