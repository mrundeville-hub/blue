import WebKit

/// What Blue adds to the page's own menu: where a link can open, hiding what was clicked, translation.
@MainActor
enum PageMenu {
    static func extend(_ menu: NSMenu, _ tab: Tab, _ browser: Browser, link: URL?, at point: CGPoint) {
        func theirs(_ id: String) -> NSMenuItem? { menu.items.first { $0.identifier?.rawValue == "WKMenuItemIdentifier" + id } }
        func item(_ title: String, _ symbol: String, _ run: @escaping @MainActor () -> Void) -> NSMenuItem {
            let i = MenuAction.item(title, run)
            i.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) // like WebKit's own items
            return i
        }
        if let link, ["http", "https"].contains(link.scheme?.lowercased()), let first = theirs("OpenLink"), !tab.isInternal {
            let url = CleanLinks.opened(link)
            var ways = [item(L("Open Link in New Tab"), "plus.square.on.square") { // behind this one, like ⌘-click
                let new = tab.linked(url)
                tab.nest(new)
                browser.add(new, select: false)
            }]
            if browser.tabs.contains(where: { $0 === tab }), browser.hasRoom(tab) {
                ways.append(item(L("Open Link in Split View"), "rectangle.split.2x1") {
                    let new = tab.linked(url)
                    browser.add(new, select: false)
                    browser.put(new, beside: tab)
                    browser.selectedID = new.id
                })
            }
            if !tab.isPrivate {
                ways.append(item(L("Open Link in Private Tab"), "eye.slash") { browser.add(Tab(url: url, profile: tab.profile, isPrivate: true), select: true) })
            }
            if let window = theirs("OpenLinkInNewWindow") { menu.removeItem(window) } // the new tab, in WebKit's words
            for way in ways { menu.insertItem(way, at: menu.index(of: first)) }
        }
        guard !tab.isInternal, tab.url != nil, theirs("Paste") == nil else { return }
        let hide = item(L("Hide Element"), "eraser") { ElementHider.hide(tab, at: point) }
        if let inspect = theirs("InspectElement") { menu.insertItem(hide, at: menu.index(of: inspect)) } else { menu.items += [.separator(), hide] }

        let page = item(tab.translated ? L("Show Original") : L("Translate Page"), "translate") { Translate.toggle(tab, browser) }
        menu.items += [.separator(), page]
        if !tab.translated {
            Task { if let to = await Translate.languages(tab).to, let name = Translate.name(to) { page.title = L("Translate Page to \(name)") } }
        }
        let known = Translate.known
        guard known.count > 1 else { return }
        let to = NSMenuItem(title: L("Translate To"), action: nil, keyEquivalent: ""), list = NSMenu()
        for l in known { if let name = Translate.name(l) { list.addItem(MenuAction.item(name.prefix(1).capitalized + name.dropFirst()) { Translate.start(tab, to: l) }) } }
        to.submenu = list
        menu.addItem(to)
    }
}
