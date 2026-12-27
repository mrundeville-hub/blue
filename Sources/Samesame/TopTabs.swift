import SwiftUI

// Settings → Appearance → Side → Top: the tabs in one row over the page, instead of the sidebar.

struct TopTabs: View {
    static let height: CGFloat = 44
    @Environment(Browser.self) private var browser
    @State private var showDownloads = false
    /// While tabs are closed under the pointer they keep their width, so that the next ✕ comes to it.
    @State private var held: CGFloat?
    @State private var over = false
    private var look = Look()

    /// Tabs share the row; narrower than this they scroll.
    static func width(_ room: CGFloat, _ count: Int) -> CGFloat { min(200, max(84, (room - 34) / CGFloat(max(count, 1)) - 4)) }

    var body: some View {
        let kept = browser.favorites + browser.sidebarRows(browser.pinned(in: nil)), folders = browser.subfolders(of: nil)
        HStack(spacing: 4) {
            ForEach(kept) { TopTab(tab: $0, width: nil) }
            ForEach(folders) { TopFolder(folder: $0) }
            if !kept.isEmpty || !folders.isEmpty { Rectangle().fill(.primary.opacity(0.12)).frame(width: 1, height: 16).padding(.horizontal, 4) }
            GeometryReader { g in
                let today = browser.sidebarRows(browser.today), wide = today.map { browser.row($0).count } // a split has the room of its tabs
                let slots = wide.reduce(0, +), width = held ?? Self.width(g.size.width, slots)
                HStack(spacing: 4) {
                    ScrollViewReader { scroll in
                        ScrollView(.horizontal) {
                            HStack(spacing: 4) { ForEach(Array(zip(today, wide)), id: \.0.id) { TopTab(tab: $0, width: CGFloat($1) * (width + 4) - 4) } }.frame(height: g.size.height)
                        }
                        .scrollIndicators(.never)
                        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                        .frame(width: max(0, min(g.size.width - 32, CGFloat(slots) * (width + 4) - 4)))
                        .onHover { over = $0; if !$0 { withAnimation(.snappy) { held = nil } } }
                        .onChange(of: slots) { old, new in held = over && new < old ? held ?? Self.width(g.size.width, old) : nil }
                        .onChange(of: browser.selectedID) { if let id = browser.selectedID { withAnimation(.snappy) { scroll.scrollTo(id) } } }
                    }
                    Button { browser.newTab() } label: { Icon("plus", size: 15) }
                        .buttonStyle(Lit()).foregroundStyle(.muted).tip(L("New tab"))
                        .dropTabs(.before) { browser.move($0, before: nil, kind: .today) }
                }
                .frame(height: g.size.height)
            }
            HiddenSign(top: true)
            AgentPill(top: true).frame(maxWidth: 160).fixedSize(horizontal: true, vertical: false)
            if let r = Updates.shared.new, !Updates.replaces || Updates.shared.ready != nil {
                Button { if Updates.replaces { Updates.shared.restart() } else { browser.add(Tab(url: r.page), select: true) } } label: {
                    Text(Updates.replaces ? L("Restart") : "Blue \(r.version)").font(.system(size: 11, weight: .medium)).foregroundStyle(.white)
                        .padding(.horizontal, 8).frame(height: 20).background(AgentMark.blue, in: .capsule)
                }
                .tip(Updates.replaces ? L("Blue \(r.version) is ready") : L("A new version is out"))
            }
            else if let r = Updates.shared.news { WhatsNew(release: r, top: true).fixedSize() }
            Button { showDownloads.toggle() } label: {
                DownloadsIcon()
            }
            .buttonStyle(Lit()).anchorPreference(key: DownloadsSpot.self, value: .center) { $0 }
            .foregroundStyle(.muted).tip(L("Downloads"))
            .popover(isPresented: $showDownloads, arrowEdge: .bottom) { DownloadList().appScheme() }
        }
        .buttonStyle(.plain)
        .font(.system(size: look.text - 1))
        .padding(.leading, 86).padding(.trailing, 10) // the traffic lights stand at the left
        .padding(.top, 8).frame(height: Self.height)
        .background { WindowHandle() }
    }
}

/// The row's empty places move the window. The row lies where a title bar would be, so macOS itself would move the window
/// by the tabs too, instead of dragging them: it is told not to while the row is there.
private struct WindowHandle: NSViewRepresentable {
    final class Handle: NSView {
        override func viewWillMove(toWindow new: NSWindow?) { for (w, on) in [(window, true), (new, false)] { w?.isMovable = on } }
        override func mouseDown(with event: NSEvent) { if event.clickCount == 2 { window?.performZoom(nil) } else { window?.performDrag(with: event) } }
    }
    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) {}
}

