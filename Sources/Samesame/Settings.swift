import IOKit.ps
import SwiftUI
import WebKit

/// Every user setting: its UserDefaults key and default. Views bind with `@AppStorage(Prefs.…)`.
enum Prefs {
    static let searchEngine = "searchEngine"
    static let downloadsPath = "downloadsPath" // "" = ~/Downloads; when asking, the last folder saved to
    static let askWhereToSave = "askWhereToSave"
    static let archiveHours = "archiveHours" // 0 = never
    static let sleepMinutes = "sleepMinutes" // 0 = never
    static let externalLinks = "externalLinks" // "little" | "tab"
    static let adblock = "adblock"
    static let youtubeAds = "youtubeAds" // ads inside YouTube videos too
    static let theme = "theme"
    static let sitePermissions = "sitePermissions" // ["host|camera": true]
    static let appearance = "appearance" // "system" | "light" | "dark"
    static let density = "density" // "compact" | "comfortable"
    static let paintStrength = "paintStrength" // 0…1 (Paint.share)
    static let pageZoom = "pageZoom" // default page size; per-site zoom overrides it
    static let minFontSize = "minFontSize" // 0 = none
    static let keepAwake = "keepAwake" // hosts whose tabs never sleep
    static let energySaver = "energySaver" // "off" | "unplugged" | "low"
    static let searchSuggestions = "searchSuggestions"
    static let tidyTitles = "tidyTitles"
    static let readerTheme = "readerTheme" // "auto" | "light" | "sepia" | "dark"
    static let readerFont = "readerFont" // "serif" | "sans"
    static let readerSize = "readerSize" // px
    static let readerWide = "readerWide"
    static let jsonTree = "jsonTree"
    static let smooth = "smooth120"
    static let videoTranslation = "videoTranslation", videosAlways = "videoTranslationAlways", videoHint = "videoTranslationHint"
    static let littleAnywhere = "littleAnywhere" // the New Little Window keys work in any app
    static let peekKey = "peekKey" // "shift" | "option" | "off"
    static let nestTabs = "nestTabs"
    static var nestsTabs: Bool { d.bool(forKey: nestTabs) }
    static let newTabPlace = "newTabPlace" // "top" | "bottom" | "after"
    static let agentTabMinutes = "agentTabMinutes" // 0 = never
    static let mediaPlayer = "mediaPlayer"
    static let tabIcons = "tabIcons" // "site" | "letters"
    static let bookmarksBar = "bookmarksBar"
    static let appIcon = "appIcon" // AppIcon; Sources/DockTile reads it too
    static let animations = "animations" // off: Motion.swift
    static let standardFont = "standardFont", fixedFont = "fixedFont" // "" = WebKit's
    static let fraudWarning = "fraudWarning"
    static let filtersOff = "filtersOff" // names from AdBlock.lists
    static let filtersAdded = "filtersAdded" // addresses
    static let siteSearches = "siteSearches" // ["yt": "https://…%s"], over the built-in ones; "" = removed
    static let fieldRecent = "fieldRecent", fieldFrequent = "fieldFrequent" // before typing
    static let startPage = "startPage" // ⌘T opens it instead of the field over the page
    static let fieldTabs = "fieldTabs", fieldPages = "fieldPages", fieldCommands = "fieldCommands", fieldAnswers = "fieldAnswers"
    static let agentSound = "agentSound"
    static let offerPasswords = "offerPasswords", fillPasswords = "fillPasswords", unlockPasswords = "unlockPasswords"

    private static var d: UserDefaults { .standard }
    /// Switches that start on.
    static func on(_ key: String) -> Bool { d.object(forKey: key) as? Bool ?? true }
    static var littleFromAnyApp: Bool { on(littleAnywhere) }
    static var agentTabsClose: TimeInterval? { minutes(d.object(forKey: agentTabMinutes) as? Int ?? 60) }
    static let linksBeside = "linksBeside"
    static func opensBeside(_ flags: NSEvent.ModifierFlags) -> Bool { on(linksBeside) && flags.contains(.option) && !peeks(flags) }
    static func peeks(_ flags: NSEvent.ModifierFlags) -> Bool {
        switch d.string(forKey: peekKey) { case "off": false; case "option": flags.contains(.option); default: flags.contains(.shift) }
    }
    static var siteSearch: [String: String] {
        Browser.siteSearch.merging(d.dictionary(forKey: siteSearches) as? [String: String] ?? [:]) { $1 }.filter { !$0.value.isEmpty }
    }

