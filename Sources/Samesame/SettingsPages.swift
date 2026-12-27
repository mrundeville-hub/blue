import SwiftUI
import UniformTypeIdentifiers
import WebKit

// The pages of Settings about the browser itself. Agent, Developers, Profiles and Boosts are in Settings.swift,
// Appearance in Look.swift, Shortcuts, Passwords and Extensions next to what they set.

/// A setting's name with a quiet line about it underneath.
struct Named: View {
    let title: String, detail: String
    init(_ title: String, _ detail: String) { (self.title, self.detail) = (title, detail) }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A row with a trash button: a site, a list, a search.
struct Removable<Content: View>: View {
    var help = L("Remove")
    let remove: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        HStack {
            content
            Button(action: remove) { Icon("trash", size: 14) }.buttonStyle(.plain).foregroundStyle(.secondary).tip(help)
        }
    }
}

struct GeneralSettings: View {
    @AppStorage(Prefs.downloadsPath) private var downloads = ""
    @AppStorage(Prefs.askWhereToSave) private var ask = true
    @AppStorage(QuitGuard.key) private var warnQuit = true
    @AppStorage(MacAwake.key) private var awake = false
    @State private var isDefault = Self.checkDefault()
    @State private var login = LoginItem.on
    @State private var loginProblem: String?
    @State private var language = Language.chosen

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 34, height: 34)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Blue \(About.version)").fontWeight(.semibold)
                        Text(isDefault ? "Your default browser" : "Links from other apps open elsewhere").font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !isDefault {
                        Button("Set as Default") {
                            Task {
                                try? await NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpenURLsWithScheme: "http")
                                isDefault = Self.checkDefault()
                            }
                        }
                    }
                }
            }
            Section {
                Picker(selection: $language) {
                    Text("As on This Mac").tag("")
                    ForEach(Language.all, id: \.0) { Text(verbatim: $0.1).tag($0.0) }
                } label: { Named(L("Language"), language == Language.atStart ? L("For Blue's menus and pages. Sites are told this language too.") : L("Changes when Blue opens again.")) }
                .onChange(of: language) { Language.chosen = language }
            }
            Section {
                LabeledContent { ShortcutRecorder(command: .showBlue) } label: { Named(L("Show Blue"), L("Keys that bring it up from any app, and hide it again.")) }
            }
            Section {
                Toggle(isOn: Binding(get: { login }, set: { loginProblem = LoginItem.set($0); login = LoginItem.on })) {
                    if let loginProblem { Named(L("Open at Login"), loginProblem) } else { Text("Open at Login") }
                }
                Toggle(isOn: $awake) { Named(L("Keep Mac Awake"), L("While plugged in, so agents and downloads finish.")) }
                    .onChange(of: awake) { MacAwake.update() }
                Toggle(isOn: $warnQuit) { Named(L("Warn Before Quitting"), L("⌘Q asks to be pressed twice.")) }
            }
            Section {
                LabeledContent {
                    Button("Change…") {
                        let panel = NSOpenPanel()
                        panel.canChooseDirectories = true
                        panel.canChooseFiles = false
                        panel.directoryURL = Prefs.downloadsDir
                        if panel.runModal() == .OK, let url = panel.url { downloads = url.path(percentEncoded: false) }
                    }
                } label: {
                    Named(ask ? L("Downloads start in") : L("Save downloads to"), (Prefs.downloadsDir.path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath)
                }
                Toggle("Ask where to save each file", isOn: $ask)
            }
            DownloadRules()
        }
        .formStyle(.grouped)
    }

    static func checkDefault() -> Bool {
        NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!)?.standardizedFileURL
            == Bundle.main.bundleURL.standardizedFileURL
    }
}

/// ⌘T and ⌘L: what the field shows and where it searches.
struct FieldSettings: View {
    @AppStorage(Prefs.searchEngine) private var engine = SearchEngine.google.rawValue
    @AppStorage(Prefs.searchSuggestions) private var suggest = false
    @AppStorage(Prefs.startPage) private var startPage = false
    @AppStorage(Prefs.fieldRecent) private var recent = true
    @AppStorage(Prefs.fieldFrequent) private var frequent = true
    @AppStorage(Prefs.fieldTabs) private var tabs = true
    @AppStorage(Prefs.fieldPages) private var pages = true
    @AppStorage(Prefs.fieldCommands) private var commands = true
    @AppStorage(Prefs.fieldAnswers) private var answers = true
    @State private var sites = Prefs.siteSearch
    @State private var key = ""
    @State private var address = ""

