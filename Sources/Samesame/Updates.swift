import Security
import SwiftUI

/// A newer Blue: the latest release on GitHub, asked once a week. Nothing about the user goes along. A Blue in Applications
/// fetches it, checks that it is signed with the very key this one is, and takes its place when Blue quits.
/// Anywhere else (a build being worked on) the release's page opens instead.
@Observable @MainActor
final class Updates {
    static let shared = Updates()
    static let key = "checkUpdates"
    nonisolated static let repo = "mrundeville-hub/blue"
    static var on: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    struct Release: Equatable { let version: String, page: URL; var zip: URL? }
    private(set) var new: Release?
    /// Fetched and checked, waiting for the quit.
    private(set) var ready: URL?
    private(set) var checking = false
    /// This copy replaces itself; one that can't (a build being worked on) only shows the release's page.
    static let replaces = installed != nil
    /// When to ask next; kept, so that a start of Blue isn't a reason to ask.
    private static let nextKey = "nextUpdateCheck", week = 7 * 86400.0
    @ObservationIgnored private var next = UserDefaults.standard.object(forKey: nextKey) as? Date ?? .distantPast
    /// Whether it is time. A date further off than a week comes from a clock that was wrong.
    nonisolated static func isDue(_ next: Date, now: Date = .now) -> Bool { next <= now || next > now + 7 * 86400 + 60 }

    static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "" }

    /// "0.10.0" is newer than "0.9".
    nonisolated static func isNewer(_ a: String, than b: String) -> Bool {
        func parts(_ s: String) -> [Int] { s.drop { !$0.isNumber }.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 } }
        let (x, y) = (parts(a), parts(b))
        guard !x.isEmpty, !y.isEmpty else { return false } // "dev"
        for i in 0..<max(x.count, y.count) {
            let (l, r) = (i < x.count ? x[i] : 0, i < y.count ? y[i] : 0)
            if l != r { return l > r }
        }
        return false
    }

    nonisolated static func release(_ data: Data) -> Release? {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let tag = j["tag_name"] as? String,
              let page = (j["html_url"] as? String).flatMap(URL.init), page.scheme == "https", page.host() == "github.com" else { return nil }
        let zip = (j["assets"] as? [[String: Any]])?.compactMap { ($0["browser_download_url"] as? String).flatMap(URL.init) }
            .first { $0.scheme == "https" && $0.host() == "github.com" && $0.pathExtension == "zip" }
        return Release(version: String(tag.drop { !$0.isNumber }), page: page, zip: zip)
    }

    func regularly() {
        guard Self.on, Self.isDue(next), !Self.version.isEmpty else { return }
        Task { await check() }
    }

    /// What to tell the user who asked.
    @discardableResult
    func check() async -> String {
        guard !checking else { return L("Checking…") }
        checking = true
        defer { checking = false }
        next = .now + 3600 // no answer, or the new one can't be had: again in an hour
        guard let r = await Self.latest() else { return L("Can't reach GitHub, or there is no release yet") }
        let newer = Self.isNewer(r.version, than: Self.version) ? r : nil
        if newer != new { (new, ready) = (newer, nil) } // a still newer one takes the place of the one that waits
        guard let new else {
            next = .now + Self.week
            UserDefaults.standard.set(next, forKey: Self.nextKey)
            return L("This is the newest Blue")
        }
        if ready == nil, let app = Self.installed { ready = await Self.fetch(new, for: app) }
        if ready != nil || Self.installed == nil { next = .now + Self.week } // not kept: if this one never gets in, the next start asks again
        return ready == nil ? (Self.replaces ? L("Couldn't download Blue \(new.version)") : L("Blue \(new.version) is out")) : L("Blue \(new.version) is ready: it takes over when you quit")
    }

    /// This app, if it is one that may be replaced.
    static var installed: URL? {
        let app = Bundle.main.bundleURL.resolvingSymlinksInPath(), dir = app.deletingLastPathComponent().path
        return app.pathExtension == "app" && [ "/Applications", NSHomeDirectory() + "/Applications" ].contains(dir) && FileManager.default.isWritableFile(atPath: dir) ? app : nil
    }

    nonisolated private static func fetch(_ r: Release, for app: URL) async -> URL? {
        let dir = await Browser.dir.appending(path: "Update"), fm = FileManager.default
        try? fm.removeItem(at: dir)
        guard let zip = r.zip, (try? fm.createDirectory(at: dir, withIntermediateDirectories: true)) != nil else { return nil }
        let file = dir.appending(path: "Blue.zip")
        if let (got, response) = try? await URLSession.shared.download(from: zip), (response as? HTTPURLResponse)?.statusCode == 200 {
            try? fm.moveItem(at: got, to: file)
        } else {
            _ = await gh(["release", "download", "v" + r.version, "-R", repo, "-p", zip.lastPathComponent, "-O", file.path])
        }
        guard await run("/usr/bin/ditto", ["-x", "-k", file.path, dir.path]) != nil else { return nil }
        try? fm.removeItem(at: file)
        guard let new = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil))?.first(where: { $0.pathExtension == "app" }) else { return nil }
        return isOurs(new, as: app) && Bundle(url: new)?.infoDictionary?["CFBundleShortVersionString"] as? String == r.version ? new : nil
    }

    /// Whole, and signed by whoever signed `app`: whatever GitHub hands out, nothing else gets in.
    nonisolated static func isOurs(_ new: URL, as app: URL) -> Bool {
        var mine: SecStaticCode?, theirs: SecStaticCode?, rule: SecRequirement?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &mine) == errSecSuccess, let mine,
              SecCodeCopyDesignatedRequirement(mine, [], &rule) == errSecSuccess, let rule,
              SecStaticCodeCreateWithPath(new as CFURL, [], &theirs) == errSecSuccess, let theirs else { return false }
        return SecStaticCodeCheckValidity(theirs, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode), rule) == errSecSuccess
    }

    @ObservationIgnored private var reopens = false
    func restart() {
        reopens = true
        NSApp.terminate(nil)
        reopens = false // still here: the quit was called off
    }

    /// At the very end of a quit: the new one takes this one's place.
    func install() {
        guard let ready, let app = Self.installed, Self.isOurs(ready, as: app) else { return }
        if Self.swap(app, with: ready), reopens { Self.openAfterQuit(app) }
    }

    private static func openAfterQuit(_ app: URL) {
        let p = Process()
        p.executableURL = URL(filePath: "/bin/sh")
        p.arguments = ["-c", "while kill -0 \"$0\" 2>/dev/null; do sleep 0.1; done; open \"$1\"", "\(getpid())", app.path]
        try? p.run()
    }

    /// Blue was IKB up to 0.2.16, and an update keeps the place of the old copy: at its first start the new one moves to its own
    /// name and opens from there. ponytail: a link that start was for is lost, once.
    static func takeName() -> Bool {
        guard let app = installed, app.lastPathComponent == "IKB.app" else { return false }
        let login = LoginItem.on
        if login { _ = LoginItem.set(false) }
        let new = rename(app)
        if login { UserDefaults.standard.set(true, forKey: loginKey) } // macOS remembers the path: asked for again from the new one
        if let new { openAfterQuit(new) }
        return new != nil
    }
    private static let loginKey = "openAtLoginAgain"
    static func restoreLogin() {
        guard UserDefaults.standard.bool(forKey: loginKey) else { return }
        UserDefaults.standard.removeObject(forKey: loginKey)
        _ = LoginItem.set(true)
    }

    /// The old name stays as a hidden link: agents, the terminal and the Dock know the app by it.
    nonisolated static func rename(_ app: URL) -> URL? {
        let new = app.deletingLastPathComponent().appending(path: "Blue.app"), fm = FileManager.default
        guard !fm.fileExists(atPath: new.path), (try? fm.moveItem(at: app, to: new)) != nil else { return nil }
        try? fm.createSymbolicLink(atPath: app.path, withDestinationPath: "Blue.app")
        lchflags(app.path, UInt32(UF_HIDDEN))
        return new
    }

    nonisolated static func swap(_ app: URL, with new: URL) -> Bool {
        let old = new.deletingLastPathComponent().appending(path: "Old.app"), fm = FileManager.default
        try? fm.removeItem(at: old)
        guard (try? fm.moveItem(at: app, to: old)) != nil else { return false }
        guard (try? fm.moveItem(at: new, to: app)) != nil else { try? fm.moveItem(at: old, to: app); return false }
        try? fm.removeItem(at: old)
        return true
    }

    private static func latest() async -> Release? {
        var q = URLRequest(url: URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!)
        q.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        q.setValue("Blue", forHTTPHeaderField: "User-Agent")
        if let (data, response) = try? await URLSession.shared.data(for: q), (response as? HTTPURLResponse)?.statusCode == 200 { return release(data) }
        return await gh(["api", "repos/\(repo)/releases/latest"]).flatMap(release)
    }

    /// When GitHub turns down strangers (too many questions from one address), the user's own `gh` may still get through.
    nonisolated private static func gh(_ arguments: [String]) async -> Data? {
        guard let gh = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh"].first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { return nil }
        return await run(gh, arguments)
    }

    nonisolated private static func run(_ program: String, _ arguments: [String]) async -> Data? {
        await Task.detached {
            let p = Process(), out = Pipe()
            p.executableURL = URL(filePath: program)
            p.arguments = arguments
            p.standardOutput = out
            p.standardError = FileHandle.nullDevice
            guard (try? p.run()) != nil else { return nil }
            let data = out.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return p.terminationStatus == 0 ? data : nil
        }.value
    }
}

