import SwiftUI
import WebKit

// Downloads that can be paused, and go on after a lost connection or a restart from where they stopped
// (from the start when the site can't do that).

@Observable @MainActor
final class DownloadItem: NSObject, Identifiable, WKDownloadDelegate {
    let id: UUID
    var file: URL
    /// The file the user agreed to replace: it stays until all of the new one is here.
    @ObservationIgnored var replaces: URL?
    var name: String { (replaces ?? file).lastPathComponent }
    var progress = 0.0
    var got: Int64 = 0
    var size: Int64 = 0
    var done = false
    var failed = false
    var paused = false
    var running: Bool { !done && !failed && !paused }
    /// Where it comes from and whose cookies it needs, to start again.
    let source: URL?, profile: Profile.ID?, isPrivate: Bool
    /// WebKit's note of how far it got.
    @ObservationIgnored var resume: Data?
    @ObservationIgnored fileprivate var download: WKDownload?
    @ObservationIgnored fileprivate var observation: NSKeyValueObservation?
    /// A download belongs to a web view; the tab's own may be gone by now.
    @ObservationIgnored fileprivate var host: WKWebView?

    init(id: UUID = UUID(), file: URL, source: URL? = nil, profile: Profile.ID? = nil, isPrivate: Bool = false) {
        (self.id, self.file, self.source, self.profile, self.isPrivate) = (id, file, source, profile, isPrivate)
    }

    fileprivate func follow(_ d: WKDownload) {
        d.delegate = self
        (download, resume, failed, paused) = (d, nil, false, false)
        observation = d.progress.observe(\.fractionCompleted, options: .initial) { [weak self] p, _ in
            let (v, got, size) = (p.fractionCompleted, p.completedUnitCount, p.totalUnitCount)
            Task { @MainActor in
                guard let self, self.download === d else { return }
                (self.progress, self.got, self.size) = (v, got, max(size, 0))
            }
        }
    }

    fileprivate func leave() { (download, observation, host) = (nil, nil, nil) }

    /// Asked only when it starts over: the name was settled the first time.
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
        // An error page isn't the rest of the file.
        if let code = (response as? HTTPURLResponse)?.statusCode, code >= 400 { return nil }
        try? FileManager.default.removeItem(at: file) // WebKit won't write over what is left of the first try
        return file
    }

    func downloadDidFinish(_ download: WKDownload) { Agent.browser?.finish(self, download, failed: false, resume: nil) }
    func download(_ download: WKDownload, didFailWithError error: any Error, resumeData: Data?) { Agent.browser?.finish(self, download, failed: true, resume: resumeData) }
}

extension Browser {
    /// Says where to write: over a file that is there already nothing is, the download waits beside it as "report.pdf.download".
    @discardableResult func startDownload(_ download: WKDownload, file: URL, from tab: Tab) -> URL {
        var place = file, n = 1
        while FileManager.default.fileExists(atPath: place.path) {
            place = file.deletingLastPathComponent().appending(path: file.lastPathComponent + (n == 1 ? "" : " \(n)") + ".download")
            n += 1
        }
        let item = DownloadItem(file: place, source: download.originalRequest?.url, profile: tab.profile, isPrivate: tab.isPrivate)
        if place != file { item.replaces = file }
        item.follow(download)
        downloads.insert(item, at: 0)
        fly(from: tab)
        return place
    }

    fileprivate func finish(_ item: DownloadItem, _ download: WKDownload, failed: Bool, resume: Data?) {
        guard item.download === download else { return } // paused or removed meanwhile
        item.leave()
        (item.done, item.failed, item.resume) = (!failed, failed, resume)
        if !failed { item.progress = 1 }
        if !failed, let old = item.replaces {
            item.replaces = nil
            // With the new file's own marks, "from the internet" among them. Where it can't be replaced, both stay.
            if (try? FileManager.default.replaceItemAt(old, withItemAt: item.file, options: .usingNewMetadataOnly)) != nil { item.file = old }
        }
        saveDownloads()
        store.front.show(failed ? L("Download stopped") : L("Downloaded \(item.file.lastPathComponent)"))
        if !failed { nameDownload(item) }
    }