    var body: some View {
        Form {
            Section {
                Picker("Search with", selection: $engine) { ForEach(SearchEngine.allCases) { Text($0.name).tag($0.rawValue) } }
                LabeledContent { Text("⇧↩").foregroundStyle(.secondary) } label: { Named(L("Open the top result at once"), L("Found by DuckDuckGo, whichever engine you use.")) }
            }
            Section("Before You Type") {
                Toggle(isOn: $startPage) { Named(L("Start page for new tabs"), L("The field with your sites, tabs and tasks on a page of its own, not over the one you're on. Without open tabs it is there anyway.")) }
                Toggle("Recent tabs", isOn: $recent)
                Toggle(isOn: $frequent) { Named(L("Frequent sites"), L("Where you've been most this month.")) }
            }
            Section("While You Type") {
                Toggle("Open tabs", isOn: $tabs)
                Toggle("History and bookmarks", isOn: $pages)
                Toggle("Commands", isOn: $commands)
                Toggle(isOn: $answers) { Named(L("Sums and emoji"), L("18*1.2 or :fire, ↩ copies. Worked out on this Mac.")) }
                Toggle(isOn: $suggest) { Named(L("Suggestions from \(Prefs.engine.name)"), L("It gets what you type, as you type it.")) }
            }
            Section {
                ForEach(sites.keys.sorted(), id: \.self) { k in
                    Removable(remove: { set(k, "") }) {
                        Text(k).font(.body.monospaced()).frame(width: 52, alignment: .leading)
                        Text(URL(string: sites[k]!.replacingOccurrences(of: "%s", with: ""))?.host()?.replacingOccurrences(of: "www.", with: "") ?? sites[k]!)
                            .foregroundStyle(.secondary).lineLimit(1)
                        Spacer()
                    }
                }
                HStack {
                    TextField("Key", text: $key, prompt: Text("wiki").foregroundStyle(.tertiary)).labelsHidden().frame(width: 60)
                    TextField("Address", text: $address, prompt: Text("https://site.com/search?q=%s").foregroundStyle(.tertiary)).labelsHidden().onSubmit(add)
                    Button("Add", action: add).disabled(!valid)
                }
            } header: {
                Text("Search on a Site")
            } footer: {
                Text("“yt lo-fi” searches YouTube at once. In an address, %s stands for what you look for.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var valid: Bool {
        !key.isEmpty && !key.contains(" ") && address.contains("%s") && URL(string: address.replacingOccurrences(of: "%s", with: "x"))?.scheme?.hasPrefix("http") == true
    }

    private func add() {
        guard valid else { return }
        set(key.lowercased(), address)
        (key, address) = ("", "")
    }

    private func set(_ k: String, _ v: String) {
        var own = UserDefaults.standard.dictionary(forKey: Prefs.siteSearches) as? [String: String] ?? [:]
        own[k] = v.isEmpty && Browser.siteSearch[k] == nil ? nil : v
        UserDefaults.standard.set(own, forKey: Prefs.siteSearches)
        sites = Prefs.siteSearch
    }
}

/// How pages are shown: size, fonts, motion, videos, and who may send notifications.
struct WebsitesSettings: View {
    @Environment(Browser.self) private var browser
    @AppStorage(Prefs.pageZoom) private var zoom = 1.0
    @AppStorage(Prefs.minFontSize) private var minFont = 0.0
    @AppStorage(Prefs.standardFont) private var font = ""
    @AppStorage(Prefs.fixedFont) private var fixed = ""
    @AppStorage(Prefs.smooth) private var smooth = true
    @AppStorage(Prefs.videoTranslation) private var videos = true
    @AppStorage(Prefs.videosAlways) private var videosAlways = false
    @State private var permissions = SitePermissions.all
    private static let families = NSFontManager.shared.availableFontFamilies.filter { !$0.hasPrefix(".") }
    private static let monospaced = families.filter { NSFont(name: $0, size: 12)?.isFixedPitch == true }

    var body: some View {
        Form {
            Section {
                Picker(selection: $zoom) {
                    ForEach([0.75, 0.85, 0.9, 1, 1.1, 1.25, 1.5], id: \.self) { Text("\(Int($0 * 100))%").tag($0) }
                } label: { Named(L("Page size"), L("⌘+ and ⌘− still set one site's own size.")) }
                .onChange(of: zoom) { for t in browser.tabs where t.isLoaded { t.webView.pageZoom = Zoom.level(for: t.url) } }
            }
            Section("Fonts") {
                Picker(selection: $font) { families(Self.families) } label: { Named(L("Text"), L("For pages that don't bring their own font.")) }
                    .onChange(of: font) { each(Web.setFonts) }
                Picker("Code", selection: $fixed) { families(Self.monospaced) }.onChange(of: fixed) { each(Web.setFonts) }
                Picker("Never smaller than", selection: $minFont) {
                    Text("Any size").tag(0.0)
                    ForEach([9.0, 10, 11, 12, 14, 16, 18], id: \.self) { Text("\(Int($0)) pt").tag($0) }
                }
                .onChange(of: minFont) { each { $0.minimumFontSize = minFont } }
            }
            Section {
                Toggle(isOn: $smooth) { Named(L("Pages at 120 Hz"), L("Scrolling at your screen's full rate; WebKit's own is 60. Energy Saver turns it off.")) }
                    .onChange(of: smooth) { each { Web.uncapFrames($0, Prefs.fullRefreshRate) } }
                Toggle(isOn: $videos) {
                    Named(L("Translate videos"), L("A button in the address bar when a video plays on YouTube, Vimeo and others: voice-over and subtitles in your language. Pressing it sends the video's address to Yandex."))
                }
                .onChange(of: videos) { Extensions.shared.translateVideos(videos) }
                if videos {
                    Toggle(isOn: $videosAlways) { Named(L("Keep the translator ready"), L("Its own button stands on every video from the start. While a page of such a site is open, that takes one more process and tens of megabytes.")) }
                        .onChange(of: videosAlways) { Extensions.shared.translateVideos(true) }
                }
            }
            Section("Notifications") {
                let hosts = permissions.keys.filter { $0.hasSuffix("|\(Notify.kind)") }.sorted()
                if hosts.isEmpty { Text("Sites that ask to notify you appear here.").foregroundStyle(.secondary) }
                ForEach(hosts, id: \.self) { PermissionRow(key: $0, all: $permissions) }
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder private func families(_ names: [String]) -> some View {
        Text("Standard").tag("")
        Divider()
        ForEach(names, id: \.self) { Text($0).tag($0) }
    }

    private func each(_ change: (WKPreferences) -> Void) { for t in browser.tabs where t.isLoaded { change(t.webView.configuration.preferences) } }
}

/// One site's remembered answer: allowed or not, or forgotten.
struct PermissionRow: View {
    let key: String
    var showsKind = false
    @Binding var all: [String: Bool]

    var body: some View {
        let parts = key.split(separator: "|")
        Removable(help: L("Forget"), remove: { set(nil) }) {
            Favicon(url: URL(string: "https://\(parts[0])"))
            Text(parts[0])
            if showsKind { Text(kind(String(parts.last ?? ""))).foregroundStyle(.secondary) }
            Spacer()
            Toggle("Allow", isOn: Binding(get: { all[key] == true }, set: { set($0) })).labelsHidden().controlSize(.mini)
        }
    }

    private func kind(_ k: String) -> String { k.hasPrefix(AppLinks.kind) ? L("“\(String(k.dropFirst(AppLinks.kind.count)))” links") : named(k) }

    private func set(_ allowed: Bool?) {
        SitePermissions.set(key, allowed)
        all = SitePermissions.all
        if key.hasSuffix(Notify.kind) { Web.reinstall() }
    }
}

struct ReadingSettings: View {
    private var style = ReaderStyle()
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = style.scheme == "dark" || style.scheme != "light" && scheme == .dark
        Form {
            Section {
                sample(dark: dark).listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            }
            Section {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                    ForEach(ReaderStyle.presets, id: \.name) { p in tile(p, dark: dark) }
                }
                .padding(.vertical, 4)
                Picker("Light or dark", selection: Binding(get: { style.theme == "sepia" ? "light" : style.theme }, set: { style.theme = $0 })) {
                    Text("Match the Mac").tag("auto")
                    Text("Light").tag("light")
                    Text("Dark").tag("dark")
                }
                LabeledContent("Text size") {
                    Text("\(style.size) px").monospacedDigit().foregroundStyle(.secondary)
                    Stepper("Text size", value: style.$size, in: 14...32).labelsHidden()
                }
                Toggle("Wide page", isOn: style.$wide)
            }
            Section {
                Picker("Font", selection: style.$font) {
                    Text("\(style.chosen.name)’s own").tag("")
                    Divider()
                    ForEach(ReaderStyle.fonts, id: \.name) { Text($0.title).tag($0.name) }
                }
                Toggle("Bold text", isOn: style.$boldText)
                slider(L("Line spacing"), style.$line, 1.2...2.2, style.line.formatted(.number.precision(.fractionLength(2))))
                slider(L("Letter spacing"), style.$letters, 0...12, "\(Int(style.letters))%")
                slider(L("Word spacing"), style.$words, 0...40, "\(Int(style.words))%")
                slider(L("Margins"), style.$margins, 0...40, "\(Int(style.margins))%")
                Toggle("Even edges", isOn: style.$justify)
            } header: {
                HStack {
                    Text("Fine-tune")
                    Spacer()
                    Button("Reset") { ReaderStyle.custom.forEach(UserDefaults.standard.removeObject) }.controlSize(.small)
                }
            } footer: {
                Text("Reader opens an article with \(Shortcuts.shared[.reader].isEmpty ? "View → Reader" : Shortcuts.shared[.reader]).").font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func color(_ pair: (String, String), dark: Bool) -> Color { Color(hex: String((dark ? pair.1 : pair.0).dropFirst())) ?? .primary }

    /// The article in small, at 70%.
    private func sample(dark: Bool) -> some View {
        let p = style.chosen, size = CGFloat(style.size) * 0.7
        return VStack(alignment: .leading, spacing: 8) {
            Text("blue.example · 4 min read").font(.system(size: 10)).opacity(0.6)
            Text("The man who owned a blue").font(ReaderStyle.swiftUI(style.fontName, 23, bold: true))
            Text("In 1957 Yves Klein showed eleven canvases of the same size and the same blue. Each had its own price: the buyer, he said, paid for what the painting made them feel, not for what was on it.")
                .font(ReaderStyle.swiftUI(style.fontName, size, bold: style.bold))
                .kerning(size * style.letters / 100).lineSpacing(size * max(0, style.line - 1.2))
        }
        .frame(maxWidth: (style.wide ? 560 : 430) * (1 - style.margins / 100), alignment: .leading)
        .frame(maxWidth: .infinity).padding(.vertical, 24)
        .foregroundStyle(color(p.ink, dark: dark))
        .background(color(p.paper, dark: dark), in: .rect(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).stroke(.primary.opacity(0.12), lineWidth: 0.5) }
        .accessibilityHidden(true)
    }

    private func tile(_ p: ReaderStyle.Preset, dark: Bool) -> some View {
        let chosen = style.chosen.name == p.name
        return Button {
            if style.theme == "sepia" { style.theme = "light" }
            style.preset = p.name
        } label: {
            VStack(spacing: 2) {
                Text("Aa").font(ReaderStyle.swiftUI(p.font, 22, bold: p.bold))
                Text(named(p.name)).font(ReaderStyle.swiftUI(p.font, 12, bold: p.bold))
            }
            .foregroundStyle(color(p.ink, dark: dark))
            .frame(maxWidth: .infinity).frame(height: 62)
            .background(color(p.paper, dark: dark), in: .rect(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).stroke(.primary.opacity(0.12), lineWidth: 0.5) }
            .padding(3)
            .overlay { RoundedRectangle(cornerRadius: 13).stroke(chosen ? Color.accentColor : .clear, lineWidth: 2) }
            .contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func slider(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ shown: String) -> some View {
        LabeledContent(title) {
            Slider(value: value, in: range).frame(width: 200).accessibilityLabel(title)
            Text(shown).monospacedDigit().foregroundStyle(.secondary).frame(width: 42, alignment: .trailing)
        }
    }
}

struct TabsSettings: View {
    @AppStorage(Prefs.archiveHours) private var archive = 12
    @AppStorage(Prefs.sleepMinutes) private var sleep = 10
    @AppStorage(Prefs.newTabPlace) private var place = "top"
    @AppStorage(Prefs.nestTabs) private var nest = false
    @AppStorage(Prefs.peekKey) private var peek = "shift"
    @AppStorage(Prefs.linksBeside) private var beside = true
    @AppStorage(Prefs.agentTabMinutes) private var agentTabs = 60
    @AppStorage("autoPiP") private var autoPiP = true
    @AppStorage(Prefs.mediaPlayer) private var player = false
    @AppStorage(Glance.key) private var glance = false
    @AppStorage(Prefs.energySaver) private var saver = "off"
    @State private var awake = UserDefaults.standard.stringArray(forKey: Prefs.keepAwake) ?? []
    @State private var newHost = ""
    private static let chatty = ["web.whatsapp.com", "web.telegram.org", "app.slack.com", "discord.com", "messenger.com", "teams.microsoft.com",
                                 "mail.google.com", "calendar.google.com", "open.spotify.com", "music.youtube.com", "music.apple.com", "music.yandex.ru"]

    var body: some View {
        Form {
            Section {
                Picker(selection: $place) {
                    Text("At the top").tag("top")
                    Text("At the bottom").tag("bottom")
                    Text("After the current one").tag("after")
                } label: { Named(L("New tabs open"), L("Links opened in a new tab too.")) }
                Toggle(isOn: $nest) { Named(L("Nest links under their page"), L("A link opened in a new tab stands under the tab it came from. Click the arrow to fold them away.")) }
                    .onChange(of: nest) { if !nest { Agent.browser?.store.windows.forEach { $0.flatten() } } }
            }
            Section {
                Picker(selection: $archive) {
                    Text("12 hours").tag(12)
                    Text("24 hours").tag(24)
                    Text("7 days").tag(168)
                    Text("30 days").tag(720)
                    Text("Never").tag(0)
                } label: { Named(L("Archive tabs you haven't opened in"), L("Pinned tabs and favorites stay. \(Shortcuts.shared[.archive]) shows the archive.")) }
                Picker(selection: $sleep) {
                    Text("5 minutes").tag(5)
                    Text("10 minutes").tag(10)
                    Text("15 minutes").tag(15)
                    Text("30 minutes").tag(30)
                    Text("1 hour").tag(60)
                    Text("Never").tag(0)
                } label: { Named(L("Put unused tabs to sleep after"), L("They stay in the sidebar and load again when opened, or when the pointer rests on them. The last three you used stay awake for an hour while there is memory. Playing ones, and those with text you haven't sent, never sleep.")) }
                Picker(selection: $agentTabs) {
                    Text("15 minutes").tag(15)
                    Text("1 hour").tag(60)
                    Text("4 hours").tag(240)
                    Text("Never").tag(0)
                } label: { Named(L("Close agents' tabs after"), L("Counted from the agent's last step.")) }
            }
            Section {
                Picker(selection: $peek) {
                    Text("⇧-click").tag("shift")
                    Text("⌥-click").tag("option")
                    Text("Nothing").tag("off")
                } label: { Named(L("Peek at links with"), L("The page opens in a card over this one.")) }
                Toggle(isOn: $beside) { Named(L("⌥-click opens a link beside"), peek == "option" ? L("⌥ peeks at links now, see above.") : L("In Split View. The next link from the same page takes its place.")) }
                    .disabled(peek == "option")
            }
            Section {
                Toggle(isOn: $autoPiP) { Named(L("Picture in Picture by itself"), L("A playing video floats when you leave its tab.")) }
                Toggle(isOn: $player) { Named(L("Media player in the sidebar"), L("For what plays in other tabs.")) }
                Toggle(isOn: $glance) { Named(L("Calendar and Gmail in favorites"), L("The calendar's icon counts down to the next meeting, Gmail's has a dot for new mail. Rest the pointer on one to see the day or the letters.")) }
                    .onChange(of: glance) { if glance, let browser = Agent.browser { Glance.shared.look(browser) } }
            }
            Section {
                Picker(selection: $saver) {
                    Text("Off").tag("off")
                    Text("On battery").tag("unplugged")
                    Text("At 20% or lower").tag("low")
                } label: { Named(L("Energy Saver"), L("Tabs sleep after 5 minutes, pages run at 60 Hz, videos don't float. Low Power Mode turns it on too.")) }
            }
            Section("Always Keep Awake") {
                ForEach(awake, id: \.self) { host in
                    Removable(remove: { setAwake(awake.filter { $0 != host }) }) {
                        Favicon(url: URL(string: "https://\(host)"))
                        Text(host)
                        Spacer()
                    }
                }
                HStack {
                    TextField("Site", text: $newHost, prompt: Text("site.com").foregroundStyle(.tertiary)).labelsHidden().onSubmit { add(newHost) }
                    Button("Add") { add(newHost) }.disabled(newHost.isEmpty)
                    Menu("Messengers, mail, music") {
                        ForEach(Self.chatty.filter { !awake.contains($0) }, id: \.self) { h in Button(h) { add(h) } }
                    }
                    .fixedSize()
                }
            }
            TabCopiesSection()
        }
        .formStyle(.grouped)
    }

    private func add(_ typed: String) {
        let host = (URL(string: typed.contains("://") ? typed : "https://" + typed)?.host() ?? typed)
            .lowercased().replacingOccurrences(of: "www.", with: "")
        guard !host.isEmpty, !awake.contains(host) else { return }
        setAwake(awake + [host])
        newHost = ""
    }

    private func setAwake(_ hosts: [String]) {
        awake = hosts
        UserDefaults.standard.set(hosts, forKey: Prefs.keepAwake)
        Agent.browser?.wakeKept()
    }
}

struct LittleSettings: View {
    @AppStorage(Prefs.externalLinks) private var links = "little"
    @AppStorage(Prefs.littleAnywhere) private var anywhere = true

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { links != "tab" }, set: { links = $0 ? "little" : "tab" })) {
                    Named(L("Open links from other apps in it"), L("A quick look, without a place among your tabs. Off: they open as tabs."))
                }
                Toggle(isOn: $anywhere) { Named(L("Open from any app"), L("Its keys work while another app is in front.")) }
                    .onChange(of: anywhere) { GlobalHotKey.refresh() }
                LabeledContent("New Little Window") { ShortcutRecorder(command: .newLittle) }
            }
        }
        .formStyle(.grouped)
    }
}

struct AdBlockSettings: View {
    @Environment(Browser.self) private var browser
    @AppStorage(Prefs.adblock) private var adblock = true
    @AppStorage(Prefs.youtubeAds) private var youtube = true
    @AppStorage(CookieBanners.key) private var banners = true
    @State private var off = UserDefaults.standard.stringArray(forKey: Prefs.filtersOff) ?? []
    @State private var added = UserDefaults.standard.stringArray(forKey: Prefs.filtersAdded) ?? []
    @State private var counts = Self.counts
    @State private var newList = ""
    @State private var adding = false
    @State private var updating = false

    private static var counts: [String: Int] { UserDefaults.standard.dictionary(forKey: AdBlock.countsKey) as? [String: Int] ?? [:] }

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $adblock) { Named(L("Block ads and trackers"), status) }
                    .onChange(of: adblock) { Task { await AdBlock.apply(adblock) }; Web.reinstall() }
                if adblock {
                    Toggle(isOn: $youtube) { Named(L("Ads inside YouTube videos"), L("YouTube changes them often, so now and then one can get through")) }
                        .onChange(of: youtube) { Web.reinstall() }
                }
                Toggle(isOn: $banners) { Named(L("Refuse on cookie banners"), L("Blue presses “Reject all” for you. It never accepts: a banner without a way to refuse stays.")) }
                    .onChange(of: banners) { Web.reinstall() }
                if adblock, let tab = browser.selected, !tab.isInternal, let host = Browser.boostHost(tab.url) {
                    Toggle("Block on \(host)", isOn: Binding(get: { _ = browser.siteVersion; return !SiteControls.has(.adblockOff, tab.url) }, set: { _ in
                        SiteControls.toggle(.adblockOff, tab.url)
                        browser.siteVersion += 1
                        tab.webView.reload()
                    }))
                }
            }
            if adblock {
                Section {
                    ForEach(AdBlock.lists, id: \.0) { name, _, title, detail in
                        Toggle(isOn: Binding(get: { !off.contains(name) }, set: { on in
                            off = on ? off.filter { $0 != name } : off + [name]
                            UserDefaults.standard.set(off, forKey: Prefs.filtersOff)
                            update(force: false)
                        })) { HStack { Named(title, detail); Spacer(); count(name) } }
                    }
                    ForEach(added, id: \.self) { address in
                        Removable(remove: { setAdded(added.filter { $0 != address }) }) { Named(AdBlock.title(address), address).lineLimit(1).truncationMode(.middle); Spacer(); count(AdBlock.own(address)) }
                    }
                    Button("Add List…") { adding = true }
                } header: {
                    HStack {
                        Text("Filter Lists")
                        Spacer()
                        Button(updating ? "Updating…" : "Update Now") { update(force: true) }.disabled(updating).buttonStyle(.plain).foregroundStyle(updating ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint)).font(.body)
                    }
                } footer: {
                    Text("Fetched again every few days.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .alert("Add a filter list", isPresented: $adding) {
            TextField("https://…", text: $newList)
            Button("Add", action: addList)
            Button("Cancel", role: .cancel) { newList = "" }
        } message: { Text("The address of a list in the format of Adblock Plus, uBlock or AdGuard.") }
        .task { // one may be under way since the start
            await AdBlock.updating?.value
            counts = Self.counts
        }
    }

    @ViewBuilder private func count(_ name: String) -> some View {
        if !off.contains(name), let n = counts[name] { Text(n.formatted()).monospacedDigit().foregroundStyle(.secondary) }
    }

    private var status: String {
        guard !counts.isEmpty else { return L("Off for one site: Site Controls, \(Shortcuts.shared[.siteControls]).") }
        let when = (UserDefaults.standard.object(forKey: AdBlock.updatedKey) as? Date).map { " · " + L("updated \($0.formatted(.relative(presentation: .named)))") } ?? ""
        return L("Rules: \(counts.values.reduce(0, +).formatted()), lists: \(counts.count)") + when
    }

    private func update(force: Bool) {
        updating = true
        let task = AdBlock.update(force: force)
        Task { await task.value; updating = false; counts = Self.counts }
    }

    private func addList() {
        let address = newList.trimmingCharacters(in: .whitespaces)
        newList = ""
        guard address.hasPrefix("https://"), URL(string: address)?.host() != nil, !added.contains(address) else { return browser.show("A list's address starts with https://") }
        setAdded(added + [address])
    }

    private func setAdded(_ lists: [String]) {
        added = lists
        UserDefaults.standard.set(lists, forKey: Prefs.filtersAdded)
        update(force: false)
    }
}

struct PrivacySettings: View {
    @Environment(Browser.self) private var browser
    @AppStorage(Prefs.fraudWarning) private var fraud = true
    @AppStorage(CleanLinks.key) private var cleanLinks = true
    @AppStorage(PageText.key) private var pageText = true
    @AppStorage(PageChanges.key) private var pageChanges = true
    @AppStorage(Drafts.key) private var drafts = true
    @State private var permissions = SitePermissions.all
    @State private var confirmClear = false
    @State private var certificates = Certificates.all.keys.sorted()
    @AppStorage(KeptSignIns.key) private var keepsSignIns = true

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $fraud) { Named(L("Warn about fraudulent sites"), L("WebKit checks addresses against known phishing, as Safari does.")) }
                    .onChange(of: fraud) { for t in browser.tabs where t.isLoaded { t.webView.configuration.preferences.isFraudulentWebsiteWarningEnabled = fraud } }
                Toggle(isOn: $cleanLinks) { Named(L("Clean links"), L("Takes off what an address carries only to track you, like utm_source and fbclid: when a page opens and when you copy its link. Not on sites where blocking is off.")) }
            }
            Section("Browsing Data") {
                LabeledContent("History") {
                    Button("Show") { browser.openHistory(); browser.raise() }
                    ClearHistoryMenu()
                }
                Toggle(isOn: $pageText) { Named(L("Search the text of pages"), L("Finds a page you opened by words from it, in History and in the field. The text stays on this Mac and goes with the history. Nothing is kept of private tabs, banks, government and medical sites, and pages that ask for a password.")) }
                    .onChange(of: pageText) { if !pageText { browser.historyStore.forgetWords() } }
                Toggle(isOn: $pageChanges) { Named(L("Offer what changed on a page"), L("When a page you saw before says something new, a button appears in its bar. Feeds, dates and counters don't count. Uses the kept text of pages.")) }
                    .disabled(!pageText)
                Toggle(isOn: $drafts) { Named(L("Keep unfinished text"), L("If a page is lost with something you typed and didn't send, Blue offers it when you open the page again. It stays on this Mac for two weeks. Nothing is kept of private tabs, passwords, cards and codes, and on the sites above.")) }
                    .onChange(of: drafts) { if !drafts { browser.forgetDrafts() } }
                LabeledContent("Cache") {
                    Button("Clear") { Task { await browser.clearCache() } }
                }
                Toggle(isOn: $keepsSignIns) { Named(L("Stay signed in after quitting"), L("Some sites, banks among them, sign you out when the browser quits. Blue keeps you in.")) }
                    .onChange(of: keepsSignIns) { if !keepsSignIns { KeptSignIns.forget() } }
                LabeledContent { Button("Clear…") { confirmClear = true } } label: { Named(L("Cookies and site data"), L("Signs you out everywhere.")) }
            }
            Section {
                let keys = permissions.keys.filter { !$0.hasSuffix("|\(Notify.kind)") }.sorted()
                if keys.isEmpty { Text("Sites that ask for them appear here.").foregroundStyle(.secondary) }
                ForEach(keys, id: \.self) { PermissionRow(key: $0, showsKind: true, all: $permissions) }
                if keys.count > 1 {
                    HStack { Spacer(); Button("Forget All") { keys.forEach { SitePermissions.set($0, nil) }; permissions = SitePermissions.all } }
                }
            } header: { Text("Camera, Microphone, Location and Other Apps") }
            if !certificates.isEmpty {
                Section("Trusted Certificates") {
                    ForEach(certificates, id: \.self) { place in
                        Removable(help: L("Forget"), remove: { Certificates.set(place, nil); certificates.removeAll { $0 == place } }) { Text(place); Spacer() }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Clear all cookies and site data?", isPresented: $confirmClear) {
            Button("Clear", role: .destructive) { Task { await browser.clearWebsiteData() } }
        } message: {
            Text("You'll be signed out of websites.")
        }
    }
}

/// Everything that comes from another browser, or goes to one.
struct BringInSettings: View {
    @Environment(Browser.self) private var browser
    @State private var result: String?

