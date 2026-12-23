import Foundation
import Testing

/// scripts/release.sh, in a repository of its own and with stand-ins for everything it calls.
@Test func aFailedReleaseLeavesNothing() throws {
    let fm = FileManager.default, dir = fm.temporaryDirectory.appending(path: "release-\(UUID())")
    defer { try? fm.removeItem(at: dir) }
    try fm.createDirectory(at: dir.appending(path: "bin"), withIntermediateDirectories: true)
    let real = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: "scripts/release.sh")
    func sh(_ script: String) throws -> (ok: Bool, out: String) {
        let p = Process(), out = Pipe()
        p.executableURL = URL(filePath: "/bin/sh")
        p.arguments = ["-c", script]
        p.currentDirectoryURL = dir
        p.environment = ["PATH": dir.path + "/bin:/usr/bin:/bin", "HOME": dir.path, "GIT_CONFIG_NOSYSTEM": "1"]
        (p.standardOutput, p.standardError) = (out, FileHandle.nullDevice)
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus == 0, String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }
    #expect(try sh("""
        for c in swift gh; do printf '#!/bin/sh\\n[ ! -e "$HOME/%s-fails" ] && echo "%s $*" >> "$HOME/log"' $c $c > bin/$c; done; chmod +x bin/*
        git config --global user.name t; git config --global user.email t@example.com; git config --global init.defaultBranch main
        git init -q --bare origin; git init -q work; cd work; mkdir scripts; cp '\(real.path)' scripts/release.sh
        printf '#!/bin/sh\\n[ ! -e "$HOME/build-fails" ] && echo "build $VERSION" >> "$HOME/log"' > scripts/package.sh; chmod +x scripts/*
        echo 0.2.9 > VERSION; git add .; git commit -qm a; git tag v0.2.9; git remote add origin ../origin; git push -q --tags origin main
        """).ok)
    func release() throws -> Bool { try sh("work/scripts/release.sh news").ok }
    let state = "cd work; git status --porcelain; git rev-list --count HEAD; cat VERSION"
    for step in ["swift", "build"] {
        #expect(try sh("touch \(step)-fails").ok)
        #expect(try !release())
        #expect(try sh(state).out == "1\n0.2.9", "\(step)")
        #expect(try sh("rm \(step)-fails").ok)
    }
    #expect(try sh("cat log").out == "swift test") // never built what failed its tests
    #expect(try sh("touch gh-fails").ok)
    #expect(try !release()) // GitHub didn't take it: the number is written, and the next try uses it
    #expect(try sh("rm gh-fails log").ok)
    #expect(try release())
    #expect(try sh(state).out == "2\n0.2.10")
    let log = try sh("cat log").out
    #expect(log.hasPrefix("swift test\nbuild 0.2.10\ngh release create v0.2.10"))
}