    static var engine: SearchEngine { SearchEngine(rawValue: d.string(forKey: searchEngine) ?? "") ?? .google }

    static var downloadsDir: URL {
        guard let p = d.string(forKey: downloadsPath), !p.isEmpty else { return .downloadsDirectory }
        return URL(filePath: p)
    }

    static var archiveAfter: TimeInterval? { hours(d.object(forKey: archiveHours) as? Int ?? 12) }
    /// Energy Saver caps it at 5 minutes.
    static var sleepAfter: TimeInterval? {
        let set = minutes(d.object(forKey: sleepMinutes) as? Int ?? 10)
        return EnergySaver.active ? min(set ?? 300, 300) : set
    }
    static var defaultZoom: Double { d.object(forKey: pageZoom) as? Double ?? 1 }
    static var minimumFontSize: Double { d.double(forKey: minFontSize) }
    static func keepsAwake(_ host: String?) -> Bool {
        guard let host else { return false }
        return (d.stringArray(forKey: keepAwake) ?? []).contains { host == $0 || host.hasSuffix("." + $0) }
    }
    static var suggestsSearches: Bool { d.bool(forKey: searchSuggestions) }
    static var tidiesTitles: Bool { d.object(forKey: tidyTitles) as? Bool ?? true }
    /// Pages at the screen's own rate (120 Hz) instead of 60; not while saving energy.
    static var fullRefreshRate: Bool { (d.object(forKey: smooth) as? Bool ?? true) && !EnergySaver.active }
    static var translatesVideos: Bool { d.object(forKey: videoTranslation) as? Bool ?? true }
    static var keepsTranslator: Bool { translatesVideos && d.bool(forKey: videosAlways) }
    static var showsJSONTree: Bool { d.object(forKey: jsonTree) as? Bool ?? true }

    /// App appearance: follow macOS, or always light / dark.
    @MainActor static func applyAppearance() {
        NSApp.appearance = switch d.string(forKey: appearance) {
        case "light": NSAppearance(named: .aqua)
        case "dark": NSAppearance(named: .darkAqua)
        default: nil
        }
    }
    static var asksWhereToSave: Bool { d.object(forKey: askWhereToSave) as? Bool ?? true }
    static var autoPictureInPicture: Bool { (d.object(forKey: "autoPiP") as? Bool ?? true) && !EnergySaver.active }
    static var linksInLittle: Bool { d.string(forKey: externalLinks) != "tab" }

    private static func hours(_ h: Int) -> TimeInterval? { h == 0 ? nil : Double(h) * 3600 }
    private static func minutes(_ m: Int) -> TimeInterval? { m == 0 ? nil : Double(m) * 60 }
}

/// Energy Saver: on battery (or at ≤20%), or whenever macOS Low Power Mode is on.
enum EnergySaver {
    static var onBattery: Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else { return false }
        return IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? == kIOPMBatteryPowerKey
    }

    static var active: Bool {
        if ProcessInfo.processInfo.isLowPowerModeEnabled { return true }
        let mode = UserDefaults.standard.string(forKey: Prefs.energySaver) ?? "off"
        guard mode != "off", let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? == kIOPMBatteryPowerKey else { return false }
        guard mode == "low" else { return true }
        let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] ?? []
        return sources.contains { s in
            let d = IOPSGetPowerSourceDescription(info, s)?.takeUnretainedValue() as? [String: Any] ?? [:]
            guard let now = d[kIOPSCurrentCapacityKey] as? Int, let max = d[kIOPSMaxCapacityKey] as? Int, max > 0 else { return false }
            return now * 100 / max <= 20
        }
    }
}

enum SearchEngine: String, CaseIterable, Identifiable {
    case google, duckduckgo, bing, yandex, brave, kagi

    var id: String { rawValue }

    var name: String {
        switch self {
        case .google: "Google"
        case .duckduckgo: "DuckDuckGo"
        case .bing: "Bing"
        case .yandex: "Яндекс"
        case .brave: "Brave Search"
        case .kagi: "Kagi"
        }
    }

