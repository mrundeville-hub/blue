import SwiftUI

// How the browser looks: window paint, page card, sidebar. Every value is a setting (Settings → Appearance);
// the defaults are the look Blue ships with.

/// The settings, for any view that draws the window: `private var look = Look()`.
struct Look: DynamicProperty {
    @AppStorage(Prefs.theme) var color = "" // hex; "" = the site's own color
    @AppStorage("theme2") var second = "" // hex; the bottom of a gradient
    @AppStorage(Prefs.paintStrength) var strength = 0.25
    @AppStorage("glass") var glass = false
    @AppStorage("grain") var grain = 0.0
    @AppStorage("siteTint") var siteTint = true
    @AppStorage("pageCorners") var corners = 10.0
    @AppStorage("pageMargin") var margin = 8.0
    @AppStorage("sidebarRight") var sidebarRight = false
    @AppStorage("tabsOnTop") var onTop = false
    @AppStorage("sidebarWidth") var sidebarWidth = Look.usualWidth
    static let usualWidth = 230.0, widths = 180.0...480.0
    /// The sidebar's width while its inner edge is dragged sideways.
    static func width(_ from: Double, dragged by: Double, right: Bool) -> Double {
        min(max(from + (right ? -by : by), widths.lowerBound), widths.upperBound).rounded()
    }
    @AppStorage(Prefs.density) var density = "compact"
    @AppStorage("sidebarText") var text = 14.0
    @AppStorage("favoriteColumns") var columns = 4

    var paint: Paint { Paint(color: color, second: second, strength: strength, glass: glass, grain: grain) }
    /// Rows grow with the text.
    var rowHeight: CGFloat { (density == "comfortable" ? 34 : 28) + max(0, text - 14) }
    static let keys = [Prefs.theme, "theme2", Prefs.paintStrength, "glass", "grain", "siteTint", "pageCorners", "pageMargin",
                       "sidebarRight", "tabsOnTop", "sidebarWidth", Prefs.density, "sidebarText", "favoriteColumns", Prefs.appearance, Prefs.tabIcons, Prefs.bookmarksBar]

    func apply(_ p: Paint) { (color, second, strength, glass, grain) = (p.color, p.second, p.strength, p.glass, p.grain) }
}

/// The window's color: one or two colors laid over white (or near-black in the dark theme).
struct Paint: Equatable {
    var color = "", second = "", strength = 0.25, glass = false, grain = 0.0

    typealias RGB = SIMD3<Double>

    static func rgb(_ hex: String) -> RGB? {
        guard hex.count == 6, let v = Int(hex, radix: 16) else { return nil }
        return RGB(Double(v >> 16 & 0xFF), Double(v >> 8 & 0xFF), Double(v & 0xFF)) / 255
    }

    /// How much of the color shows. Up to the middle it's a wash (25% renders as 15%); at the end, the color itself.
    var share: Double { strength <= 0.5 ? strength * 0.6 : 0.3 + (strength - 0.5) * 1.4 }

    /// The colors as they appear, top to bottom; empty = no paint chosen.
    func shown(dark: Bool) -> [RGB] {
        let base = dark ? RGB(0.086, 0.102, 0.11) : RGB(1, 1, 1)
        return [color, second].compactMap(Self.rgb).map { $0 * share + base * (1 - share) }
    }

    /// Text on the paint is white or black, whichever reads: a deep blue window needs white even in the light theme.
    func scheme(_ app: ColorScheme) -> ColorScheme {
        let c = shown(dark: app == .dark)
        guard !c.isEmpty else { return app }
        let light = c.map { 0.299 * $0.x + 0.587 * $0.y + 0.114 * $0.z }.reduce(0, +) / Double(c.count)
        return light < 0.55 ? .dark : .light
    }

    struct Preset: Identifiable {
        let name: String, paint: Paint
        var id: String { name }
    }

