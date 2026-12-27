import SwiftUI

// Small pieces the whole window shares, so a button, a search field and an empty list look the same everywhere.

/// An icon button: a square that lights up under the pointer and dips when pressed.
struct Lit: ButtonStyle {
    var side: CGFloat = 28
    var fg = Color.primary
    var active = false
    /// In a tab's row: it takes clicks over the whole height, for one just past ✕ would open the tab.
    var inRow = false

    func makeBody(configuration: Configuration) -> some View { Lighting(style: self, configuration: configuration) }

    private struct Lighting: View {
        let style: Lit, configuration: Configuration
        @State private var hover = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            let shade = !enabled ? 0 : configuration.isPressed ? 0.18 : style.active || hover ? 0.1 : 0
            configuration.label.frame(width: style.side, height: style.side)
                .background(style.fg.opacity(shade), in: .rect(cornerRadius: style.inRow ? 6 : 8))
                .padding(style.inRow ? EdgeInsets(top: (26 - style.side) / 2, leading: 1, bottom: (26 - style.side) / 2, trailing: 1) : EdgeInsets()).contentShape(.rect)
                .opacity(enabled ? 1 : 0.4)
                .onHover { hover = $0 }
        }
    }
}

/// A tab's name: one too long for its row fades out at the end, so more of it is seen than with "…".
struct Title: View {
    let text: String, fade: CGFloat
    init(_ text: String, fade: CGFloat = 24) { (self.text, self.fade) = (text, fade) }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            Text(text).lineLimit(1)
            Text(text).lineLimit(1).hidden().frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .leading) { Text(text).lineLimit(1).fixedSize() }
                .mask { HStack(spacing: 0) { Color.black; LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: fade) } }
        }
        .layoutPriority(1) // before the empty space beside it
    }
}

/// The sidebar's lesser words. The system's `.secondary` is made for a plain window: on a painted light one it fades to 3.4:1.
/// Not for a view with `.primary` ones inside: they would take this as theirs.
struct Muted: ShapeStyle {
    static let share = 0.65
    func resolve(in environment: EnvironmentValues) -> Color { (environment.colorScheme == .dark ? Color.white : .black).opacity(Self.share) }
}

extension ShapeStyle where Self == Muted { static var muted: Muted { Muted() } }

/// A sidebar row that isn't a tab lights up like one.
private struct HoverChip: ViewModifier {
    let active: Bool
    @State private var hover = false
    func body(content: Self.Content) -> some View { content.sidebarChip(active: active, idle: hover ? 0.35 : 0).contentShape(.rect).onHover { hover = $0 } }
}

/// A row in a list on a plain background.
private struct HoverRow: ViewModifier {
    @State private var hover = false
    func body(content: Self.Content) -> some View { content.background(.primary.opacity(hover ? 0.06 : 0), in: .rect(cornerRadius: 8)).contentShape(.rect).onHover { hover = $0 } }
}

/// What floats over a page: glass, thick enough that words on it read over any page.
private struct Panel<S: Shape>: ViewModifier {
    let shape: S, shadow: CGFloat
    @Environment(\.colorScheme) private var scheme
    func body(content: Self.Content) -> some View {
        content.background(scheme == .dark ? Color(white: 0.19).opacity(0.9) : .white.opacity(0.85), in: shape).glassEffect(.regular, in: shape)
            .shadow(color: .black.opacity(0.2), radius: shadow, y: shadow / 2.5) // a white one on a white page has only this
    }
}

extension View {
    func panel(_ shape: some Shape, shadow: CGFloat = 10) -> some View { modifier(Panel(shape: shape, shadow: shadow)) }
    func hoverChip(active: Bool = false) -> some View { modifier(HoverChip(active: active)) }
    func hoverRow() -> some View { modifier(HoverRow()) }
}

/// A button of a window over the browser: a peek's, a little window's.
struct RoundButton: View {
    let icon: String, help: String
    var side: CGFloat = 34
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Icon(icon, size: side * 0.47).foregroundStyle(Color.primary).frame(width: side, height: side)
                .background(Color.primary.opacity(hover ? 0.1 : 0), in: .circle).background(.background, in: .circle) // no glass: it washes a small icon out
                .shadow(color: .black.opacity(0.2), radius: 3, y: 1).contentShape(.circle)
        }
        .buttonStyle(.plain).onHover { hover = $0 }.tip(help)
    }
}

struct SearchField: View {
    let prompt: LocalizedStringKey
    @Binding var text: String

    var body: some View {
        HStack(spacing: 8) {
            Icon("magnifying-glass", size: 14).foregroundStyle(.secondary)
            TextField(prompt, text: $text).textFieldStyle(.plain)
            if !text.isEmpty { Button { text = "" } label: { Icon("x", size: 11).foregroundStyle(.secondary).contentShape(.rect) }.buttonStyle(.plain).accessibilityLabel("Clear") }
        }
        .padding(.horizontal, 12).frame(height: 32)
        .background(.primary.opacity(0.07), in: .capsule)
    }
}

/// What a list says when there is nothing in it.
struct EmptyNote: View {
    let icon: String, title: LocalizedStringKey
    var text: LocalizedStringKey?

    var body: some View {
        VStack(spacing: 6) {
            Icon(icon, size: 28).foregroundStyle(.tertiary).padding(.bottom, 4)
            Text(title).fontWeight(.semibold)
            if let text { Text(text).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true) }
        }
        .frame(maxWidth: 340).padding(24)
        .frame(maxWidth: .infinity)
    }
}

/// Blue's own pages with a long list (History, Bookmarks, the journal): one column in the middle, its search on top.
struct ListPage<Tools: View, Rows: View>: View {
    static var width: CGFloat { 760 }
    let prompt: LocalizedStringKey
    @Binding var query: String
    let empty: EmptyNote?
    @ViewBuilder let tools: Tools
    @ViewBuilder let rows: Rows

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) { SearchField(prompt: prompt, text: $query); tools }
                .padding(.horizontal, 16).frame(maxWidth: Self.width).padding(.vertical, 14)
            if let empty { empty.frame(maxHeight: .infinity) } else {
                rows.listStyle(.inset).scrollContentBackground(.hidden).environment(\.defaultMinListRowHeight, 32)
                    .frame(maxWidth: Self.width)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// "Today", "Yesterday", then the date.
func dayTitle(_ day: Date) -> String {
    let f = DateFormatter()
    (f.dateStyle, f.timeStyle, f.doesRelativeDateFormatting, f.formattingContext) = (.full, .none, true, .beginningOfSentence)
    return f.string(from: day)
}
