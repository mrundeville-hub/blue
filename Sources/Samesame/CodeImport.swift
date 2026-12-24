import AVFoundation
import SwiftUI
import Vision

// Sign-in codes from Google Authenticator, all at once: its "Export accounts" shows QR codes, up to ten accounts in each.
// They come by the Mac's camera or a picture. A plain QR code of one site is read as well.

struct CodeBatch {
    var codes: [CodeSource] = []
    /// Kinds Blue doesn't make: those that count uses instead of time.
    var skipped = 0
    /// Which of how many QR codes of one export this is.
    var part = 0, parts = 1

    /// What such a QR code says, or nil. `known`: the user's sites, to tell which one an account is for.
    init?(_ text: String, known: [String] = []) {
        guard let c = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        func q(_ name: String) -> String? { c.queryItems?.first { $0.name == name }?.value }
        if c.scheme == "otpauth" {
            let label = c.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).split(separator: ":", maxSplits: 1).map(String.init)
            let site = Self.site(q("issuer") ?? (label.count > 1 ? label[0] : ""), known)
            if let code = CodeSource(text, host: site) { codes = [code] } else if c.host == "hotp" { skipped = 1 } else { return nil }
            return
        }
        guard c.scheme == "otpauth-migration", let data = q("data").flatMap({ Data(base64Encoded: $0) }), let all = Self.fields([UInt8](data)[...]) else { return nil }
        for f in all {
            switch f.n {
            case 1:
                guard let account = Self.fields(f.bytes) else { return nil }
                if let code = Self.code(account, known) { codes.append(code) } else { skipped += 1 }
            case 3: parts = max(1, f.int)
            case 4: part = f.int
            default: break
            }
        }
        guard !codes.isEmpty || skipped > 0 else { return nil }
    }

    /// secret 1, name 2, issuer 3, algorithm 4 (SHA1, SHA256, SHA512, MD5), digits 5 (six, eight), type 6 (by count, by time).
    private static func code(_ account: [Field], _ known: [String]) -> CodeSource? {
        func int(_ n: Int) -> Int { account.last { $0.n == n }?.int ?? 0 }
        func text(_ n: Int) -> String { String(decoding: account.last { $0.n == n }?.bytes ?? [], as: UTF8.self) }
        let names = text(2).split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        let issuer = text(3).isEmpty && names.count > 1 ? names[0] : text(3)
        guard int(6) == 2, (0...3).contains(int(4)), (0...2).contains(int(5)),
              var code = CodeSource(base32(account.last { $0.n == 1 }?.bytes ?? []), host: site(issuer, known)) else { return nil }
        code.user = names.last ?? ""
        code.algorithm = ["SHA1", "SHA1", "SHA256", "SHA512"][int(4)]
        code.digits = int(5) == 2 ? 8 : 6
        return code
    }

    /// "GitHub" is github.com. One of the user's own sites of that name goes first; the user sees them all before they are kept.
    static func site(_ issuer: String, _ known: [String]) -> String {
        let name = issuer.trimmingCharacters(in: .whitespaces).lowercased()
        if name.contains("."), !name.contains(" ") { return (URL(string: "https://" + name)?.host() ?? name).replacing(/^www\./, with: "") }
        let word = name.filter { $0.isLetter || $0.isNumber }
        if let own = known.map(registrable).first(where: { $0.split(separator: ".").first?.filter { $0 != "-" } ?? "" == word }) { return own }
        return word.isEmpty || !word.allSatisfy(\.isASCII) ? "" : word + ".com"
    }

    static func base32(_ bytes: ArraySlice<UInt8>) -> String {
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
        var held = 0, bits = 0, out = ""
        for b in bytes {
            held = (held << 8 | Int(b)) & 0xFFFF
            bits += 8
            while bits >= 5 { bits -= 5; out.append(letters[held >> bits & 31]) }
        }
        if bits > 0 { out.append(letters[held << (5 - bits) & 31]) }
        return out
    }

    private typealias Field = (n: Int, int: Int, bytes: ArraySlice<UInt8>)
    /// A protocol buffer's fields; nil where it is cut or broken.
    private static func fields(_ data: ArraySlice<UInt8>) -> [Field]? {
        var rest = data, out: [Field] = []
        func number() -> Int? {
            var v: UInt64 = 0
            for shift in stride(from: 0, to: 64, by: 7) {
                guard let b = rest.popFirst() else { return nil }
                v |= UInt64(b & 0x7F) << UInt64(shift)
                if b < 0x80 { return Int(truncatingIfNeeded: v) }
            }
            return nil
        }
        while !rest.isEmpty {
            guard let key = number() else { return nil }
            switch key & 7 {
            case 0:
                guard let v = number() else { return nil }
                out.append((key >> 3, v, []))
            case 2:
                guard let n = number(), n >= 0, n <= rest.count else { return nil }
                out.append((key >> 3, 0, rest.prefix(n)))
                rest = rest.dropFirst(n)
            default: return nil
            }
        }
        return out
    }

    /// The QR codes in a picture.
    static func read(_ picture: CGImage) -> [String] {
        let find = VNDetectBarcodesRequest()
        find.symbologies = [.qr]
        try? VNImageRequestHandler(cgImage: picture).perform([find])
        return (find.results ?? []).compactMap(\.payloadStringValue)
    }
}

