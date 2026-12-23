import SecurityInterface
import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// Site Controls (⌘E): page tools, this site's Boost, extensions and per-site switches in one popover.
struct SitePanel: View {
    @Environment(Browser.self) private var browser
    @Environment(\.colorScheme) private var scheme
    @AppStorage(Prefs.adblock) private var adblock = true
    let tab: Tab
    @State private var connection = false
    @State private var confirmClear = false

    private var host: String { Browser.boostHost(tab.url) ?? "" }
    private var secure: Bool { tab.url?.scheme == "https" && tab.webView.hasOnlySecureContent }

    var body: some View {
        let _ = browser.siteVersion // per-site switches live in UserDefaults
        Group {
            if connection { ConnectionPage(tab: tab, host: host, secure: secure) { connection = false } } else { main }
        }
        .font(.system(size: 13))
        .buttonStyle(.plain)
        .foregroundStyle(Color.primary) // not the address bar's color, which follows the page
        .frame(width: 280)
        .presentationBackground(scheme == .dark ? Color(white: 0.11) : Color(white: 0.98))
        .confirmationDialog("Clear cookies and site data for \(host)?", isPresented: $confirmClear) {
            Button("Clear", role: .destructive) { close { browser.clearSiteDataAndReload() } }
        } message: { Text("You'll be signed out of this site.") }
    }

    /// Everything that acts on the page runs once the popover is gone, so the page's window has the focus again.
    private func close(_ then: @escaping @MainActor () -> Void) {
        browser.sitePanel = nil
        browser.selectedID = tab.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { then() }
    }

