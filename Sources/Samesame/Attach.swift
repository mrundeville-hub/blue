import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import WebKit

// When a page asks for a file: the last few things one would attach, in a row at the foot of the open panel. Beside the panel and not before it,
// so nobody has a click more than they had; with nothing recent the panel is as it always was.

/// What the page takes, as its `accept` says. WebKit tells it only through SPI; without it everything goes.
struct Accepts {
    var types: [String] = [], extensions: [String] = []

    @MainActor init(_ p: WKOpenPanelParameters) {
        func list(_ key: String) -> [String] { p.responds(to: NSSelectorFromString(key)) ? (p.value(forKey: key) as? [String] ?? []).map { $0.lowercased() } : [] }
        (types, extensions) = (list("_acceptedMIMETypes"), list("_acceptedFileExtensions").map { $0.hasPrefix(".") ? String($0.dropFirst()) : $0 })
    }
    init(types: [String] = [], extensions: [String] = []) { (self.types, self.extensions) = (types, extensions) }

    func takes(_ file: String) -> Bool {
        let ext = (file as NSString).pathExtension.lowercased()
        if types.isEmpty && extensions.isEmpty || extensions.contains(ext) { return true }
        guard let type = UTType(filenameExtension: ext) else { return types.contains("*/*") }
        return types.contains { t in
            switch t {
            case "*/*": true
            case "image/*": type.conforms(to: .image)
            case "video/*": type.conforms(to: .movie)
            case "audio/*": type.conforms(to: .audio)
            default: UTType(mimeType: t).map { type.conforms(to: $0) } ?? false
            }
        }
    }
}

struct Recent: Identifiable, Sendable {
    var id = UUID()
    var name: String, date: Date
    var file: URL?
    /// A capture that was never saved: it becomes a file when it is picked.
    var png: Data?

    static let count = 5, life = 86400.0

    // MARK: Blue's own captures

    /// The last three, until Blue quits.
    @MainActor private(set) static var shots: [Recent] = []
    /// The clipboard as Blue's last capture left it: the same picture isn't offered twice.
    @MainActor private static var copied = -1

    @MainActor static func keep(_ id: UUID, _ name: String, _ png: Data) {
        copied = NSPasteboard.general.changeCount
        shots = [Recent(id: id, name: name, date: .now, png: png)] + shots.filter { $0.id != id }.prefix(2)
    }
    @MainActor static func saved(_ id: UUID, _ file: URL) {
        guard let i = shots.firstIndex(where: { $0.id == id }) else { return }
        (shots[i].file, shots[i].name, shots[i].png) = (file, file.lastPathComponent, nil)
    }

    // MARK: What there is

    /// Of the last day, newest first.
    @MainActor static func all(for page: Accepts, downloads: [DownloadItem], screenshots: URL? = screenshotsFolder) async -> [Recent] {
        var files = downloads.filter { $0.done && !$0.isPrivate }.map(\.file)
        if let dir = screenshots { files += await Task.detached { Self.screenshots(in: dir) }.value }
        let own = shots.filter { $0.file.map { FileManager.default.fileExists(atPath: $0.path) } ?? true }
        var seen = Set(own.compactMap { $0.file?.standardizedFileURL })
        let found = files.compactMap { f -> Recent? in
            guard seen.insert(f.standardizedFileURL).inserted, let date = try? FileManager.default.attributesOfItem(atPath: f.path)[.creationDate] as? Date else { return nil }
            return Recent(name: f.lastPathComponent, date: date, file: f)
        }
        return Array((own + found).filter { $0.date > .now - life && page.takes($0.name) }.sorted { $0.date > $1.date }.prefix(count))
    }

    /// Whether there is a picture to paste. Asks only what kinds of things are there, which macOS doesn't tell the user about; reading them it does.
    @MainActor static func canPaste(_ page: Accepts, _ board: NSPasteboard = .general) -> Bool {
        let types = board.types ?? []
        return page.takes("x.png") && board.changeCount != copied && !types.contains(.fileURL) && types.contains { UTType($0.rawValue)?.conforms(to: .image) == true }
    }