    var body: some View {
        Form {
            Section {
                LabeledContent { Button("Choose…") { browser.showImport = true; browser.raise() } } label: {
                    Named(L("From another browser"), L("Bookmarks, history, passwords and sign-ins from Chrome, Arc, Safari, Firefox and others."))
                }
            }
            Section {
                LabeledContent { Button("Open…") { open([.html]) { browser.importBookmarks(Importer.bookmarks(html: $0)) } } } label: {
                    Named(L("Bookmarks from a file"), L("The HTML every browser can export."))
                }
                LabeledContent {
                    Button("Save…") {
                        let panel = NSSavePanel()
                        panel.allowedContentTypes = [.html]
                        panel.nameFieldStringValue = "Blue Bookmarks.html"
                        guard panel.runModal() == .OK, let url = panel.url else { return }
                        do { try Importer.html(browser.bookmarks).write(to: url, atomically: true, encoding: .utf8); result = L("Saved \(browser.bookmarks.count) bookmarks.") } catch { result = error.localizedDescription }
                    }
                    .disabled(browser.bookmarks.isEmpty)
                } label: { Named(L("Bookmarks to a file"), L("\(browser.bookmarks.count) bookmarks, for any other browser.")) }
                LabeledContent { Button("Open…") { open([.commaSeparatedText]) { Passwords.importCSV($0) } } } label: {
                    Named(L("Passwords from a file"), L("Chrome: Settings → Passwords → Export. Safari: File → Export → Passwords. Delete the file afterwards: anyone can read it."))
                }
            } footer: {
                if let result { Text(result).font(.callout) }
            }
        }
        .formStyle(.grouped)
    }