    private var main: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                PanelTile("export", L("Share Page")) { close { AddressBar.share(tab) } }
                PanelTile("camera", Shortcuts.shared.tip(.capture)) { close { browser.startCapture(tab) } }
                PanelTile("eye-slash", Shortcuts.shared.tip(.hideElements)) { close { ElementHider.start(tab) } }
                PanelTile("translate", tab.translated ? L("Show Original") : L("Translate Page")) { close { Translate.toggle(tab, browser) } }
                PanelTile("picture-in-picture", Shortcuts.shared.tip(.floatVideo)) { close { browser.pictureInPicture() } }
            }
            .padding(8)
            let plain = tab.isPlain(tab.url) // then none of the first two is on the page
            if !plain { boosts; extensions }
            site(plain)
            Divider().padding(.horizontal, 8).padding(.top, 6)
            HStack {
                Button { connection = true } label: {
                    HStack(spacing: 6) {
                        Icon(secure ? "lock-simple" : "warning-fill", size: 14)
                        Text(secure ? "Secure" : "Not Secure").fontWeight(.medium)
                    }
                    .padding(.horizontal, 10).frame(height: 28)
                    .background(.primary.opacity(0.07), in: .rect(cornerRadius: 8)).contentShape(.rect)
                }
                Spacer()
                more
            }
            .padding(8)
        }
    }

    private func header(_ title: String, @ViewBuilder _ trailing: () -> some View) -> some View {
        HStack {
            Text(title).fontWeight(.semibold)
            Spacer()
            trailing().foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14).padding(.top, 8).padding(.bottom, 6)
    }

    // MARK: Boosts

    @ViewBuilder private var boosts: some View {
        header(L("Boosts")) {
            Menu {
                Button("Customize…") { close { browser.editingBoost = true } }
                Button("Create with AI…") {
                    close {
                        browser.chatDraft = L("Make a boost for \(host): ")
                        if !browser.chatOpen { browser.toggleChat(floating: false) }
                    }
                }
                Divider()
                Button("Userscript from File…") { close { addUserscript() } }
            } label: {
                HStack(spacing: 4) { Text("Add"); Icon("caret-down", size: 11) }
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        }
        let ideas = BoostIdea.for(host)
        if let boost = browser.boosts[host], !boost.isEmpty {
            HStack(spacing: 0) {
                PanelRow(icon: "palette", title: boost.js.isEmpty ? L("Styles") : boost.css.isEmpty ? L("Script") : L("Styles and Script"),
                         detail: boost.enabled ? L("On") : L("Off"), on: boost.enabled) {
                    var b = boost
                    b.enabled.toggle()
                    browser.setBoost(b, for: host)
                }
                dots {
                    Button("Edit…") { close { browser.editingBoost = true } }
                    Button("Delete", role: .destructive) { browser.setBoost(nil, for: host) }
                }
            }
        } else if ideas.isEmpty {
            Text("Change how this site looks or works").foregroundStyle(.secondary).padding(.horizontal, 14).padding(.bottom, 4)
        }
        ForEach(ideas.filter { browser.boosts[host]?.ideas?[$0.id] != nil } + ideas.filter { browser.boosts[host]?.ideas?[$0.id] == nil }) { ideaRow($0) }
    }

    /// Tried ones first: a switch and "…"; the rest have "Try".
    private func ideaRow(_ idea: BoostIdea) -> some View {
        let state = browser.boosts[host]?.ideas?[idea.id]
        return HStack(spacing: 0) {
            PanelRow(icon: "palette", title: idea.name, detail: state.map { $0 ? L("On") : L("Off") }, on: state == true) { set(idea, state != true) }
            if state == nil {
                Button("Try") { set(idea, true) }
                    .fontWeight(.medium).padding(.horizontal, 10).frame(height: 24)
                    .background(.primary.opacity(0.09), in: .rect(cornerRadius: 7)).padding(.trailing, 14)
                    .help("Change how \(host) looks. No code runs.")
            } else {
                dots { Button("Remove") { set(idea, nil) } }
            }
        }
    }

    private func set(_ idea: BoostIdea, _ on: Bool?) {
        var b = browser.boosts[host] ?? Boost()
        var ideas = b.ideas ?? [:]
        ideas[idea.id] = on
        b.ideas = ideas.isEmpty ? nil : ideas
        browser.setBoost(b, for: host)
    }

    private func dots(@ViewBuilder _ items: () -> some View) -> some View {
        Menu(content: items) { Icon("dots-three", size: 18).frame(width: 30, height: 24) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().padding(.trailing, 10)
    }

    private func addUserscript() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.javaScript]
        panel.message = L("This script will run on every visit to \(host). Add only scripts you trust.")
        guard panel.runModal() == .OK, let url = panel.url, let js = try? String(contentsOf: url, encoding: .utf8) else { return }
        var b = browser.boosts[host] ?? Boost()
        b.js += (b.js.isEmpty ? "" : "\n") + js
        browser.setBoost(b, for: host)
    }

    // MARK: Extensions

    @ViewBuilder private var extensions: some View {
        header(L("Extensions")) { Button("Manage") { close { browser.openSettings(.extensions) } } }
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(48), spacing: 6), count: 5), alignment: .leading, spacing: 6) {
            ForEach(Extensions.shared.loaded, id: \.uniqueIdentifier) { e in
                ExtensionTile(context: e, tab: tab) { close { e.performAction(for: tab) } }
            }
            PanelTile("plus", "Chrome Web Store") { close { openStore() } }
        }
        .padding(.horizontal, 8)
    }

    private func openStore() { browser.add(Tab(url: URL(string: "https://chromewebstore.google.com/category/extensions")!), select: true) }

    // MARK: This site

    @ViewBuilder private func site(_ plain: Bool) -> some View {
        header(L("This site")) { EmptyView() }
        PanelRow(icon: "eraser", title: L("Open Without Blue's Changes"), detail: plain ? L("On: Blue changes nothing here") : L("If the page looks broken"), on: plain) { close { tab.togglePlain() } }
        if !plain { changes }
        let pip = Prefs.autoPictureInPicture && !SiteControls.has(.pipOff, tab.url)
        PanelRow(icon: "picture-in-picture", title: L("Automatic Picture in Picture"), detail: pip ? L("On for \(host)") : Prefs.autoPictureInPicture ? L("Off for \(host)") : L("Off in Settings"), on: pip) {
            guard Prefs.autoPictureInPicture else { return close { browser.openSettings(.tabs) } }
            SiteControls.toggle(.pipOff, tab.url)
            browser.siteVersion += 1
        }
        if Watching.may(tab) {
            let watch = Watching.on(tab, browser)
            HStack(spacing: 0) {
                PanelRow(icon: "eye", title: L("Watch for changes"), detail: watch.map { $0.trouble != nil || $0.news != nil ? Watching.status($0) : $0.on ? Watching.every($0.every) : L("Paused") } ?? L("Off"), on: watch?.on == true) {
                    if let watch, watch.on { Watching.stop(watch.id, browser) } else { close { Watching.start(tab, browser, part: watch?.part) } }
                }
                dots {
                    Button("Choose a Part of the Page…") { close { Watching.choosePart(tab, browser) } }
                    if let watch { Divider(); WatchMenu(watch: watch, browser: browser) }
                }
            }
        }
        if let host = tab.url?.host() {
            let closed = Agent.isClosed(host)
            PanelRow(icon: "prohibit", title: L("Closed to Agents"), detail: !closed ? L("Off") : Agent.isShut(host) ? L("On") : L("On, like every bank"), on: closed) {
                Agent.setClosed(!closed, host)
                browser.siteVersion += 1
            }
        }
        let dev = SiteControls.has(.developer, tab.url)
        PanelRow(icon: "code", title: L("Developer Mode"), detail: dev ? L("On") : L("Off"), on: dev) {
            SiteControls.toggle(.developer, tab.url)
            browser.siteVersion += 1
        }
    }

    /// What Blue does to the site's pages.
    @ViewBuilder private var changes: some View {
        let ads = adblock && !SiteControls.has(.adblockOff, tab.url)
        PanelRow(icon: "shield-check", title: L("Block ads and trackers"), detail: ads ? L("On") : adblock ? L("Off for \(host)") : L("Off in Settings"), on: ads) {
            guard adblock else { return close { browser.openSettings(.ads) } }
            SiteControls.toggle(.adblockOff, tab.url)
            browser.siteVersion += 1
            tab.webView.reload()
        }
        let light = PageWeight.isLight(tab.url), weight = PageWeight.bytes(tab.webView).map { $0.formatted(.byteCount(style: .memory)) } ?? "–"
        PanelRow(icon: "feather", title: L("Light version"), detail: light ? L("The phone's · \(weight)") : L("Off · the page takes \(weight)"), on: light) { close { PageWeight.toggle(tab) } }
    }

    private var more: some View {
        Menu {
            Button("Clear Cookies and Site Data for \(host)…") { confirmClear = true }
            Button(tab.translated ? "Show Original" : "Translate Page") { close { Translate.toggle(tab, browser) } }
            Button("Copy Markdown Link") { close { browser.copyMarkdownLink() } }
            Button(tab.reader ? "Close Reader" : "Reader") { close { Reader.toggle(tab, browser) } }
            Button(ReadAloud.shared.tab === tab ? "Stop Reading" : "Read Aloud") { close { ReadAloud.toggle(tab, browser) } }
            Button("Send to iPhone via Safari Reading List") { close { browser.sendToPhone(tab) } }
            Button("QR Code") { close { browser.qrTab = tab.id } }
            Button("Pick Color from Screen") { close { ScreenColorPicker.pick(browser) } }
            if !tab.isPlain(tab.url) { Button(SiteControls.javaScriptOff(tab.url) ? "Turn On JavaScript" : "Turn Off JavaScript") { close { SiteControls.toggleJavaScript(tab) } } }
            Divider()
            Button("Manage Extensions…") { close { browser.openSettings(.extensions) } }
            Button("Chrome Web Store…") { close { openStore() } }
            Button("Load Unpacked…") { close { loadUnpacked() } }
            Divider()
            Button("All Site Settings…") { close { browser.openSettings(.privacy) } }
        } label: { Icon("dots-three", size: 18).frame(width: 28, height: 28).contentShape(.rect) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("More")
    }

    private func loadUnpacked() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.message = L("Choose a folder with manifest.json")
        if panel.runModal() == .OK, let url = panel.url { Task { await Extensions.shared.add(url) } }
    }
}