/// A new version: on its way, here and waiting for a restart, or not to be had just now.
struct UpdateBar: View {
    enum Stage { case coming, ready, failed }
    let version: String
    let stage: Stage
    private var words: String {
        switch stage {
        case .coming: L("Downloading Blue \(version)")
        case .ready: L("Blue \(version) is ready")
        case .failed: L("Couldn't download")
        }
    }
    var body: some View {
        HStack(spacing: 8) {
            Text(words).lineLimit(1)
            Spacer(minLength: 0)
            if stage == .coming { ProgressView().controlSize(.small).environment(\.colorScheme, .dark).padding(.trailing, 6) } else {
                Button { if stage == .ready { Updates.shared.restart() } else { Task { await Updates.shared.check() } } } label: {
                    Text(stage == .ready ? L("Restart") : L("Retry")).foregroundStyle(AgentMark.blue).padding(.horizontal, 10).frame(height: 22).background(.white, in: .capsule).contentShape(.capsule)
                }
                .buttonStyle(.plain)
            }
        }
        .font(.system(size: 12, weight: .medium)).foregroundStyle(.white)
        .padding(.leading, 12).padding(.trailing, 6).frame(height: 34)
        .background(AgentMark.blue, in: .rect(cornerRadius: 10))
        .help(stage == .ready ? L("Restarts into the new version; your tabs stay. Or it takes over when you quit") : "")
    }
}