    /// OpenSearch suggestions (`[query, [suggestion…]]`), fetched only when the setting is on.
    func suggestURL(_ query: String) -> URL? {
        let (base, param) = switch self {
        case .google: ("https://suggestqueries.google.com/complete/search?client=firefox&ie=utf-8&oe=utf-8", "q")
        case .duckduckgo: ("https://duckduckgo.com/ac/?type=list", "q")
        case .bing: ("https://api.bing.com/osjson.aspx", "query")
        case .yandex: ("https://suggest.yandex.ru/suggest-ff.cgi", "part")
        case .brave: ("https://search.brave.com/api/suggest", "q")
        case .kagi: ("https://kagi.com/api/autosuggest", "q")
        }
        guard var c = URLComponents(string: base) else { return nil }
        let items = c.queryItems ?? []
        c.queryItems = items + [URLQueryItem(name: param, value: query)]
        c.keepPluses()
        return c.url
    }

    func suggestions(_ query: String) async -> [String] {
        guard let url = suggestURL(query),
              let (data, _) = try? await URLSession(configuration: .ephemeral).data(from: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [Any], json.count > 1 else { return [] }
        return (json[1] as? [String] ?? []).filter { $0.lowercased() != query.lowercased() }
    }

    /// ⇧↩: straight to the first page found. DuckDuckGo is the one that does it without stopping to ask.
    static func topResult(_ query: String) -> URL? {
        let q = query.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? nil : duckduckgo.url("!ducky " + q)
    }

    func url(_ query: String) -> URL {
        let (base, param) = switch self {
        case .google: ("https://www.google.com/search", "q")
        case .duckduckgo: ("https://duckduckgo.com/", "q")
        case .bing: ("https://www.bing.com/search", "q")
        case .yandex: ("https://yandex.ru/search/", "text")
        case .brave: ("https://search.brave.com/search", "q")
        case .kagi: ("https://kagi.com/search", "q")
        }
        var c = URLComponents(string: base)!
        c.queryItems = [URLQueryItem(name: param, value: query)]
        c.keepPluses()
        return c.url!
    }
}

private extension URLComponents {
    /// "c++": a bare plus in a query means a space.
    mutating func keepPluses() { percentEncodedQuery = percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B") }
}

/// Remembered camera/microphone answers per site.
@MainActor
enum SitePermissions {
    static var all: [String: Bool] { UserDefaults.standard.dictionary(forKey: Prefs.sitePermissions) as? [String: Bool] ?? [:] }

    static func set(_ key: String, _ allowed: Bool?) {
        var d = all
        d[key] = allowed
        UserDefaults.standard.set(d, forKey: Prefs.sitePermissions)
    }

    /// Asks once per site; "Remember" stores the answer (editable in Settings → Privacy).
    static func decide(host: String, kind: String, in window: NSWindow?) async -> WKPermissionDecision {
        let key = "\(host)|\(kind)"
        if let saved = all[key] { return saved ? .grant : .deny }
        let alert = NSAlert()
        alert.messageText = L("\(host) wants to use your \(named(kind))")
        alert.addButton(withTitle: L("Allow"))
        alert.addButton(withTitle: L("Don't Allow"))
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = L("Remember for this site")
        let allowed = await alert.ask(in: window) == .alertFirstButtonReturn
        if alert.suppressionButton?.state == .on { set(key, allowed) }
        return allowed ? .grant : .deny
    }
}

// MARK: Settings window (⌘,)

/// Settings (⌘,): its own window — sections in a searchable sidebar (duotone icons, four groups), the chosen
/// section on the right under a title with back/forward. samesame://settings tabs from older sessions show it too.
struct SettingsView: View {
    enum Section: String, CaseIterable, Identifiable {
        case general = "General", field = "Field", appearance = "Appearance", websites = "Websites", reading = "Reading", tabs = "Tabs", shortcuts = "Shortcuts"
        case ai = "AI", models = "Models", commands = "Text Commands", browse = "While You Browse", agents = "Agents", routines = "Routines", memory = "Memory", skills = "Skills", developers = "Developers"
        case little = "Small Window", snippets = "Snippets", passwords = "Passwords", autofill = "Autofill", live = "Live Folders", ads = "Ad Blocker", privacy = "Privacy", profiles = "Profiles", extensions = "Extensions", boosts = "Boosts"
        case bringIn = "Import", about = "About"
        var id: Self { self }
        var title: String { named(rawValue) }

