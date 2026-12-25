import Foundation
import Observation

/// The user's sign-in with an agent whose maker offers it to other programs (Cursor, Grok), made for Blue alone.
/// The agent does it itself, on its maker's site in a tab, and keeps it in a home folder that only this agent reaches (Sandbox.profile).
/// Being its home, the folder also keeps out what the user set up for that agent elsewhere: rules, servers, hooks.
@Observable @MainActor
final class AgentAccount {
    let program: String, name: String
    /// Whose pages the sign-in opens.
    private let site: String
    let environment: [String: String]
    private let files: [String: String]
    private(set) var signedIn: Bool { didSet { UserDefaults.standard.set(signedIn, forKey: "signedIn." + program) } }
    private var process: Process?
    @ObservationIgnored private var opened = false
    @ObservationIgnored private var cancelled = false
    /// What the site shows too, if the agent wants the two compared.
    private(set) var code = ""
    var signingIn: Bool { process != nil }

    init(program: String, name: String, site: String, environment: [String: String] = [:], files: [String: String]) {
        (self.program, self.name, self.site, self.environment, self.files) = (program, name, site, environment, files)
        signedIn = UserDefaults.standard.bool(forKey: "signedIn." + program)
    }

    static let all = [Cursor.account, Grok.account]
    static func of(_ command: String) -> AgentAccount? { let p = Sandbox.program(command); return all.first { $0.program == p } }

    static var folder = URL.applicationSupportDirectory.appending(path: "Samesame/agent-accounts")
    var home: URL { Self.folder.appending(path: program) }

    /// Its settings, written anew at every start.
    func prepare() {
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        for (path, text) in files {
            let file = home.appending(path: path)
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Data(text.utf8).write(to: file, options: .atomic)
        }
    }

    /// The agent prints the address to sign in at and waits until that is done. `done` isn't called after `cancel`.
    func signIn(_ command: String? = nil, open: @escaping @MainActor (URL) -> Void, done: @escaping @MainActor (Bool) -> Void) {
        guard process == nil else { return }
        (opened, cancelled, code) = (false, false, "")
        prepare()
        let p = Process(), out = Pipe(), lines = LineReader()
        p.executableURL = URL(filePath: "/bin/zsh")
        p.arguments = Sandbox.arguments((command ?? program) + " login")
        p.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
        p.currentDirectoryURL = ChatSession.workDir
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = out
        p.standardError = out
        out.fileHandleForReading.readabilityHandler = { [weak self, site] h in
            let data = h.availableData
            if data.isEmpty { h.readabilityHandler = nil }
            let said = lines.feed(data), url = said.lazy.compactMap { Self.address($0, site) }.first
            let code = said.lazy.compactMap(Self.code).first
            guard url != nil || code != nil else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard let self else { return }
                if let code { self.code = code }
                if let url, !self.opened { self.opened = true; open(url) }
            } }
        }
        p.terminationHandler = { [weak self] p in
            let ok = p.terminationReason == .exit && p.terminationStatus == 0
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard let self else { return }
                self.process = nil
                guard !self.cancelled else { return }
                if ok { self.signedIn = true }
                done(ok)
            } }
        }
        do { try p.run(); process = p } catch { done(false) }
    }

    /// The address in a line of the agent's, when it is its maker's own.
    nonisolated static func address(_ line: String, _ site: String) -> URL? {
        guard let match = line.firstMatch(of: /https:\/\/[^\s\u{1B}]+/), let url = URL(string: String(match.0)), let host = url.host(), host == site || host.hasSuffix("." + site) else { return nil }
        return url
    }

    /// "Matching code: AB12" of Cursor's, "  AB12-CD34" alone on a line of Grok's.
    nonisolated static func code(_ line: String) -> String? {
        line.firstMatch(of: /code:\s+([A-Z0-9-]{4,})\b/).map { String($0.1) } ?? line.wholeMatch(of: /\s*([A-Z0-9]{4}-[A-Z0-9]{4})\s*/).map { String($0.1) }
    }

    func cancel() {
        cancelled = true
        process?.terminate()
    }

    func signOut() {
        cancel()
        signedIn = false
        try? FileManager.default.removeItem(at: home)
    }

    /// The agent said that its sign-in no longer holds.
    func expired() { signedIn = false }
}
