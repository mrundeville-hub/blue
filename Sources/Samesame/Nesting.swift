import SwiftUI

// Settings → Tabs → "Nest links under their page": a link opened in a new tab stands under the tab it came from.

struct NestedRow: Identifiable {
    let tab: Tab, depth: Int
    /// How many tabs stand under it, at any depth.
    let inside: Int
    var id: Tab.ID { tab.id }
}

extension Browser {
    /// Every tab right after the one it belongs to. A tab whose parent isn't in the list stands on its own.
    static func tree(_ list: [Tab]) -> [(tab: Tab, depth: Int)] {
        guard list.contains(where: { $0.parent != nil }) else { return list.map { ($0, 0) } }
        let ids = Set(list.map(\.id))
        let under = Dictionary(grouping: list) { t in t.parent.flatMap { ids.contains($0) ? $0 : nil } }
        var out: [(tab: Tab, depth: Int)] = []
        func walk(_ tabs: [Tab], _ depth: Int) { for t in tabs { out.append((t, depth)); walk(under[t.id] ?? [], depth + 1) } }
        walk(under[nil] ?? [], 0)
        if out.count < list.count { let seen = Set(out.map(\.tab.id)); out += list.filter { !seen.contains($0.id) }.map { ($0, 0) } } // a loop in a damaged session: no tab gets lost
        return out
    }

    /// Today as the sidebar shows it: a closed branch hides its tabs, except the one on screen.
    var todayRows: [NestedRow] {
        let all = Self.tree(today)
        var out: [NestedRow] = [], closed: Int?
        for (i, (tab, depth)) in all.enumerated() {
            if let c = closed, depth > c { if isActive(tab) { out.append(NestedRow(tab: tab, depth: c + 1, inside: 0)) }; continue }
            let inside = all[(i + 1)...].prefix { $0.depth > depth }.count
            closed = tab.collapsed && inside > 0 ? depth : nil
            out.append(NestedRow(tab: tab, depth: depth, inside: inside))
        }
        let shown = Set(sidebarRows(out.map(\.tab)).map(\.id))
        return out.filter { shown.contains($0.id) }
    }

    func nested(in tab: Tab) -> [Tab] {
        let all = Self.tree(today)
        guard let i = all.firstIndex(where: { $0.tab === tab }) else { return [] }
        return all[(i + 1)...].prefix { $0.depth > all[i].depth }.map(\.tab)
    }

    /// The tab goes away or elsewhere; what stood under it moves up a level.
    func liftNested(from tab: Tab) { for t in tabs where t.parent == tab.id { t.parent = tab.parent } }

    /// The setting was turned off.
    func flatten() {
        let order = today
        for t in tabs { (t.parent, t.collapsed) = (nil, false) }
        let spots = tabs.indices.filter { i in order.contains { $0 === tabs[i] } }
        for (i, t) in zip(spots, order) { tabs[i] = t }
        save()
    }
}

extension Tab {
    /// `tab` was opened by a link of this one.
    func nest(_ tab: Tab) { if Prefs.nestsTabs, kind == .today, !agent, !tab.agent { tab.parent = id } }
}