struct PanelTile: View {
    let icon: String, help: String
    let action: () -> Void
    @State private var hover = false

    init(_ icon: String, _ help: String, action: @escaping () -> Void) { (self.icon, self.help, self.action) = (icon, help, action) }

    var body: some View {
        Button(action: action) {
            Icon(icon, size: 16).frame(width: 48, height: 34)
                .background(.primary.opacity(hover ? 0.12 : 0.07), in: .rect(cornerRadius: 10)).contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { hover = $0 }.help(help).accessibilityLabel(help)
    }
}

/// A round switch, its name and state; the whole row toggles.
private struct PanelRow: View {
    @Environment(\.colorScheme) private var scheme
    let icon: String, title: String
    let detail: String?
    let on: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Icon(icon, size: 15)
                    .foregroundStyle(on ? (scheme == .dark ? .black : .white) : .primary)
                    .frame(width: 28, height: 28)
                    .background(on ? AnyShapeStyle(.primary) : AnyShapeStyle(.primary.opacity(0.09)), in: .circle)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).fontWeight(.medium).lineLimit(1)
                    if let detail { Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6).frame(height: 39)
            .background(.primary.opacity(hover ? 0.05 : 0), in: .rect(cornerRadius: 8)).contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { hover = $0 }.padding(.horizontal, 8)
        .accessibilityValue(on ? "On" : "Off")
    }
}