        var icon: String {
            switch self {
            case .general: "gear-six"
            case .field: "magnifying-glass"
            case .appearance: "circle-half"
            case .websites: "globe-hemisphere-west"
            case .reading: "book-open"
            case .tabs: "cards-three"
            case .shortcuts: "command"
            case .ai: "brain"
            case .models: "cpu"
            case .routines: "clock-countdown"
            case .browse: "compass"
            case .agents: "robot"
            case .memory: "bookmarks"
            case .skills: "graduation-cap"
            case .developers: "code"
            case .little: "app-window"
            case .commands: "text-aa"
            case .snippets: "notebook"
            case .passwords: "key"
            case .autofill: "credit-card"
            case .live: "stack"
            case .ads: "shield-check"
            case .privacy: "hand-palm"
            case .profiles: "user-circle"
            case .extensions: "puzzle-piece"
            case .boosts: "magic-wand"
            case .bringIn: "download-simple"
            case .about: "info"
            }
        }

        /// The browser itself is in plain black and white; what's built on it has a color.
        @MainActor var tint: Color? {
            switch self {
            case .general, .field, .appearance, .websites, .reading, .tabs, .shortcuts: nil
            case .ai: .purple
            case .models: .indigo
            case .routines: .teal
            case .browse: .teal
            case .agents: AgentMark.blue.opacity(0.65)
            case .memory: .pink
            case .skills: .green
            case .developers: .orange
            case .little: .pink
            case .commands: .purple
            case .snippets: .orange
            case .passwords: .yellow
            case .autofill: .green
            case .live: .orange
            case .ads: .green
            case .privacy: .blue
            case .profiles: .teal
            case .extensions: .indigo
            case .boosts: .purple
            case .bringIn: .green
            case .about: AgentMark.blue.opacity(0.65)
            }
        }

        /// Sections stand in four groups with a gap between.
        var group: Int {
            switch self {
            case .general, .field, .appearance, .websites, .reading, .tabs, .shortcuts: 0
            case .ai, .models, .commands, .browse, .agents, .routines, .memory, .skills, .developers: 1
            case .little, .snippets, .passwords, .autofill, .live, .ads, .privacy, .profiles, .extensions, .boosts: 2
            case .bringIn, .about: 3
            }
        }

        /// On the AI page.
        var about: String {
            switch self {
            case .models: L("Which agent, model and effort answer for what.")
            case .commands: L("Rewrite, translate or explain selected text.")
            case .browse: L("Names for folders and files, tabs in order, link previews.")
            case .agents: L("What they may do without asking, and which programs may come in.")
            case .routines: L("Tasks done at set times.")
            case .memory: L("What they should know about you.")
            case .skills: L("Prompts by name, and what to know and do on each site.")
            case .developers: L("The blue command, MCP and other tools.")
            default: ""
            }
        }