    /// Files macOS marked as screenshots.
    nonisolated static func screenshots(in dir: URL) -> [URL] {
        let all = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.creationDateKey], options: .skipsHiddenFiles)) ?? []
        return all.compactMap { f in (try? f.resourceValues(forKeys: [.creationDateKey]))?.creationDate.map { (f, $0) } }.filter { $0.1 > .now - life }
            .sorted { $0.1 > $1.1 }.lazy.map(\.0).filter { getxattr($0.path, "com.apple.metadata:kMDItemIsScreenCapture", nil, 0, 0, 0) > 0 }.prefix(count).map(\.self)
    }

    /// Where macOS saves them, if Blue may look there already: a question about the Desktop is no answer to a click on "Attach".
    @MainActor static var screenshotsFolder: URL? {
        let set = CFPreferencesCopyAppValue("location" as CFString, "com.apple.screencapture" as CFString) as? String
        let dir = URL(filePath: ((set ?? "~/Desktop") as NSString).expandingTildeInPath, directoryHint: .isDirectory).resolvingSymlinksInPath()
        return mayRead(dir) ? dir : nil
    }

    private static func mayRead(_ dir: URL) -> Bool {
        let home = NSHomeDirectory(), path = dir.path + "/"
        guard path.hasPrefix(home + "/") else { return false } // other disks are asked about too
        let part = String(path.dropFirst(home.count + 1).prefix { $0 != "/" })
        if part != "Library", !["Desktop", "Documents", "Downloads"].contains(part) { return true }
        typealias Ask = @convention(c) (CFString, CFDictionary?) -> Int32
        guard let tcc = dlopen("/System/Library/PrivateFrameworks/TCC.framework/TCC", RTLD_LAZY), let ask = dlsym(tcc, "TCCAccessPreflight") else { return false }
        let granted = { (what: String) in unsafeBitCast(ask, to: Ask.self)(("kTCCServiceSystemPolicy" + what) as CFString, nil) == 0 } // it only says, it never asks
        return granted("AllFiles") || part != "Library" && granted(part + "Folder")
    }

    // MARK: On its way to the page

    /// The page reads it from the disk, maybe much later. What is a day old goes with the next one.
    nonisolated static func write(_ png: Data, _ name: String) -> URL? {
        let all = FileManager.default.temporaryDirectory.appending(path: "Blue Attachments"), fm = FileManager.default
        for old in (try? fm.contentsOfDirectory(at: all, includingPropertiesForKeys: [.creationDateKey])) ?? []
        where ((try? old.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .now) < .now - life { try? fm.removeItem(at: old) }
        let dir = all.appending(path: UUID().uuidString), file = dir.appending(path: name)
        guard (try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])) != nil, (try? png.write(to: file)) != nil else { return nil }
        return file
    }

    func url() -> URL? { file ?? png.flatMap { Self.write($0, name) } }

    /// Small, and only of pictures; other files show their kind.
    func picture() -> NSImage {
        let source = png.map { CGImageSourceCreateWithData($0 as CFData, nil) } ?? file.flatMap { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true ? CGImageSourceCreateWithURL($0 as CFURL, nil) : nil }
        let small = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 160, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary
        if let source, let image = CGImageSourceCreateThumbnailAtIndex(source, 0, small) { return NSImage(cgImage: image, size: .zero) }
        return NSWorkspace.shared.icon(for: UTType(filenameExtension: (name as NSString).pathExtension) ?? .data)
    }
}

/// The row in the panel. A click attaches and closes it; where the page takes several, clicks choose and a button attaches.
struct AttachRow: View {
    let recent: [Recent], pastes: Bool, multiple: Bool
    let done: ([URL]) -> Void
    @State private var chosen: [UUID] = []

    private var urls: [URL] { chosen.compactMap { id in recent.first { $0.id == id }?.url() } }

    var body: some View {
        HStack(spacing: 6) {
            ForEach(recent) { r in
                AttachTile(recent: r, chosen: chosen.contains(r.id)) {
                    if !multiple { done([r].compactMap { $0.url() }) } else if let i = chosen.firstIndex(of: r.id) { chosen.remove(at: i) } else { chosen.append(r.id) }
                }
            }
            if pastes {
                // The system's own button: a click on it is the user's word, so macOS doesn't ask whether Blue may look.
                PasteButton(supportedContentTypes: [.image]) { items in
                    let name = L("Picture") + ".png"
                    _ = items.first?.loadDataRepresentation(for: .image) { data, _ in
                        let png = data.flatMap { NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) }
                        Task { @MainActor in done(urls + [png.flatMap { Recent.write($0, name) }].compactMap(\.self)) }
                    }
                }
                .help(L("The picture you copied")).padding(.leading, 6)
            }
            if multiple, !recent.isEmpty { Button("Attach") { done(urls) }.disabled(chosen.isEmpty).padding(.leading, 6) }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }
}

private struct AttachTile: View {
    let recent: Recent, chosen: Bool
    let pick: () -> Void
    @State private var image: NSImage?

    var body: some View {
        Button(action: pick) {
            VStack(spacing: 4) {
                Group { if let image { Image(nsImage: image).resizable().scaledToFit() } else { Color.clear } }
                    .frame(width: 64, height: 44).clipShape(.rect(cornerRadius: 4))
                Text(recent.name).font(.system(size: 11)).lineLimit(1).truncationMode(.middle).frame(width: 84)
            }
            .padding(5)
            .background(chosen ? Color.accentColor.opacity(0.25) : .clear, in: .rect(cornerRadius: 8))
            .hoverRow()
        }
        .buttonStyle(.plain).help(recent.name).accessibilityLabel(recent.name).accessibilityAddTraits(chosen ? .isSelected : [])
        .task { image = recent.picture() }
    }
}

extension NSOpenPanel {
    /// Tests answer here instead of a person.
    static var answer: ((NSOpenPanel) -> NSApplication.ModalResponse)?

    /// Asks for a page, with what is recent at the foot. Not in an agent's tab: there everything is as it was.
    func ask(for page: WKOpenPanelParameters, in tab: Tab) async -> [URL]? {
        let accepts = Accepts(page), window = tab.webView.window
        var picked: [URL]?
        if !tab.agent, !page.allowsDirectories, tab.browser?.hidesPrivate != true {
            let recent = await Recent.all(for: accepts, downloads: tab.browser?.downloads ?? []), pastes = Recent.canPaste(accepts)
            if !recent.isEmpty || pastes {
                let row = NSHostingView(rootView: AttachRow(recent: recent, pastes: pastes, multiple: page.allowsMultipleSelection) { [weak self] files in
                    guard !files.isEmpty else { return }
                    picked = files
                    self?.cancel(nil)
                })
                row.setFrameSize(row.fittingSize)
                accessoryView = row
                isAccessoryViewDisclosed = true
            }
        }
        let answer = if let answer = Self.answer { answer(self) } else if let window { await beginSheetModal(for: window) } else { runModal() }
        return picked ?? (answer == .OK ? urls : nil)
    }
}