    func pause(_ item: DownloadItem) async {
        guard item.running, let d = item.download else { return }
        item.paused = true
        item.download = nil
        item.resume = await d.cancel()
        if item.paused { item.leave() }
        saveDownloads()
    }

    func resume(_ item: DownloadItem) async {
        guard item.paused || item.failed else { return }
        let view = tabs.first { $0.isLoaded && $0.profile == item.profile && $0.isPrivate == item.isPrivate }?.webView
            ?? WKWebView(frame: .zero, configuration: Web.configuration(profile: item.profile, isPrivate: item.isPrivate))
        (item.paused, item.failed) = (false, false)
        if let data = item.resume {
            await view.goOn(from: data) { item.follow($0) }
        } else if let url = item.source, ["http", "https"].contains(url.scheme) {
            await view.fetch(URLRequest(url: url)) { item.follow($0) }
        } else {
            item.failed = true
            return show(L("The site has to offer this file again"))
        }
        item.host = view
    }

    /// Quick Look, as Space does in Finder. The panel belongs to the window, so it outlives the list.
    func look(at item: DownloadItem) {
        guard FileManager.default.fileExists(atPath: item.file.path) else { return show(L("The file is no longer there")) }
        looking = item.file
    }

    /// Out of the list; what isn't finished leaves the disk too.
    func remove(_ item: DownloadItem) {
        downloads.removeAll { $0 === item }
        guard !item.done else { return }
        let d = item.download
        item.leave()
        Task {
            _ = await d?.cancel()
            try? FileManager.default.removeItem(at: item.file)
        }
        saveDownloads()
    }

    // MARK: Over a restart

    fileprivate struct SavedDownload: Codable { var id: UUID; var file: URL; var source: URL?; var profile: Profile.ID?; var resume: Data?; var progress: Double, got: Int64, size: Int64; var replaces: URL? }

    func saveDownloads() {
        let left = downloads.filter { !$0.done && !$0.running && !$0.isPrivate }
        write(left.map { SavedDownload(id: $0.id, file: $0.file, source: $0.source, profile: $0.profile, resume: $0.resume, progress: $0.progress, got: $0.got, size: $0.size, replaces: $0.replaces) }, to: "downloads.json")
    }

    func restoreDownloads() {
        let saved: [SavedDownload] = load("downloads.json")
        downloads = saved.map { s in
            let item = DownloadItem(id: s.id, file: s.file, source: s.source, profile: s.profile)
            (item.resume, item.progress, item.got, item.size, item.paused) = (s.resume, s.progress, s.got, s.size, true)
            item.replaces = s.replaces
            return item
        }
    }

    /// Quitting: each notes how far it got.
    func pauseDownloads() async { for d in downloads where d.running { await pause(d) } }
}

struct DownloadRow: View {
    @Environment(Browser.self) private var browser
    let item: DownloadItem

    private var state: String {
        func size(_ n: Int64) -> String { n.formatted(.byteCount(style: .file)) }
        let much = item.size > 0 ? L("\(size(item.got)) of \(size(item.size))") : item.got > 0 ? size(item.got) : ""
        return [item.failed ? L("Stopped") : item.paused ? L("Paused") : "", much].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.file.path)).resizable().frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).lineLimit(1).truncationMode(.middle)
                if !item.done {
                    ProgressView(value: min(max(item.progress, 0), 1)).controlSize(.small).opacity(item.running ? 1 : 0.5)
                    if !state.isEmpty { Text(state).font(.caption).foregroundStyle(item.failed ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary)).monospacedDigit() }
                }
            }
            Spacer(minLength: 0)
            if item.done {
                Button { NSWorkspace.shared.activateFileViewerSelecting([item.file]) } label: { Icon("magnifying-glass", size: 14) }.tip(L("Show in Finder"))
            } else {
                Button { Task { if item.running { await browser.pause(item) } else { await browser.resume(item) } } } label: { Icon(item.running ? "pause-fill" : "play-fill", size: 14) }
                    .tip(item.running ? L("Pause") : L("Continue"))
                Button { browser.remove(item) } label: { Icon("x", size: 12) }.tip(L("Cancel"))
            }
        }
        .buttonStyle(Lit(side: 24))
        .contentShape(.rect)
        .onTapGesture { if item.done { NSWorkspace.shared.open(item.file) } }
        .modifier(DragsFile(file: item.done ? item.file : nil))
    }
}