    static let presets = [
        Preset(name: "Site", paint: Paint()),
        Preset(name: "Blue", paint: Paint(color: "002FA7", strength: 1)),
        Preset(name: "Mist", paint: Paint(color: "D4F0FF")),
        Preset(name: "Glass", paint: Paint(color: "8E9BB3", strength: 0.35, glass: true)),
        Preset(name: "Paper", paint: Paint(color: "F1EBDF", strength: 1, grain: 0.5)),
        Preset(name: "Graphite", paint: Paint(color: "34373D", strength: 1)),
        Preset(name: "Sand", paint: Paint(color: "E4CFAE", second: "D9B892", strength: 1)),
        Preset(name: "Forest", paint: Paint(color: "1E4636", second: "12302A", strength: 1)),
        Preset(name: "Sea", paint: Paint(color: "002FA7", second: "1C93B8", strength: 1)),
        Preset(name: "Dusk", paint: Paint(color: "F6B8A0", second: "C98FC4", strength: 1)),
        Preset(name: "Rose", paint: Paint(color: "F3D3DC", strength: 1)),
        Preset(name: "Night", paint: Paint(color: "161A3A", second: "3A1F54", strength: 1)),
    ]
}

/// Draws the paint. `site` is the current page's own color, used when no color is chosen.
struct WindowPaint: View {
    let paint: Paint
    var site: NSColor?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let colors = paint.shown(dark: scheme == .dark).map { Color(red: $0.x, green: $0.y, blue: $0.z) }
        ZStack {
            if !colors.isEmpty {
                LinearGradient(colors: colors.count == 1 ? [colors[0], colors[0]] : colors, startPoint: .top, endPoint: .bottom)
                    .opacity(paint.glass ? 0.55 : 1)
            } else if let site {
                LinearGradient(colors: [Color(nsColor: site).opacity(0.22), Color(nsColor: site).opacity(0.08)], startPoint: .top, endPoint: .bottom)
                    .animation(.easeInOut(duration: 0.3), value: site)
            }
            if paint.grain > 0 { Image(decorative: Self.noise, scale: 2).resizable(resizingMode: .tile).opacity(paint.grain * 0.22) }
        }
    }

    /// Black and white specks, made once; fixed seed, so windows match.
    private static let noise: CGImage = {
        let n = 256
        var seed: UInt64 = 0x2FA7
        let pixels = (0..<n * n).flatMap { _ -> [UInt8] in
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let v = UInt8(truncatingIfNeeded: seed >> 56), a = v > 127 ? (v - 128) * 2 : (127 - v) * 2
            return v > 127 ? [a, a, a, a] : [0, 0, 0, a] // premultiplied white or black
        }
        return CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: CGDataProvider(data: Data(pixels) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }()
}

extension View {
    /// Popovers opened from the painted sidebar go back to the app's own light or dark.
    func appScheme() -> some View {
        environment(\.colorScheme, NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .dark : .light)
    }
}

// MARK: Settings → Appearance

struct AppearanceSettings: View {
    private var look = Look()
    @AppStorage(Prefs.appearance) private var appearance = "system"
    @AppStorage(Prefs.tabIcons) private var icons = "site"
    @AppStorage(Prefs.bookmarksBar) private var bookmarksBar = false
    // Changed on release: each new page size makes the open page lay itself out again.
    @State private var width: Double?
    @State private var margin: Double?

    var body: some View {
        GeometryReader { g in content(preview: g.size.height < 620 ? 140 : 210) } // a low window keeps room for the settings
    }