private struct ExtensionTile: View {
    let context: WKWebExtensionContext
    let tab: Tab
    let action: () -> Void

    var body: some View {
        let _ = Extensions.shared.actionsVersion // re-render on action updates
        let a = context.action(for: tab)
        Button(action: action) {
            Group {
                if let icon = a?.icon(for: CGSize(width: 18, height: 18)) { Image(nsImage: icon).resizable() } else { Icon("puzzle-piece", size: 18) }
            }
            .frame(width: 18, height: 18)
            .overlay(alignment: .topTrailing) {
                if let badge = a?.badgeText, !badge.isEmpty {
                    Text(badge).font(.system(size: 8, weight: .bold)).foregroundStyle(.white)
                        .padding(.horizontal, 3).background(.red, in: .capsule).offset(x: 9, y: -7)
                }
            }
            .frame(width: 48, height: 34)
            .background(.primary.opacity(0.07), in: .rect(cornerRadius: 10)).contentShape(.rect)
        }
        .buttonStyle(.plain).help(a?.label ?? context.webExtension.displayName ?? L("Extension"))
    }
}

/// "Connection is secure": who issued the certificate and until when, plus the system certificate sheet.
private struct ConnectionPage: View {
    let tab: Tab
    let host: String
    let secure: Bool
    let back: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: back) { HStack(spacing: 6) { Icon("caret-left", size: 13); Text(host) } }
            HStack(spacing: 10) {
                Icon(secure ? "lock-simple" : "warning-fill", size: 15).frame(width: 28, height: 28).background(.primary.opacity(0.09), in: .circle)
                Text(secure ? "Connection is secure" : "Connection isn't secure").fontWeight(.semibold)
            }
            Text(text).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let trust = tab.webView.serverTrust {
                Divider()
                Button {
                    if let window = tab.webView.window {
                        SFCertificatePanel.shared().beginSheet(for: window, modalDelegate: nil, didEnd: nil, contextInfo: nil, trust: trust, showGroup: true)
                    }
                } label: {
                    HStack(spacing: 10) {
                        Icon("file-text", size: 15).frame(width: 28, height: 28).background(.primary.opacity(0.09), in: .circle)
                        Text("Show Certificate").fontWeight(.medium)
                    }
                    .contentShape(.rect)
                }
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
    }

    private var text: String {
        guard secure else { return L("Others on the network can see or change what you send here. Don't enter passwords or card numbers.") }
        let c = tab.webView.serverTrust.flatMap(Self.certificate)
        return L("Passwords and card numbers you send here are encrypted on the way, and only this site can read them.")
            + (c.map { " " + L("Certificate from \($0.issuer), valid until \($0.until.formatted(.dateTime.day().month().year())).") } ?? "")
    }

    static func certificate(_ trust: SecTrust) -> (issuer: String, until: Date)? {
        guard let leaf = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first,
              let values = SecCertificateCopyValues(leaf, [kSecOIDX509V1IssuerName, kSecOIDX509V1ValidityNotAfter] as CFArray, nil) as? [CFString: [CFString: Any]],
              let end = values[kSecOIDX509V1ValidityNotAfter]?[kSecPropertyKeyValue] as? Double,
              let names = values[kSecOIDX509V1IssuerName]?[kSecPropertyKeyValue] as? [[CFString: Any]] else { return nil }
        func name(_ oid: CFString) -> String? { names.first { $0[kSecPropertyKeyLabel] as? String == oid as String }?[kSecPropertyKeyValue] as? String }
        guard let issuer = name(kSecOIDOrganizationName) ?? name(kSecOIDCommonName) else { return nil }
        return (issuer, Date(timeIntervalSinceReferenceDate: end))
    }
}

/// The address bar's stripes in Developer Mode.
struct Hatching: View {
    var body: some View {
        Canvas { c, size in
            var p = Path()
            for x in stride(from: -size.height, to: size.width, by: 8) {
                p.move(to: CGPoint(x: x, y: size.height))
                p.addLine(to: CGPoint(x: x + size.height, y: 0))
            }
            c.stroke(p, with: .color(.gray.opacity(0.22)), lineWidth: 2)
        }
        .allowsHitTesting(false)
    }
}
