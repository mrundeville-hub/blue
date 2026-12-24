import SwiftUI

// The star beside the site's name: where to keep this page.

extension Browser {
    static let usualFolder = "Bookmarks"

    /// The usual one first and always there, then the others by name, each with how many it holds.
    var bookmarkFolders: [(name: String, count: Int)] {
        let held = Dictionary(grouping: bookmarks, by: { $0.folder.isEmpty ? Self.usualFolder : $0.folder }).mapValues(\.count)
        return [(Self.usualFolder, held[Self.usualFolder] ?? 0)] + held.filter { $0.key != Self.usualFolder }.sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }.map { ($0.key, $0.value) }
    }

    func bookmarked(_ tab: Tab) -> Importer.Bookmark? { bookmarks.first { $0.url == tab.url } }

    /// A page is in one folder: kept in another already, it moves.
    func bookmark(_ tab: Tab, in folder: String) {
        let folder = folder.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tab.isInternal, let url = tab.url, !folder.isEmpty else { return }
        let old = bookmarked(tab)
        guard old?.folder != folder else { return }
        deleteBookmarks([url])
        importBookmarks([.init(folder: folder, title: old?.title ?? tab.displayTitle, url: url)])
        show(L("Kept in “\(Self.folderName(folder))”"))
    }

    static func folderName(_ folder: String) -> String { folder.isEmpty || folder == usualFolder ? L("Bookmarks") : folder }
}

struct BookmarkPanel: View {
    @Environment(Browser.self) private var browser
    let tab: Tab
    let close: () -> Void
    @State private var naming = false
    @State private var name = ""
    @FocusState private var focused: Bool

    var body: some View {
        let now = browser.bookmarked(tab), folders = browser.bookmarkFolders
        VStack(alignment: .leading, spacing: 2) {
            Text(now == nil ? "Keep this page in" : "This page is kept in").font(.system(size: 12)).foregroundStyle(.secondary).padding(.horizontal, 8).padding(.bottom, 4)
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(folders, id: \.name) { f in
                        let here = now?.folder == f.name
                        row(f.name == Browser.usualFolder ? "bookmark-simple" : "folder", Browser.folderName(f.name)) {
                            if here { Icon("check", size: 14) } else if f.count > 0 { Text("\(f.count)").font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary) }
                        } action: { browser.bookmark(tab, in: f.name); close() }
                            .accessibilityAddTraits(here ? .isSelected : [])
                    }
                }
            }
            .scrollIndicators(.never).scrollBounceBehavior(.basedOnSize)
            .frame(height: min(CGFloat(folders.count) * 32 - 2, 270)) // half a row at the end says that there are more
            if naming {
                HStack(spacing: 8) {
                    Icon("folder").foregroundStyle(.secondary)
                    TextField("Folder", text: $name).textFieldStyle(.plain).focused($focused)
                        .onSubmit { if !name.trimmingCharacters(in: .whitespaces).isEmpty { browser.bookmark(tab, in: name); close() } }
                }
                .padding(.horizontal, 8).frame(height: 30)
                .background(.primary.opacity(0.06), in: .rect(cornerRadius: 8))
                .onAppear { focused = true }
            } else {
                row("plus", L("New Folder")) {} action: { naming = true }
            }
            Divider().padding(.vertical, 4)
            let favorite = tab.kind == .favorite
            row(favorite ? "star-fill" : "star", favorite ? L("Remove from Favorites") : L("Add to Favorites")) {} action: { browser.setKind(tab, favorite ? .today : .favorite); close() }
            if let now { row("trash", L("Remove Bookmark")) {} action: { browser.deleteBookmarks([now.url]); close() } }
        }
        .font(.system(size: 14))
        .padding(10).frame(width: 260)
    }

    private func row(_ icon: String, _ title: String, @ViewBuilder end: () -> some View, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Icon(icon).foregroundStyle(.secondary)
                Text(title).lineLimit(1)
                Spacer(minLength: 8)
                end()
            }
            .padding(.horizontal, 8).frame(height: 30).hoverRow()
        }
        .buttonStyle(.plain)
    }
}
