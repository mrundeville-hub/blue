import Darwin
import Foundation

// "lo", "localhost" or a port in the field: the web servers this user runs on this Mac, "localhost:5173  shop". The kernel is asked
// who listens (libproc), only while such text stands in the open field.

struct LocalServer: Equatable, Sendable {
    let port: Int
    /// The folder it was started in.
    let place: String
    var url: URL { URL(string: "http://localhost:\(port)/")! }

    /// Which ports the typed text means: those that begin with this, "" for all; nil when it means something else.
    nonisolated static func ports(for text: String) -> String? {
        var s = text.trimmingCharacters(in: .whitespaces).lowercased()
        if s.hasPrefix("http://") { s.removeFirst(7) }
        for host in ["localhost", "127.0.0.1"] {
            if s.count > (host == "localhost" ? 1 : 3), host.hasPrefix(s) { return "" }
            if s.hasPrefix(host + ":") { s.removeFirst(host.count + 1); return s.allSatisfy(\.isNumber) ? s : nil }
        }
        return (2...5).contains(s.count) && s.utf8.allSatisfy { (48...57).contains($0) } ? s : nil
    }

    static func find(_ ports: String) async -> [LocalServer] {
        await withCheckedContinuation { c in queue.async { c.resume(returning: look(ports)) } }
    }

    // MARK: On `queue`

    /// Somebody listening: which process (by its start too, numbers come again), on which port, and whether on the newer kind of address.
    struct Listener: Hashable { let pid: Int32, started: UInt64, port: Int, six: Bool; var folder = "" }

    private static let library = NSHomeDirectory() + "/Library/"
    private static let queue = DispatchQueue(label: "samesame.servers", qos: .userInitiated)
    nonisolated(unsafe) private static var seen: (at: ContinuousClock.Instant, all: [Listener])?
    /// Whether it speaks HTTP. Each is asked once in its life.
    nonisolated(unsafe) private static var speaks: [Listener: Bool] = [:]

    private static func look(_ ports: String) -> [LocalServer] {
        let all: [Listener]
        if let seen, seen.at.duration(to: .now) < .seconds(5) { all = seen.all } else {
            all = listeners()
            seen = (.now, all)
            speaks = speaks.filter { all.contains($0.key) }
        }
        let meant = all.filter { String($0.port).hasPrefix(ports) }, new = meant.filter { speaks[$0] == nil }
        let answers = UnsafeMutableBufferPointer<Bool>.allocate(capacity: new.count)
        defer { answers.deallocate() }
        nonisolated(unsafe) let (asked, said) = (new, answers)
        DispatchQueue.concurrentPerform(iterations: new.count) { i in said[i] = speaksHTTP(asked[i]) }
        for (i, l) in new.enumerated() { speaks[l] = answers[i] }
        var had = Set<Int>()
        return meant.filter { speaks[$0] == true && had.insert($0.port).inserted }.map { LocalServer(port: $0.port, place: $0.folder) }
    }

    /// This user's processes that wait for connections, by port. Apps and the system's own (AirPlay answers on 5000 and 7000) work in "/" or
    /// in the Library, and are left alone.
    static func listeners() -> [Listener] {
        let size = Int(proc_listpids(UInt32(PROC_UID_ONLY), getuid(), nil, 0)) / MemoryLayout<Int32>.size
        var pids = [Int32](repeating: 0, count: size + 32)
        let found = Int(proc_listpids(UInt32(PROC_UID_ONLY), getuid(), &pids, Int32(pids.count * MemoryLayout<Int32>.size))) / MemoryLayout<Int32>.size
        return pids.prefix(max(0, found)).filter { $0 > 0 }.flatMap(listeners).sorted { ($0.port, $0.pid) < ($1.port, $1.pid) }
    }

    private static func listeners(_ pid: Int32) -> [Listener] {
        var info = proc_vnodepathinfo()
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, Int32(MemoryLayout<proc_vnodepathinfo>.size)) > 0 else { return [] }
        let folder = withUnsafeBytes(of: &info.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        guard folder != "/", !folder.isEmpty, !folder.hasPrefix(library) else { return [] }
        let room = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard room > 0 else { return [] }
        var files = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(room) / MemoryLayout<proc_fdinfo>.size)
        let got = Int(proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &files, room)) / MemoryLayout<proc_fdinfo>.size
        let ports: [(Int, Bool)] = files.prefix(max(0, got)).filter { $0.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) }.compactMap { f in
            var s = socket_fdinfo()
            guard proc_pidfdinfo(pid, f.proc_fd, PROC_PIDFDSOCKETINFO, &s, Int32(MemoryLayout<socket_fdinfo>.size)) > 0,
                  s.psi.soi_kind == SOCKINFO_TCP, s.psi.soi_proto.pri_tcp.tcpsi_state == TSI_S_LISTEN else { return nil }
            let at = s.psi.soi_proto.pri_tcp.tcpsi_ini
            return (Int(UInt16(truncatingIfNeeded: at.insi_lport).byteSwapped), at.insi_vflag & UInt8(INI_IPV4) == 0)
        }
        guard !ports.isEmpty else { return [] }
        var about = proc_bsdinfo()
        proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &about, Int32(MemoryLayout<proc_bsdinfo>.size))
        // Started from the home folder, it has only its program's name.
        let name = folder == NSHomeDirectory() ? withUnsafeBytes(of: about.pbi_name) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) } : (folder as NSString).lastPathComponent
        return ports.map { Listener(pid: pid, started: about.pbi_start_tvsec * 1_000_000 + about.pbi_start_tvusec, port: $0.0, six: $0.1, folder: name) }
    }

    /// One HEAD, so that a database isn't offered as a page. Whoever says something else or hangs up isn't a web server; one still
    /// silent is building its page.
    /// ponytail: a server that speaks only https hangs up too and isn't listed.
    private static func speaksHTTP(_ l: Listener) -> Bool {
        let s = socket(l.six ? AF_INET6 : AF_INET, SOCK_STREAM, 0)
        guard s >= 0 else { return false }
        defer { close(s) }
        var wait = timeval(tv_sec: 0, tv_usec: 400_000), on: Int32 = 1
        setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(s, SOL_SOCKET, SO_SNDTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        let port = in_port_t(l.port).bigEndian
        var four = sockaddr_in(), six = sockaddr_in6()
        (four.sin_family, four.sin_port, four.sin_addr.s_addr) = (sa_family_t(AF_INET), port, UInt32(INADDR_LOOPBACK).bigEndian)
        (six.sin6_family, six.sin6_port, six.sin6_addr) = (sa_family_t(AF_INET6), port, in6addr_loopback)
        func join<A>(_ a: inout A) -> Bool { withUnsafeBytes(of: &a) { connect(s, $0.baseAddress!.assumingMemoryBound(to: sockaddr.self), socklen_t($0.count)) } == 0 }
        guard l.six ? join(&six) : join(&four) else { return false }
        let ask = Array("HEAD / HTTP/1.0\r\n\r\n".utf8)
        guard send(s, ask, ask.count, 0) == ask.count else { return false }
        var said = [UInt8](repeating: 0, count: 5)
        let n = recv(s, &said, said.count, MSG_WAITALL)
        return n < 0 ? errno == EAGAIN : said == Array("HTTP/".utf8)
    }
}