    private func content(preview height: CGFloat) -> some View {
        VStack(spacing: 0) {
            BrowserPreview(paint: look.paint, width: width ?? look.sidebarWidth, margin: margin ?? look.margin)
                .frame(width: 440, height: height)
                .padding(.top, 4).padding(.bottom, 8)
            Form {
                Section {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 6), spacing: 12) {
                        ForEach(Paint.presets) { p in
                            PresetTile(preset: p, chosen: look.paint == p.paint) { look.apply(p.paint) }
                        }
                    }
                    .padding(.vertical, 4)
                }
                Section("Color") {
                    LabeledContent("Color") {
                        HStack {
                            if look.color.isEmpty { Text("From the site").foregroundStyle(.secondary) } else { remove { (look.color, look.second) = ("", "") } }
                            well(look.$color, start: "D4F0FF")
                        }
                    }
                    if look.color.isEmpty {
                        Toggle("Tint the window with the site's color", isOn: look.$siteTint)
                    } else {
                        LabeledContent("Second color") {
                            HStack {
                                if look.second.isEmpty { Button("Add") { look.second = look.color } } else { remove { look.second = "" }; well(look.$second, start: look.color) }
                            }
                        }
                        slider(L("Strength"), look.$strength, 0.05...1, "\(Int((look.strength * 100).rounded()))%")
                        Toggle("Let the desktop show through", isOn: look.$glass)
                    }
                    slider(L("Grain"), look.$grain, 0...1, look.grain == 0 ? L("Off") : "\(Int((look.grain * 100).rounded()))%")
                }
                Section("Window") {
                    Picker("Theme", selection: $appearance) {
                        Text("System").tag("system")
                        Text("Light").tag("light")
                        Text("Dark").tag("dark")
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: appearance) { Prefs.applyAppearance() }
                    slider(L("Page corners"), look.$corners, 0...20, "\(Int(look.corners))")
                    held(L("Space around the page"), $margin, look.$margin, 0...16)
                    Toggle(isOn: $bookmarksBar) { Named(L("Bookmarks bar"), L("A thin row under the address bar.")) }
                }
                Section("Sidebar") {
                    Picker("Side", selection: Binding(get: { look.onTop ? "top" : look.sidebarRight ? "right" : "left" }, set: { (look.onTop, look.sidebarRight) = ($0 == "top", $0 == "right") })) {
                        Text("Left").tag("left")
                        Text("Right").tag("right")
                        Text("Top").tag("top")
                    }
                    .pickerStyle(.segmented)
                    held(L("Width"), $width, look.$sidebarWidth, Look.widths).disabled(look.onTop)
                    Picker("Rows", selection: look.$density) {
                        Text("Compact").tag("compact")
                        Text("Comfortable").tag("comfortable")
                    }
                    .pickerStyle(.segmented)
                    slider(L("Text size"), look.$text, 12...18, "\(Int(look.text))")
                    Picker("Tab icons", selection: $icons) {
                        Text("The site's").tag("site")
                        Text("Letters").tag("letters")
                    }
                    .pickerStyle(.segmented)
                    Picker("Favorites in a row", selection: look.$columns) { ForEach(3..<7) { Text("\($0)").tag($0) } }
                        .pickerStyle(.segmented)
                }
                Section {
                    HStack {
                        Spacer()
                        Button("Reset Appearance") {
                            for k in Look.keys { UserDefaults.standard.removeObject(forKey: k) }
                            Prefs.applyAppearance()
                        }
                    }
                }
            }
            .formStyle(.grouped)
        }
    }

    private func well(_ hex: Binding<String>, start: String) -> some View {
        ColorPicker("", selection: Binding(get: { Color(hex: hex.wrappedValue) ?? Color(hex: start)! }, set: { hex.wrappedValue = $0.hex }), supportsOpacity: false).labelsHidden()
    }

    private func remove(_ action: @escaping () -> Void) -> some View {
        Button(action: action) { Icon("x", size: 12) }.buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Remove color")
    }

    private func slider(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ shown: String) -> some View {
        LabeledContent(title) {
            Slider(value: value, in: range).frame(width: 220).accessibilityLabel(title)
            Text(shown).monospacedDigit().foregroundStyle(.secondary).frame(width: 42, alignment: .trailing)
        }
    }

    /// A slider that shows its value in the preview while dragged and applies it when let go.
    private func held(_ title: String, _ draft: Binding<Double?>, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        LabeledContent(title) {
            Slider(value: Binding(get: { draft.wrappedValue ?? value.wrappedValue }, set: { draft.wrappedValue = $0.rounded() }), in: range) { editing in
                if !editing, let v = draft.wrappedValue { value.wrappedValue = v; draft.wrappedValue = nil }
            }
            .frame(width: 220).accessibilityLabel(title)
            Text("\(Int(draft.wrappedValue ?? value.wrappedValue))").monospacedDigit().foregroundStyle(.secondary).frame(width: 42, alignment: .trailing)
        }
    }
}

/// The browser in small, drawn from the same settings (at 40%).
private struct BrowserPreview: View {
    let paint: Paint
    let width: Double, margin: Double
    private var look = Look()
    @Environment(\.colorScheme) private var scheme
    private let k = 0.4