        /// Extra words the sidebar search matches.
        var keywords: String {
            switch self {
            case .general: "default browser downloads folder login startup awake sleep quit warn hotkey show hide"
            case .field: "search engine google yandex suggestions site search calculator emoji recent frequent address bar"
            case .appearance: "dark light theme color tint gradient glass liquid frost transparency blur matte clear pattern ascii art letters grain sidebar right left top horizontal width density text size corners margin favorites preset style look bookmarks bar letters icons animations motion app icon dock"
            case .websites: "page size zoom font minimum translate video vot voice subtitles smooth 120 hz scrolling frame rate notifications"
            case .reading: "reader mode theme sepia paper font spacing justify margins wide article"
            case .tabs: "new tab position top bottom next nested tree backup copies restore archive sleep picture in picture pip tidy titles energy saver battery awake peek beside split link agent close media player"
            case .shortcuts: "keyboard keys hotkey"
            case .ai: "ai off on chat line ask artificial intelligence"
            case .models: "models claude api key command code cursor grok pi openrouter codex mcp effort provider subscription"
            case .routines: "schedule daily every day automatic tasks agent watch page changes monitor notify"
            case .browse: "tidy tabs titles folders names downloads rename instant links preview summary hover shift"
            case .agents: "permissions approve allow ask auto actions programs mcp sound notifications sites never"
            case .memory: "about you remember notes facts forget"
            case .skills: "prompts slash sites instructions buttons actions"
            case .developers: "cli mcp command terminal setup claude codex json tree"
            case .little: "little links from other apps window"
            case .commands: "selected text rewrite grammar translate summarize explain quote map writing"
            case .snippets: "text replacements templates raycast"
            case .passwords: "logins import csv autofill touch id weak reused leaked checkup one-time codes totp 2fa google authenticator"
            case .live: "rss atom feed news github pull requests issues releases"
            case .autofill: "address card credit name phone email forms"
            case .ads: "ads trackers block filter lists easylist ublock adguard malware youtube cookie banners consent"
            case .privacy: "cookies history cache camera microphone location certificates sign-ins fraud phishing safe browsing clean links tracking utm text search pages words"
            case .profiles: "accounts work personal links rules always open"
            case .extensions: "chrome web store safari ublock"
            case .boosts: "css js custom site"
            case .bringIn: "import export bookmarks html passwords csv chrome safari arc firefox"
            case .about: "version license credits webkit update new release"
            }
        }
    }

    @Environment(Browser.self) private var browser
    @State private var section = Section.general
    @State private var back: [Section] = []
    @State private var forward: [Section] = []
    @State private var query = ""

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 210)
            VStack(spacing: 0) {
                header
                page
                    .scrollContentBackground(.hidden)
                    .frame(maxWidth: 720)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .ignoresSafeArea()
        .onChange(of: browser.settingsSection, initial: true) {
            if let s = browser.settingsSection { go(s); browser.settingsSection = nil }
        }
    }

    private func go(_ s: Section) {
        guard s != section else { return }
        back.append(section)
        forward = []
        section = s
    }

    private var sidebar: some View {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let shown = Section.allCases.filter { q.isEmpty || $0.rawValue.lowercased().contains(q) || $0.keywords.contains(q) || $0.title.lowercased().contains(q) || named($0.keywords).contains(q) }
        return VStack(alignment: .leading, spacing: 2) {
            SearchField(prompt: "Search", text: $query)
                .onSubmit { if let first = shown.first { go(first) } }
            .padding(.bottom, 8)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(0..<4) { group in
                        let items = shown.filter { $0.group == group }
                        if !items.isEmpty {
                            VStack(spacing: 1) { ForEach(items) { row($0) } }.padding(.bottom, 14)
                        }
                    }
                }
            }
            .scrollIndicators(.never)
        }
        .padding(.horizontal, 10)
        .padding(.top, 52) // traffic lights
        .frame(maxHeight: .infinity, alignment: .top)
        .background(.regularMaterial)
    }

    private func row(_ s: Section) -> some View {
        HStack(spacing: 9) {
            DuoIcon(name: s.icon, tint: s.tint)
            Text(s.title).fontWeight(section == s ? .semibold : .regular)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6).frame(height: 28)
        .background(section == s ? Color.primary.opacity(0.12) : .clear, in: .rect(cornerRadius: 8))
        .hoverRow()
        .onTapGesture { go(s) }
        .accessibilityElement(children: .combine).accessibilityAddTraits(section == s ? [.isButton, .isSelected] : .isButton).accessibilityAction { go(s) }
    }

    private var header: some View {
        ZStack {
            Text(section.title).font(.headline)
            HStack {
                HStack(spacing: 0) {
                    Button { if let s = back.popLast() { forward.append(section); section = s } } label: {
                        Icon("caret-left", size: 15).frame(width: 34, height: 30).contentShape(.rect)
                    }
                    .disabled(back.isEmpty)
                    Divider().frame(height: 16)
                    Button { if let s = forward.popLast() { back.append(section); section = s } } label: {
                        Icon("caret-right", size: 15).frame(width: 34, height: 30).contentShape(.rect)
                    }
                    .disabled(forward.isEmpty)
                }
                .buttonStyle(.plain)
                .background(.primary.opacity(0.07), in: .capsule)
                Spacer()
            }
            .padding(.leading, 16)
        }
        .frame(height: 52)
    }

    @ViewBuilder private var page: some View {
        switch section {
        case .general: GeneralSettings()
        case .field: FieldSettings()
        case .appearance: AppearanceSettings()
        case .websites: WebsitesSettings()
        case .reading: ReadingSettings()
        case .tabs: TabsSettings()
        case .shortcuts: ShortcutsSettings()
        case .ai: AISettings()
        case .models: ModelsSettings()
        case .routines: RoutinesSettings()
        case .browse: BrowseSettings()
        case .agents: AgentsSettings()
        case .memory: MemorySettings()
        case .skills: SkillsSettings()
        case .developers: DevelopersSettings()
        case .little: LittleSettings()
        case .commands: TextCommandsSettings()
        case .snippets: SnippetsSettings()
        case .passwords: PasswordsSettings()
        case .autofill: AutofillSettings()
        case .live: LiveFoldersSettings()
        case .ads: AdBlockSettings()
        case .privacy: PrivacySettings()
        case .profiles: ProfilesSettings()
        case .extensions: ExtensionsSettings()
        case .boosts: BoostsSettings()
        case .bringIn: BringInSettings()
        case .about: AboutSettings()
        }
    }
}