struct CodeImport: View {
    @Environment(Browser.self) private var browser
    @Environment(\.dismiss) private var dismiss
    let saved: [CodeSource]
    let add: ([CodeSource]) -> Void
    @State private var found: [CodeSource] = []
    @State private var seen: Set<Int> = []
    @State private var parts = 1
    @State private var note: String?
    @State private var camera = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Codes from Google Authenticator").font(.headline)
            Text("On the phone: the menu of Google Authenticator → Transfer accounts → Export accounts. Hold the QR code to this Mac's camera, or choose a screenshot of it, and delete the screenshot afterwards: whoever has it has your codes.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Choose Pictures…", action: choose)
                Button(camera ? "Stop Camera" : "Use Camera") { Task { await look() } }
            }
            if camera { CodeCamera { take([$0]) }.frame(height: 240).clipShape(.rect(cornerRadius: 10)) }
            if parts > 1, seen.count < parts { Text("\(seen.count) of \(parts) QR codes read. Show the next one.").foregroundStyle(.orange) }
            if let note { Text(note).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            if !found.isEmpty {
                Text("Check the sites: Blue puts a code in only there.").foregroundStyle(.secondary)
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach($found) { $c in
                            Removable(remove: { found.removeAll { $0.id == c.id } }) {
                                TextField("Site", text: $c.host, prompt: Text("github.com").foregroundStyle(.tertiary)).labelsHidden().frame(width: 180)
                                Text(c.user).foregroundStyle(.secondary).lineLimit(1)
                                Spacer()
                            }
                        }
                    }
                }
                .frame(maxHeight: 260).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(found.isEmpty ? "Add" : "Add \(found.count) Codes") {
                    add(found.map { c in var c = c; c.host = CodesSection.host(c.host); return c })
                    dismiss()
                }
                .keyboardShortcut(.defaultAction).disabled(found.isEmpty || found.contains { CodesSection.host($0.host).isEmpty })
            }
        }
        .padding(20).frame(width: 480)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        take(panel.urls.flatMap { NSImage(contentsOf: $0)?.cgImage(forProposedRect: nil, context: nil, hints: nil).map(CodeBatch.read) ?? [] })
    }

    private func look() async {
        guard !camera else { camera = false; return }
        guard AVCaptureDevice.default(for: .video) != nil else { note = L("This Mac has no camera."); return }
        if await AVCaptureDevice.requestAccess(for: .video) { (camera, note) = (true, nil) } else { note = L("Blue isn't allowed to use the camera: System Settings → Privacy & Security → Camera.") }
    }

    private func take(_ texts: [String]) {
        let known = Passwords.hosts() + browser.tabs.compactMap { $0.isPrivate ? nil : $0.url?.host() } + browser.bookmarks.compactMap { $0.url.host() }
        let batches = texts.compactMap { CodeBatch($0, known: known) }
        guard !batches.isEmpty else { note = L("There is no QR code with sign-in codes here."); return }
        for b in batches {
            if b.parts > 1 { parts = b.parts; seen.insert(b.part) }
            for c in b.codes where !(saved + found).contains(where: { CodeSource.base32($0.secret) == CodeSource.base32(c.secret) }) { found.append(c) }
        }
        let skipped = batches.reduce(0) { $0 + $1.skipped }
        note = skipped > 0 ? L("Left out: \(skipped) of a kind Blue can't make.") : found.isEmpty ? L("Blue has all of these already.") : nil
        if seen.count >= parts { camera = false }
    }
}

/// The Mac's camera, looking for a QR code; it is off as soon as this is off the screen.
private struct CodeCamera: NSViewRepresentable {
    let found: (String) -> Void

    final class Finder: NSView, @preconcurrency AVCaptureMetadataOutputObjectsDelegate {
        nonisolated(unsafe) let session = AVCaptureSession()
        var found: (String) -> Void = { _ in }
        private var last = ""

        func start() {
            guard let camera = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input) else { return }
            session.addInput(input)
            let out = AVCaptureMetadataOutput()
            guard session.canAddOutput(out) else { return }
            session.addOutput(out)
            out.setMetadataObjectsDelegate(self, queue: .main)
            out.metadataObjectTypes = out.availableMetadataObjectTypes.filter { $0 == .qr }
            let picture = AVCaptureVideoPreviewLayer(session: session)
            picture.videoGravity = .resizeAspectFill
            (layer, wantsLayer) = (picture, true)
            run(true)
        }
        /// Starting and stopping take a while, so not on the main thread; one after the other.
        private static let queue = DispatchQueue(label: "blue.codes.camera")
        func run(_ on: Bool) { Self.queue.async { [self] in if on { session.startRunning() } else { session.stopRunning() } } }

        func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
            for text in objects.compactMap({ ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }) where text != last {
                last = text
                found(text)
            }
        }
    }
    func makeNSView(context: Context) -> Finder { let v = Finder(); v.found = found; v.start(); return v }
    func updateNSView(_ view: Finder, context: Context) { view.found = found }
    static func dismantleNSView(_ view: Finder, coordinator: ()) { view.run(false) }
}
