import AVFoundation
import NaturalLanguage
import SwiftUI
import WebKit

/// Reads the page (its article, or what is selected) with the Mac's own voices. Nothing leaves the Mac.
@Observable @MainActor
final class ReadAloud: NSObject {
    static let shared = ReadAloud()
    static let speeds: [(String, Float)] = [("Slower", 0.43), ("Normal", 0.5), ("Faster", 0.55), ("Fastest", 0.6)]

    private(set) weak var tab: Tab?
    private(set) var title = ""
    private(set) var paused = false
    /// What is being read now, by paragraph.
    private(set) var at = 0
    var speed = UserDefaults.standard.object(forKey: "readAloudSpeed") as? Float ?? 0.5 {
        didSet { UserDefaults.standard.set(speed, forKey: "readAloudSpeed"); if tab != nil { say(from: at) } }
    }
    @ObservationIgnored var volume: Float = 1
    @ObservationIgnored private(set) var parts: [String] = []
    @ObservationIgnored private var voice: AVSpeechSynthesisVoice?
    @ObservationIgnored private var synthesizer: AVSpeechSynthesizer?
    @ObservationIgnored private var saying: AVSpeechUtterance?

    static func toggle(_ tab: Tab, _ browser: Browser) {
        if shared.tab === tab { return shared.stop() }
        guard !tab.isInternal, let library = Reader.library else { return }
        Task {
            let parts = try? await tab.webView.callAsyncJavaScript(text(library), contentWorld: .defaultClient) as? [String]
            guard let parts, !parts.isEmpty else { return browser.show(L("Nothing to read on this page")) }
            shared.start(parts, tab)
        }
    }

    func start(_ parts: [String], _ tab: Tab) {
        stop()
        (self.parts, self.tab, title) = (parts, tab, tab.displayTitle)
        voice = Self.voice(for: parts.joined(separator: "\n"))
        say(from: 0)
    }

    /// The best installed voice of the text's language; the Mac's own choice when the language has no voice.
    static func voice(for text: String) -> AVSpeechSynthesisVoice? {
        guard let language = NLLanguageRecognizer.dominantLanguage(for: String(text.prefix(4000)))?.rawValue else { return nil }
        let usual = AVSpeechSynthesisVoice(language: language)
        let all = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.prefix { $0 != "-" } == language.prefix { $0 != "-" } }
        let best = all.max { $0.quality.rawValue < $1.quality.rawValue }
        return best.map { $0.quality.rawValue > (usual?.quality.rawValue ?? 0) ? $0 : usual ?? $0 } ?? usual
    }

    private func say(from i: Int) {
        saying = nil
        synthesizer?.stopSpeaking(at: .immediate)
        guard parts.indices.contains(i) else { return stop() }
        if synthesizer == nil { synthesizer = AVSpeechSynthesizer(); synthesizer?.delegate = self }
        (at, paused) = (i, false)
        let u = AVSpeechUtterance(string: parts[i])
        (u.voice, u.rate, u.volume, u.postUtteranceDelay) = (voice, speed, volume, 0.15)
        saying = u
        synthesizer?.speak(u)
    }

    func pause() {
        paused.toggle()
        if paused { synthesizer?.pauseSpeaking(at: .word) } else { synthesizer?.continueSpeaking() }
    }

    func skip(_ step: Int) { say(from: max(0, at + step)) }

    func stop() {
        (saying, tab, parts, paused) = (nil, nil, [], false)
        synthesizer?.stopSpeaking(at: .immediate)
        synthesizer = nil // the voice's memory goes with it
    }

    private static func text(_ library: String) -> String { #"""
        const tidy = list => list.map(s => s.replace(/\[\d+\]/g, '').replace(/\s+/g, ' ').trim()).filter(s => /[\p{L}\d]/u.test(s));
        const picked = String(getSelection());
        if (picked.trim()) return tidy(picked.split(/\n+/));
        \#(library)
        const a = new Readability(document.cloneNode(true)).parse();
        if (a && a.content && a.length >= 300) {
          const blocks = 'h1, h2, h3, h4, h5, p, li, blockquote, pre, td';
          const body = new DOMParser().parseFromString(a.content, 'text/html').body;
          const said = tidy([...body.querySelectorAll(blocks)].filter(e => !e.querySelector(blocks)).map(e => e.textContent));
          if (said.length) return tidy([a.title || '']).concat(said);
        }
        return tidy((document.body?.innerText || '').split(/\n+/)).slice(0, 1000);
        """#
    }
}

extension ReadAloud: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let done = ObjectIdentifier(utterance)
        Task { @MainActor in if let saying, ObjectIdentifier(saying) == done { say(from: at + 1) } }
    }
}

/// At the bottom of the window while a page is read.
struct ReadAloudBar: View {
    @Environment(Browser.self) private var browser
    private var reading: ReadAloud { .shared }

    var body: some View {
        if let tab = reading.tab, (tab.browser ?? browser) === browser {
            HStack(spacing: 14) {
                Button { browser.selectedID = tab.id } label: { Text(reading.title).lineLimit(1) }.help(L("Show the tab"))
                Button { reading.skip(-1) } label: { Icon("skip-back-fill", size: 14) }.tip(L("Previous paragraph"))
                Button { reading.pause() } label: { Icon(reading.paused ? "play-fill" : "pause-fill", size: 16) }.tip(reading.paused ? L("Go on") : L("Pause"))
                Button { reading.skip(1) } label: { Icon("skip-forward-fill", size: 14) }.tip(L("Next paragraph"))
                Menu {
                    ForEach(ReadAloud.speeds, id: \.1) { name, speed in
                        Toggle(named(name), isOn: Binding(get: { reading.speed == speed }, set: { _ in reading.speed = speed }))
                    }
                } label: { Text(named(ReadAloud.speeds.first { $0.1 == reading.speed }?.0 ?? "Normal")).font(.callout) }
                    .menuStyle(.button).menuIndicator(.hidden).fixedSize().help(L("Speed"))
                Button { reading.stop() } label: { Icon("x", size: 14) }.tip(L("Stop Reading"))
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16).frame(height: 38)
            .glassEffect(.regular, in: .capsule)
            .shadow(color: .black.opacity(0.15), radius: 10, y: 3)
            .frame(maxWidth: 460) // a long title gives way
        }
    }
}