/// The settings window; one, reused.
@MainActor
enum SettingsWindow {
    private static var window: NSWindow?

    static func show(_ browser: Browser) {
        NSApp.activate()
        if let window { return window.makeKeyAndOrderFront(nil) }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 660),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = L("Settings")
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isReleasedWhenClosed = false
        w.minSize = NSSize(width: 720, height: 480)
        let host = NSHostingView(rootView: SettingsView().environment(browser).textContentType(.URL))
        host.sizingOptions = []
        w.contentView = host
        w.center()
        w.setFrameAutosaveName("samesame.settings")
        w.makeKeyAndOrderFront(nil)
        window = w
    }
}

/// Profiles = separate cookie jars (work / personal), like Firefox containers. Tabs carry their profile.
struct ProfilesSettings: View {
    @Environment(Browser.self) private var browser
    @State private var deleting: Profile?

    var body: some View {
        Form {
            Section {
                HStack {
                    Circle().fill(.gray.opacity(0.4)).frame(width: 10, height: 10)
                    Text("Personal")
                    Spacer()
                    Text("Default").foregroundStyle(.secondary)
                }
                ForEach(browser.profiles) { p in
                    HStack {
                        Circle().fill(Color(hex: p.color) ?? .gray).frame(width: 10, height: 10)
                        TextField("Name", text: Binding(get: { p.name }, set: { browser.renameProfile(p.id, to: $0) }))
                            .textFieldStyle(.plain)
                        Spacer()
                        Button { deleting = p } label: { Icon("trash", size: 14) }.buttonStyle(.plain).tip(L("Delete profile"))
                    }
                }
            } footer: {
                Text(browser.linkRules.isEmpty ? "Each profile has its own cookies and logins. Open a tab in a profile from File → New Tab in Profile; links and popups stay in their tab's profile."
                    : "Each profile has its own cookies and logins. Open a tab in a profile from File → New Tab in Profile.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Button("Add Profile") { browser.addProfile() }
            if !browser.profiles.isEmpty { LinkRulesSection() }
        }
        .formStyle(.grouped)
        .confirmationDialog("Delete \(deleting?.name ?? "")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Delete Profile and Its Data", role: .destructive) { if let d = deleting { browser.deleteProfile(d.id) } }
        } message: {
            Text("Its tabs close and its cookies and site data are erased.")
        }
    }
}

// MARK: History page (samesame://history, ⌘Y)

struct HistoryView: View {
    @Environment(Browser.self) private var browser
    @State private var query = ""
    @State private var selection = Set<URL>()
    @State private var allFound = false