/// `width: nil`: only the icon, for favorites and pinned tabs.
private struct TopTab: View {
    @Environment(Browser.self) private var browser
    let tab: Tab
    let width: CGFloat?
    @State private var hover = false
    @State private var onButtons = false

    var body: some View {
        let active = browser.isActive(tab), row = browser.row(tab)
        HStack(spacing: 6) {
            if row.count > 1 { SplitNames(row: row, icons: (width ?? 0) < 70 * CGFloat(row.count)) } else {
                Group { if width == nil { Favicon(marked: tab, browser) } else { TabIcon(tab: tab) } }.overlay(alignment: .bottomTrailing) { ProfileDot(tab: tab) }
            }
            if width != nil {
                if row.count == 1 {
                    if tab.isPrivate { Icon("eye-slash", size: 12).foregroundStyle(.secondary) }
                    Title(tab.displayTitle).concealed(browser.hides(tab))
                }
                Spacer(minLength: 0)
                ForEach(row) { RecordingMark(tab: $0, size: 13) }
                if !tab.isRecording, tab.isPlaying || tab.pausedByUs {
                    Button { tab.toggleMedia() } label: { Icon(tab.isPlaying ? "speaker-high-fill" : "speaker-slash", size: 13) }
                        .foregroundStyle(.secondary).accessibilityLabel(tab.isPlaying ? "Pause" : "Resume")
                }
                HStack(spacing: 0) {
                    if hover, browser.partner(of: tab) != nil {
                        Button { withAnimation(.snappy) { browser.unsplit(tab) } } label: { Icon("arrow-square-out", size: 13) }.tip(L("Separate"))
                    }
                    if hover || active { Button { browser.closeRow(tab) } label: { Icon("x", size: 12) }.accessibilityLabel("Close tab") }
                }
                .onHover { onButtons = $0 }
                .buttonStyle(Lit(side: 20, inRow: true)).foregroundStyle(.secondary).padding(.trailing, -4)
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8).frame(width: width, height: 28)
        .sidebarChip(active: active, idle: hover || width == nil ? 0.35 : 0)
        .modifier(TileMark(tab: tab, on: width == nil))
        .overlay(alignment: .topLeading) { if width == nil { RecordingMark(tab: row.first(where: \.isRecording) ?? tab, size: 10).padding(2) } }
        .overlay { if browser.marked.contains(tab.id) { RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.18)).allowsHitTesting(false) } }
        .contentShape(.rect)
        .modifier(PressIn(tab: tab, onButtons: onButtons))
        .onHover { hover = $0; if !$0 { onButtons = false }; if row.count > 1 { return }; browser.pointing(at: tab, $0); if $0 { browser.pointed = tab.id } else if browser.pointed == tab.id { browser.pointed = nil } }
        .onTapGesture { browser.click(tab) }
        .contextMenu { TabMenu(tab: tab) }
        .draggable(tab.id.uuidString) { DragCard(tab: tab, browser: browser) }
        .modifier(DropOnTab(tab: tab, across: true))
        .spoken(tab, browser, active: active)
    }
}

/// A folder opens under its name, as it looks in the sidebar.
private struct TopFolder: View {
    @Environment(Browser.self) private var browser
    let folder: Folder
    @State private var open = false

    private func show() {
        if !folder.open { browser.updateFolder(folder.id) { $0.open = true } }
        open = true
    }

    var body: some View {
        Button(action: show) {
            HStack(spacing: 6) { Icon(folder.icon ?? "folder-fill"); Text(folder.name).lineLimit(1).frame(maxWidth: 90).fixedSize().concealed(browser.hidesPrivate) }
                .foregroundStyle(.muted).padding(.horizontal, 8).frame(height: 28)
                .sidebarChip(active: browser.folder(folder.id, holds: browser.selectedID), idle: 0.35).contentShape(.rect)
        }
        .dropTabs(.into) { browser.move($0, before: nil, kind: .pinned, folder: folder.id) }
        .onAppear { if browser.freshFolder == folder.id { show() } } // its name waits to be typed
        .popover(isPresented: $open, arrowEdge: .bottom) {
            ScrollView { FolderRow(folder: folder).padding(8).environment(\.rowHeight, Look().rowHeight) }.frame(width: 280).frame(maxHeight: 420).fixedSize(horizontal: false, vertical: true).appScheme()
        }
    }
}