/// Dragged out, the row is its file: into Finder, a letter, another app or a page.
private struct DragsFile: ViewModifier {
    let file: URL?
    func body(content: Self.Content) -> some View {
        if let file {
            content.onDrag { NSItemProvider(object: file as NSURL) } preview: { Image(nsImage: NSWorkspace.shared.icon(forFile: file.path)).resizable().frame(width: 48, height: 48) }
        } else { content }
    }
}

/// Settings → General: files of a kind ("pdf") or from a site ("figma.com") go to a folder of their own, without a question.
struct DownloadRule: Codable, Hashable {
    static let key = "downloadRules"
    /// Several with commas: "pdf, epub".
    var what: String
    var folder: String

    static var all: [DownloadRule] {
        get { Kept.value(key) ?? [] }
        set { Kept.set(newValue, key) }
    }

    func fits(_ file: String, _ hosts: [String]) -> Bool {
        what.lowercased().split(whereSeparator: { ", ;".contains($0) }).contains { word in
            let w = word.hasPrefix("*.") ? word.dropFirst(2) : word.hasPrefix(".") ? word.dropFirst() : word
            return file.lowercased().hasSuffix("." + w) || w.contains(".") && hosts.contains { $0 == w || $0.hasSuffix("." + w) }
        }
    }

    /// The first rule that fits; nil too when its folder is gone (an unplugged disk): the usual place is better than a lost file.
    static func folder(for file: String, from hosts: [String?], in rules: [DownloadRule] = all) -> URL? {
        let hosts = hosts.compactMap { $0?.lowercased() }
        return rules.first { $0.fits(file, hosts) }.map { URL(filePath: $0.folder, directoryHint: .isDirectory) }.flatMap { FileManager.default.isWritableFile(atPath: $0.path) ? $0 : nil }
    }
}

struct DownloadRules: View {
    @State private var rules = DownloadRule.all
    @State private var what = ""

    var body: some View {
        Section {
            ForEach(rules, id: \.self) { rule in
                Removable(remove: { set(rules.filter { $0 != rule }) }) {
                    Text(rule.what)
                    Spacer()
                    Text((rule.folder as NSString).abbreviatingWithTildeInPath).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            HStack {
                TextField("Kind or site", text: $what, prompt: Text("pdf, figma.com")).labelsHidden()
                Button("Choose Folder…") {
                    let panel = NSOpenPanel()
                    (panel.canChooseDirectories, panel.canChooseFiles, panel.canCreateDirectories) = (true, false, true)
                    guard panel.runModal() == .OK, let url = panel.url else { return }
                    set(rules + [DownloadRule(what: what.trimmingCharacters(in: .whitespaces), folder: url.path(percentEncoded: false))])
                    what = ""
                }
                .disabled(what.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        } header: { Text("Folders for Some Files") } footer: {
            Text("Files of this kind or from this site go straight there.").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func set(_ new: [DownloadRule]) { rules = new; DownloadRule.all = new }
}

/// A download is handed over in the step it begins in: WebKit drops one that nobody follows when the site answers, and with
/// `await` that can be before whoever asked goes on.
extension WKWebView {
    func fetch(_ request: URLRequest, _ take: @escaping @MainActor (WKDownload) -> Void) async {
        await withCheckedContinuation { c in startDownload(using: request) { take($0); c.resume() } }
    }

    func goOn(from data: Data, _ take: @escaping @MainActor (WKDownload) -> Void) async {
        await withCheckedContinuation { c in resumeDownload(fromResumeData: data) { take($0); c.resume() } }
    }
}