    var body: some View {
        let _ = browser.historyVersion
        let visits = browser.historyStore.recent(matching: query)
        let named = Set(visits.map(\.url))
        let found = Prefs.on(PageText.key) ? browser.historyStore.find(query, limit: 20).filter { !named.contains($0.visit.url) } : []
        let days = Dictionary(grouping: visits) { Calendar.current.startOfDay(for: $0.last) }
        ListPage(prompt: "Search history", query: $query, empty: !visits.isEmpty || !found.isEmpty ? nil : query.isEmpty
            ? EmptyNote(icon: "clock-counter-clockwise", title: "No history yet", text: "Pages you open are kept here, only on this Mac.") : EmptyNote(icon: "magnifying-glass", title: "Nothing found")) {
            if !selection.isEmpty { Button("Delete") { browser.deleteHistory(selection); selection = [] } }
            ClearHistoryMenu()
        } rows: {
            List(selection: $selection) {
                if !found.isEmpty {
                    Section("In the Text of Pages") {
                        ForEach(found.prefix(allFound ? 20 : 5), id: \.visit.url) { f in
                            HStack(spacing: 8) {
                                Text(f.visit.last.formatted(.dateTime.day().month())).font(.caption).foregroundStyle(.secondary).frame(width: 50, alignment: .leading)
                                Favicon(url: f.visit.url)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(f.visit.title.isEmpty ? f.visit.url.absoluteString : f.visit.title).lineLimit(1)
                                    Text(f.place).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer(minLength: 8)
                                Text(f.visit.url.host() ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .tag(f.visit.url).listRowSeparator(.hidden)
                        }
                        if found.count > 5, !allFound { Button("Show More") { allFound = true }.buttonStyle(.link) }
                    }
                }
                ForEach(days.keys.sorted(by: >), id: \.self) { day in
                    Section(dayTitle(day)) {
                        ForEach(days[day]!, id: \.url) { v in
                            HStack(spacing: 8) {
                                Text(v.last.formatted(date: .omitted, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                                    .frame(width: 50, alignment: .leading)
                                Favicon(url: v.url)
                                Text(v.title.isEmpty ? v.url.absoluteString : v.title).lineLimit(1)
                                Spacer(minLength: 8)
                                Text(v.url.host() ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .tag(v.url).listRowSeparator(.hidden)
                        }
                    }
                }
            }
            .contextMenu(forSelectionType: URL.self) { urls in
                Button("Open") { urls.forEach { browser.add(Tab(url: $0), select: true) } }
                Button("Delete") { browser.deleteHistory(urls) }
            } primaryAction: { urls in
                urls.forEach { browser.add(Tab(url: $0), select: true) }
            }
        }
        .onChange(of: query) { allFound = false }
    }
}

/// The last hour, the last day, or all of it.
struct ClearHistoryMenu: View {
    @Environment(Browser.self) private var browser

    var body: some View {
        Menu("Clear") {
            Button("Last Hour") { browser.clearHistory(since: .now - 3600) }
            Button("Last 24 Hours") { browser.clearHistory(since: .now - 86400) }
            Button("All History") { browser.clearHistory() }
        }
        .fixedSize()
    }
}

// MARK: Bookmarks page (samesame://bookmarks, ⇧⌘B)

struct BookmarksView: View {
    @Environment(Browser.self) private var browser
    @State private var query = ""
    @State private var selection = Set<URL>()

    var body: some View {
        let q = query.lowercased()
        let marks = browser.bookmarks.filter { q.isEmpty || $0.title.lowercased().contains(q) || $0.url.absoluteString.lowercased().contains(q) }
        let folders = Dictionary(grouping: marks, by: \.folder)
        ListPage(prompt: "Search bookmarks", query: $query, empty: !marks.isEmpty ? nil : query.isEmpty
            ? EmptyNote(icon: "bookmark-simple", title: "No bookmarks yet", text: "\(Shortcuts.shared[.addBookmark]) keeps the page you're on.") : EmptyNote(icon: "magnifying-glass", title: "Nothing found")) {
            if !selection.isEmpty { Button("Delete") { browser.deleteBookmarks(selection); selection = [] } }
        } rows: {
            List(selection: $selection) {
                ForEach(folders.keys.sorted(), id: \.self) { folder in
                    Section(folder.isEmpty ? L("Bookmarks") : folder) {
                        ForEach(folders[folder]!, id: \.url) { b in
                            HStack(spacing: 8) {
                                Favicon(url: b.url)
                                Text(b.title.isEmpty ? b.url.absoluteString : b.title).lineLimit(1)
                                Spacer(minLength: 8)
                                Text(b.url.host() ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .tag(b.url).listRowSeparator(.hidden)
                        }
                    }
                }
            }
            .contextMenu(forSelectionType: URL.self) { urls in
                Button("Open") { urls.forEach { browser.add(Tab(url: $0), select: true) } }
                Button("Copy Link") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(urls.map(\.absoluteString).joined(separator: "\n"), forType: .string)
                }
                Button("Delete") { browser.deleteBookmarks(urls) }
            } primaryAction: { urls in
                urls.forEach { browser.add(Tab(url: $0), select: true) }
            }
        }
    }
}

// MARK: Developers, boosts

struct DevelopersSettings: View {
    @AppStorage(Prefs.jsonTree) private var jsonTree = true

    var body: some View {
        Form {
            Section {
                Picker(selection: $jsonTree) {
                    Text("Tree").tag(true)
                    Text("As Sent").tag(false)
                } label: { Named(L("Show JSON as"), L("What an API answers, opened in a tab.")) }
                    .onChange(of: jsonTree) { Web.reinstall() }
            }
            Section("Integrations") { Integrations() }
            Section {
                LabeledContent("Command") { Text(Setup.exe).font(.caption.monospaced()).textSelection(.enabled).lineLimit(2) }
                LabeledContent("Arguments") { Text("mcp").font(.caption.monospaced()) }
                HStack {
                    Spacer()
                    Button("Copy MCP config") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(#"{"mcpServers":{"blue":{"command":"\#(Setup.exe)","args":["mcp"]}}}"#, forType: .string)
                    }
                }
            } header: {
                Text("Other MCP clients")
            } footer: {
                Text("From a terminal: blue \"a task\", blue exec '…', blue session list. Run blue help for everything.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

/// The user's own agents get Blue as a tool (`blue setup`).
struct Integrations: View {
    @State private var status = Status()

    struct Status {
        var command = FileManager.default.fileExists(atPath: Setup.home + "/.local/bin/blue")
        var claude = FileManager.default.fileExists(atPath: Setup.home + "/.claude/skills/blue/SKILL.md")
        var codex = ((try? String(contentsOfFile: Setup.home + "/.codex/config.toml", encoding: .utf8)) ?? "").contains("[mcp_servers.blue]")
        var cursor = Setup.inCursor
    }

    var body: some View {
        integration(L("Command line"), L("blue in ~/.local/bin"), installed: status.command, part: "command")
        integration("Claude Code", L("MCP server and skill"), installed: status.claude, part: "claude")
        integration("Codex", L("MCP server and skill"), installed: status.codex, part: "codex")
        integration("Cursor", L("MCP server"), installed: status.cursor, part: "cursor")
    }

    private func integration(_ name: String, _ detail: String, installed: Bool, part: String) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(name)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if installed { Text("Installed").foregroundStyle(.secondary) }
            Button(installed ? "Remove" : "Set up") {
                let p = Process()
                p.executableURL = URL(filePath: Setup.exe)
                p.arguments = [installed ? "remove" : "setup", part]
                p.standardOutput = FileHandle.nullDevice
                p.terminationHandler = { _ in Task { @MainActor in status = Status() } }
                try? p.run()
            }
        }
    }
}

struct BoostsSettings: View {
    @Environment(Browser.self) private var browser

    var body: some View {
        Form {
            Section {
                let own = browser.boosts.filter { !$0.value.isEmpty } // ready-made ones are switched in Site Controls
                if own.isEmpty { Text("No Boosts yet. On a site, open Site Controls (⌘E) → Boosts → Add.").foregroundStyle(.secondary) }
                ForEach(own.keys.sorted(), id: \.self) { host in
                    let boost = own[host]!
                    HStack {
                        Toggle(host, isOn: Binding(get: { boost.enabled }, set: { on in
                            var b = boost
                            b.enabled = on
                            browser.setBoost(b, for: host)
                        }))
                        Spacer()
                        Text([boost.css.isEmpty ? nil : "CSS", boost.js.isEmpty ? nil : "JS"].compactMap { $0 }.joined(separator: " + "))
                            .foregroundStyle(.secondary)
                        Button { browser.setBoost(nil, for: host) } label: { Icon("trash", size: 14) }.buttonStyle(.plain).tip(L("Delete"))
                    }
                }
            } footer: {
                Text("Your own CSS and JavaScript for a site, applied on every visit (subdomains too).").font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