    private func open(_ types: [UTType], _ read: (String) -> Int) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = types
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { result = L("Couldn't read \(url.lastPathComponent)."); return }
        result = L("Added \(read(text)) from \(url.lastPathComponent).")
    }
}

enum About {
    static var version: String {
        let i = Bundle.main.infoDictionary ?? [:]
        return "\(i["CFBundleShortVersionString"] as? String ?? "dev") (\(i["CFBundleVersion"] as? String ?? "0"))"
    }
    static let credits = [("Hugeicons", "MIT", "https://hugeicons.com"), ("Solar Icons by 480 Design", "CC BY 4.0", "https://www.figma.com/community/file/1166831539721848736"), ("Readability by Mozilla", "Apache 2.0", "https://github.com/mozilla/readability"),
                          ("Voice Over Translation", "MIT", "https://github.com/ilyhalight/voice-over-translation"),
                          ("AdGuard filters", "GPL 3.0, fetched", "https://github.com/AdguardTeam/AdguardFilters"), ("EasyPrivacy", "GPL 3.0 / CC BY-SA, fetched", "https://easylist.to"),
                          ("Cleveland Museum of Art", "CC0", "https://www.clevelandart.org")]
}

struct AboutSettings: View {
    @Environment(Browser.self) private var browser
    @AppStorage(Updates.key) private var updates = true
    @State private var found = ""