    init(paint: Paint, width: Double, margin: Double) { (self.paint, self.width, self.margin) = (paint, width, margin) }

    var body: some View {
        let row = look.rowHeight * k
        let sidebar = VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 3) { ForEach(0..<3, id: \.self) { _ in Circle().fill(.primary.opacity(0.2)).frame(width: 5, height: 5) } }.padding(.bottom, 5)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: look.columns), spacing: 4) {
                ForEach(0..<look.columns, id: \.self) { _ in RoundedRectangle(cornerRadius: 3).fill(.white.opacity(paint.scheme(scheme) == .dark ? 0.16 : 0.5)).frame(height: 14) }
            }
            .padding(.bottom, 4)
            ForEach(Array(["Blue", "Yves Klein", "Monochrome", "Nice, 1957"].enumerated()), id: \.offset) { i, name in
                HStack(spacing: 4) {
                    AgentMark(size: 6).opacity(1 - Double(i) * 0.22)
                    Text(name).font(.system(size: look.text * k * 1.15)).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 4).frame(height: row)
                .background { if i == 0 { RoundedRectangle(cornerRadius: 3).fill(.white.opacity(paint.scheme(scheme) == .dark ? 0.3 : 0.92)) } }
            }
            Spacer(minLength: 0)
        }
        .padding(8).frame(width: width * k)
        .environment(\.colorScheme, paint.scheme(scheme))

        let strip = HStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { _ in Circle().fill(.primary.opacity(0.2)).frame(width: 5, height: 5) }
            ForEach(Array(["Blue", "Yves Klein", "Monochrome"].enumerated()), id: \.offset) { i, name in
                HStack(spacing: 4) { AgentMark(size: 6).opacity(1 - Double(i) * 0.22); Text(name).font(.system(size: look.text * k * 1.15)).lineLimit(1); Spacer(minLength: 0) }
                    .padding(.horizontal, 4).frame(width: 76, height: 12)
                    .background { if i == 0 { RoundedRectangle(cornerRadius: 3).fill(.white.opacity(paint.scheme(scheme) == .dark ? 0.3 : 0.92)) } }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8).padding(.top, 5)
        .environment(\.colorScheme, paint.scheme(scheme))

        VStack(spacing: 0) {
            if look.onTop { strip }
            HStack(spacing: 0) {
                if !look.sidebarRight, !look.onTop { sidebar }
                VStack(spacing: 0) {
                    Text("blue").font(.system(size: 7, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 14).background(.primary.opacity(0.04))
                    AgentMark(size: 44).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .background(.background)
                .clipShape(.rect(cornerRadius: look.corners * k))
                .shadow(color: .black.opacity(0.15), radius: 2, y: 1)
                .padding(margin * k)
                .padding(look.onTop ? .top : look.sidebarRight ? .trailing : .leading, look.onTop ? 0 : -margin * k)
                if look.sidebarRight, !look.onTop { sidebar }
            }
        }
        .background { WindowPaint(paint: paint, site: look.siteTint ? NSColor(AgentMark.blue) : nil) }
        .background(.background)
        .clipShape(.rect(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).stroke(.primary.opacity(0.12), lineWidth: 0.5) }
        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
        .accessibilityHidden(true)
    }
}

private struct PresetTile: View {
    let preset: Paint.Preset
    let chosen: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                WindowPaint(paint: preset.paint, site: .systemTeal)
                    .background(.background)
                    .overlay(alignment: .trailing) {
                        UnevenRoundedRectangle(topLeadingRadius: 3, bottomLeadingRadius: 3, bottomTrailingRadius: 3, topTrailingRadius: 3)
                            .fill(.background).padding(3).padding(.leading, 20)
                    }
                    .frame(height: 42)
                    .clipShape(.rect(cornerRadius: 7))
                    .overlay { RoundedRectangle(cornerRadius: 7).stroke(.primary.opacity(0.12), lineWidth: 0.5) }
                    .padding(3)
                    .overlay { RoundedRectangle(cornerRadius: 10).stroke(chosen ? Color.accentColor : .clear, lineWidth: 2) }
                Text(named(preset.name)).font(.system(size: 11)).foregroundStyle(chosen ? .primary : .secondary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