    var body: some View {
        Form {
            Section {
                VStack(spacing: 6) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 72, height: 72)
                    Text("Blue").font(.title2.weight(.semibold))
                    Text("Version \(About.version)").foregroundStyle(.secondary).textSelection(.enabled)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 12)
            }
            Section {
                Toggle(isOn: $updates) { Named(L("Update by itself"), L("Looks on GitHub once a week. A new version takes over when you quit Blue.")) }
                LabeledContent {
                    if Updates.shared.ready != nil { Button("Restart and Update") { Updates.shared.restart() } }
                    else if !Updates.replaces, let r = Updates.shared.new { Button("Show") { browser.add(Tab(url: r.page), select: true); browser.raise() } }
                    Button("Check Now") { Task { found = await Updates.shared.check() } }.disabled(Updates.shared.checking)
                } label: { Text(Updates.shared.new.map { L("Blue \($0.version) is out") } ?? (found.isEmpty ? L("Updates") : found)) }
            }
            Section {
                LabeledContent("WebKit") { Text(Bundle(for: WKWebView.self).infoDictionary?["CFBundleVersion"] as? String ?? "").textSelection(.enabled) }
                LabeledContent("macOS") { Text(ProcessInfo.processInfo.operatingSystemVersionString) }
                LabeledContent("Your tabs, history and bookmarks") { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([Browser.dir]) } }
            }
            Section("Made With") {
                ForEach(About.credits, id: \.0) { name, license, address in
                    LabeledContent {
                        Text(license).foregroundStyle(.secondary)
                    } label: {
                        Button(name) { browser.add(Tab(url: URL(string: address)), select: true); browser.raise() }.buttonStyle(.link)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}
