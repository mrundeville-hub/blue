import SwiftUI

// How the browser looks: window paint, page card, sidebar. Every value is a setting (Settings → Appearance);
// the defaults are the look Blue ships with.

/// The settings, for any view that draws the window: `private var look = Look()`.
struct Look: DynamicProperty {
    @AppStorage(Prefs.theme) var color = "" // hex; "" = the site's own color
    @AppStorage("theme2") var second = "" // hex; the bottom of a gradient
    @AppStorage(Prefs.paintStrength) var strength = 0.25
    @AppStorage("glass") var glass = false
    @AppStorage("glassClear") var clear = Paint.usualClear
    @AppStorage("glassFrost") var frost = 1.0
    @AppStorage("grain") var grain = 0.0
    @AppStorage("siteTint") var siteTint = true
    @AppStorage("pageCorners") var corners = 12.0
    @AppStorage("pageMargin") var margin = 5.0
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
    @AppStorage("art") var art = "" // ArtKind
    @AppStorage("artLight") var artLight = 0.5
    @AppStorage("artMoves") var artMoves = true
    @AppStorage("artOwn") var artOwn = ""
    @AppStorage("artPicture") var artPicture = "" // the name of the picture in ArtKind.file and when it was chosen

    var paint: Paint { Paint(color: color, second: second, strength: strength, glass: glass, clear: clear, frost: frost, grain: grain) }
    /// Rows grow with the text.
    var rowHeight: CGFloat { (density == "comfortable" ? 34 : 26) + max(0, text - 14) }
    static let keys = [Prefs.theme, "theme2", Prefs.paintStrength, "glass", "glassClear", "glassFrost", "grain", "art", "artLight", "artMoves", "artOwn", "artPicture", "siteTint", "pageCorners", "pageMargin",
                       "sidebarRight", "tabsOnTop", "sidebarWidth", Prefs.density, "sidebarText", "favoriteColumns", Prefs.appearance, Prefs.tabIcons, Prefs.bookmarksBar, Prefs.animations, Prefs.appIcon]

    func apply(_ p: Paint) { (color, second, strength, glass, clear, frost, grain) = (p.color, p.second, p.strength, p.glass, p.clear, p.frost, p.grain) }
}

/// The window's color: one or two colors laid over white (or near-black in the dark theme).
struct Paint: Equatable {
    static let usualClear = 0.45
    var color = "", second = "", strength = 0.25, glass = false, clear = usualClear, frost = 1.0, grain = 0.0

    /// The desktop shows through: always without a color of one's own, or when asked for.
    var isGlass: Bool { color.isEmpty || glass }
    /// 0 up to the usual transparency, then growing to 1.
    private var thin: Double { max(0, (clear - Self.usualClear) / (1 - Self.usualClear)) }
    /// The less frost, the more of a wash there must be, or white words are lost on a white desktop.
    private var wash: Double { min(1, (1 - frost) * 2) * (0.8 - 0.4 * clear) }
    /// How opaque the color lies on the glass; without a color, how much of the site's tint is left.
    var cover: Double { !isGlass ? 1 : color.isEmpty ? 1 - thin * 0.8 : max(0.06, 1 - clear, wash) }
    /// Without a color the wash is the plain window's.
    var plain: Double { color.isEmpty ? max(1 - clear / Self.usualClear, wash) : 0 }
    /// The frost, from bare (0) over liquid glass (the middle) to matte (1), as two layers: milk over a blur.
    /// The blur stays whole under thin milk; half of it would show the desktop twice, sharp and blurred.
    var matte: Double { isGlass ? max(0, frost * 2 - 1) * (1 - thin * 0.5) : 0 }
    var liquid: Double { isGlass && matte < 1 ? min(1, frost * 3) : 0 }
    typealias RGB = SIMD3<Double>

    static func rgb(_ hex: String) -> RGB? {
        guard hex.count == 6, let v = Int(hex, radix: 16) else { return nil }
        return RGB(Double(v >> 16 & 0xFF), Double(v >> 8 & 0xFF), Double(v & 0xFF)) / 255
    }

    /// How much of the color shows. Up to the middle it's a wash (25% renders as 15%); at the end, the color itself.
    var share: Double { strength <= 0.5 ? strength * 0.6 : 0.3 + (strength - 0.5) * 1.4 }

    /// What the color is laid over.
    static func base(dark: Bool) -> RGB { dark ? RGB(0.086, 0.102, 0.11) : RGB(1, 1, 1) }

    /// The colors as they appear, top to bottom; empty = no paint chosen.
    func shown(dark: Bool) -> [RGB] {
        let base = Self.base(dark: dark)
        return [color, second].compactMap(Self.rgb).map { $0 * share + base * (1 - share) }
    }

    /// Text on the paint is white or black, whichever reads: a deep blue window needs white even in the light theme.
    func scheme(_ app: ColorScheme) -> ColorScheme {
        let c = shown(dark: app == .dark)
        guard !c.isEmpty else { return app }
        let light = c.map { 0.299 * $0.x + 0.587 * $0.y + 0.114 * $0.z }.reduce(0, +) / Double(c.count)
        return light < 0.55 ? .dark : .light
    }

    /// The words' own colors, in the themes of code editors: the names, and what is lesser beside them.
    struct Ink: Equatable {
        let words: RGB, lesser: RGB
        init?(_ words: String, _ lesser: String) {
            guard let w = Paint.rgb(words), let l = Paint.rgb(lesser) else { return nil }
            (self.words, self.lesser) = (w, l)
        }
    }

    struct Preset: Identifiable {
        let name: String, paint: Paint
        var material = false
        var ink: Ink?
        var id: String { name }
    }

    /// The preset these colors come from, however strong: they bring its material and its ink.
    private var preset: Preset? { color.isEmpty ? nil : Self.presets.first { $0.paint.color == color && $0.paint.second == second } }
    /// A quiet picture that lies behind the tabs as part of the color.
    var material: String? { preset.flatMap { $0.material ? $0.name.lowercased() : nil } }
    /// Only at full strength: on a paler window the words are white or black, whichever reads.
    var ink: Ink? { strength == 1 && !glass ? preset?.ink : nil }

    static let presets = [
        Preset(name: "Site", paint: Paint()),
        Preset(name: "Blue", paint: Paint(color: "002FA7", strength: 1)),
        Preset(name: "Mist", paint: Paint(color: "D4F0FF"), material: true),
        Preset(name: "Glass", paint: Paint(color: "8E9BB3", strength: 0.35, glass: true)),
        Preset(name: "Paper", paint: Paint(color: "F1EBDF", strength: 1, grain: 0.5), material: true),
        Preset(name: "Graphite", paint: Paint(color: "34373D", strength: 1), material: true),
        Preset(name: "Sand", paint: Paint(color: "E4CFAE", second: "D9B892", strength: 1), material: true),
        Preset(name: "Forest", paint: Paint(color: "1E4636", second: "12302A", strength: 1), material: true),
        Preset(name: "Sea", paint: Paint(color: "002FA7", second: "0A4A64", strength: 1), material: true),
        Preset(name: "Dusk", paint: Paint(color: "F6B8A0", second: "C98FC4", strength: 1), material: true),
        Preset(name: "Rose", paint: Paint(color: "F3D3DC", strength: 1), material: true),
        Preset(name: "Night", paint: Paint(color: "161A3A", second: "3A1F54", strength: 1), material: true),
        // Code editors' own, by their published palettes.
        Preset(name: "Tokyo Night", paint: Paint(color: "1A1B26", strength: 1), ink: Ink("C0CAF5", "7AA2F7")),
        Preset(name: "Catppuccin", paint: Paint(color: "1E1E2E", strength: 1), ink: Ink("CDD6F4", "CBA6F7")),
        Preset(name: "Latte", paint: Paint(color: "EFF1F5", strength: 1), ink: Ink("4C4F69", "8839EF")),
        Preset(name: "Dracula", paint: Paint(color: "282A36", strength: 1), ink: Ink("F8F8F2", "BD93F9")),
        Preset(name: "Nord", paint: Paint(color: "2E3440", strength: 1), ink: Ink("ECEFF4", "88C0D0")),
        Preset(name: "Gruvbox", paint: Paint(color: "282828", strength: 1), ink: Ink("EBDBB2", "FABD2F")),
        Preset(name: "One Dark", paint: Paint(color: "282C34", strength: 1), ink: Ink("D7DAE0", "61AFEF")),
        Preset(name: "Rosé Pine", paint: Paint(color: "191724", strength: 1), ink: Ink("E0DEF4", "EBBCBA")),
        Preset(name: "Everforest", paint: Paint(color: "2D353B", strength: 1), ink: Ink("D3C6AA", "A7C080")),
        Preset(name: "Kanagawa", paint: Paint(color: "1F1F28", strength: 1), ink: Ink("DCD7BA", "7E9CD8")),
        Preset(name: "Monokai", paint: Paint(color: "272822", strength: 1), ink: Ink("F8F8F2", "A6E22E")),
        Preset(name: "Solarized", paint: Paint(color: "002B36", strength: 1), ink: Ink("EEE8D5", "2AA198")),
    ]
}

/// Resources/themes, drawn by scripts/themes.py.
@MainActor enum Material {
    static var folder = Bundle.main.resourceURL?.appending(path: "themes")
    private static var whole: (name: String, image: CGImage)? // only the chosen one: 10 MB
    private static var small: [String: CGImage] = [:]

    static func image(_ name: String, small isSmall: Bool) -> CGImage? {
        if let known = isSmall ? small[name] : whole?.name == name ? whole?.image : nil { return known }
        guard let url = folder?.appending(path: "\(name).heic"), let s = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        guard !isSmall else {
            small[name] = CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 640] as CFDictionary)
            return small[name]
        }
        whole = CGImageSourceCreateImageAtIndex(s, 0, nil).map { (name, $0) }
        return whole?.image
    }
}

/// Draws the paint. `site` is the current page's own color, used when no color is chosen.
struct WindowPaint: View {
    let paint: Paint
    var site: NSColor?
    var small = false // in Settings
    @AppStorage("sidebarRight") private var sidebarRight = false
    @Environment(\.colorScheme) private var scheme

    /// The hue next to the site's own, as in opal.
    private func neighbor(_ c: NSColor) -> NSColor {
        guard let c = c.usingColorSpace(.sRGB) else { return c }
        return NSColor(hue: (c.hueComponent + 0.1).truncatingRemainder(dividingBy: 1), saturation: c.saturationComponent, brightness: c.brightnessComponent, alpha: 1)
    }

    var body: some View {
        let color = { (c: Paint.RGB) in Color(red: c.x, green: c.y, blue: c.z) }
        let colors = paint.shown(dark: scheme == .dark).map(color)
        ZStack {
            if paint.plain > 0 { Color(nsColor: .windowBackgroundColor).opacity(paint.plain) }
            if let picture = paint.material.flatMap({ Material.image($0, small: small) }) {
                color(Paint.base(dark: scheme == .dark))
                    .overlay(alignment: .bottomLeading) { Image(decorative: picture, scale: 1).resizable().scaledToFill().opacity(paint.share) }
                    .clipped()
                    .scaleEffect(x: sidebarRight ? -1 : 1) // its best part lies under the sidebar
                    .opacity(paint.cover)
            } else if !colors.isEmpty {
                LinearGradient(colors: colors.count == 1 ? [colors[0], colors[0]] : colors, startPoint: .top, endPoint: .bottom)
                    .opacity(paint.cover)
            } else if let site {
                LinearGradient(colors: [Color(nsColor: site).opacity(0.22), Color(nsColor: site).opacity(0.08), Color(nsColor: neighbor(site)).opacity(0.16)], startPoint: .top, endPoint: .bottom)
                    .opacity(paint.cover)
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

/// What lies behind the paint: the desktop, through glass as frosted as the user likes it.
struct WindowGlass: ViewModifier {
    private var look = Look()

    func body(content: Self.Content) -> some View {
        let paint = look.paint
        content
            .background { if paint.liquid > 0 { Liquid(alpha: paint.liquid).ignoresSafeArea() } }
            // Painted windows are opaque; a material on top would wash the paint out.
            .containerBackground(paint.matte > 0 ? AnyShapeStyle(.ultraThinMaterial.opacity(paint.matte)) : AnyShapeStyle(.clear), for: .window)
    }

    private struct Liquid: NSViewRepresentable {
        let alpha: Double
        func makeNSView(context: Context) -> NSGlassEffectView {
            let v = NSGlassEffectView()
            v.style = .clear
            return v
        }
        func updateNSView(_ v: NSGlassEffectView, context: Context) { v.alphaValue = alpha }
    }
}

extension Color {
    init(_ c: Paint.RGB) { self.init(red: c.x, green: c.y, blue: c.z) }
}

extension EnvironmentValues {
    @Entry var ink: Paint.Ink?
}

extension View {
    /// Words and icons that read on the paint.
    func onPaint(_ paint: Paint, _ app: ColorScheme) -> some View {
        foregroundStyle(paint.ink.map { AnyShapeStyle(Color($0.words)) } ?? AnyShapeStyle(.foreground))
            .environment(\.ink, paint.ink).environment(\.colorScheme, paint.scheme(app))
    }

    /// Popovers opened from the painted sidebar go back to the app's own light or dark.
    func appScheme() -> some View { modifier(AppScheme()) }
}

private struct AppScheme: ViewModifier {
    @Environment(\.ink) private var ink
    func body(content: Self.Content) -> some View {
        content.foregroundStyle(ink == nil ? AnyShapeStyle(.foreground) : AnyShapeStyle(Color.primary)).environment(\.ink, nil)
            .environment(\.colorScheme, NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .dark : .light)
    }
}

// MARK: Settings → Appearance

struct AppearanceSettings: View {
    private var look = Look()
    @AppStorage(Prefs.appearance) private var appearance = "system"
    @AppStorage(Prefs.tabIcons) private var icons = "site"
    @AppStorage(Prefs.bookmarksBar) private var bookmarksBar = false
    @AppStorage(Prefs.animations) private var animations = false
    @AppStorage(Prefs.appIcon) private var appIcon = ""
    // Changed on release: each new page size makes the open page lay itself out again.
    @State private var width: Double?
    @State private var margin: Double?
    @State private var pictureFailed = false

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
                    tiles(Paint.presets.filter { $0.ink == nil })
                }
                Section("From code editors") {
                    tiles(Paint.presets.filter { $0.ink != nil })
                }
                Section("App icon") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 6), spacing: 10) {
                        ForEach(AppIcon.allCases, id: \.rawValue) { i in AppIconTile(icon: i, chosen: appIcon == i.rawValue) { appIcon = i.rawValue } }
                    }
                    .padding(.vertical, 4)
                    .onChange(of: appIcon) { AppIcon.apply() }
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
                    }
                    slider(L("Grain"), look.$grain, 0...1, look.grain == 0 ? L("Off") : "\(Int((look.grain * 100).rounded()))%")
                }
                Section("Glass") {
                    if !look.color.isEmpty { Toggle("Let the desktop show through", isOn: look.$glass) }
                    if look.paint.isGlass {
                        slider(L("Transparency"), look.$clear, 0...1, "\(Int((look.clear * 100).rounded()))%")
                        LabeledContent {
                            Slider(value: look.$frost, in: 0...1).frame(width: 220).accessibilityLabel("Frost")
                            Text("\(Int((look.frost * 100).rounded()))%").monospacedDigit().foregroundStyle(.secondary).frame(width: 42, alignment: .trailing)
                        } label: { Named(L("Frost"), look.frost < 0.25 ? L("See-through") : look.frost < 0.75 ? L("Liquid") : L("Matte")) }
                    }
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
                    Toggle(isOn: $animations) { Named(L("Animations"), L("A file flies to Downloads, a peek grows into a tab, a tab gives way under a click.")) }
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
                Section("Pattern in the sidebar") {
                    Picker("Pattern", selection: look.$art) { ForEach(ArtKind.allCases, id: \.rawValue) { Text($0.name).tag($0.rawValue) } }
                    if look.art == ArtKind.own.rawValue {
                        TextEditor(text: look.$artOwn).font(.system(size: 11, design: .monospaced)).frame(height: 120)
                            .accessibilityLabel("Your own letters")
                        Text("Paste a picture made of letters. It is drawn as wide as the sidebar.").font(.caption).foregroundStyle(.secondary)
                    }
                    if look.art == ArtKind.picture.rawValue {
                        LabeledContent {
                            Button("Choose…", action: choosePicture)
                        } label: {
                            Named(look.artPicture.isEmpty ? L("No picture yet") : look.artPicture.components(separatedBy: "\n")[0], pictureFailed ? L("This picture can't be drawn with letters.") : L("Blue finds what is in front and draws it with letters. The picture stays on this Mac."))
                        }
                    }
                    if !look.art.isEmpty {
                        slider(L("Brightness"), look.$artLight, 0.1...1, "\(Int((look.artLight * 100).rounded()))%")
                        Toggle(isOn: look.$artMoves) { Named(L("The letters light up"), L("Here and there a few letters turn white and fade. They rest while you are in another app and in Low Power Mode.")) }
                    }
                }
                .disabled(look.onTop)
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

    private func tiles(_ presets: [Paint.Preset]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 6), spacing: 12) {
            ForEach(presets) { p in
                PresetTile(preset: p, chosen: look.paint == p.paint) { look.apply(p.paint) }
            }
        }
        .padding(.vertical, 4)
    }

    private func choosePicture() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            let data = await Task.detached { ArtPicture.prepare(url) }.value
            pictureFailed = data == nil || (try? data?.write(to: ArtKind.file, options: .atomic)) == nil
            if !pictureFailed { look.artPicture = "\(url.lastPathComponent)\n\(Date.now.timeIntervalSince1970)" }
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
    @AppStorage(Prefs.appIcon) private var appIcon = ""
    private var look = Look()
    @Environment(\.colorScheme) private var scheme
    private let k = 0.4

    /// Something for the glass to show: a desktop as this much frost would blur it.
    private var desktop: some View {
        ZStack {
            LinearGradient(colors: [Color(hex: "F0A878")!, Color(hex: "7F93E8")!], startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(alignment: .leading, spacing: 9) { ForEach(0..<12) { i in Capsule().fill(.black.opacity(0.55)).frame(width: CGFloat(90 + i * 67 % 150), height: 4) } }.frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 14)
        }
        .blur(radius: paint.frost * 14)
        .overlay { Rectangle().fill(.background).opacity(paint.matte * 0.6) }
    }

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
                .background { if i == 0 { RoundedRectangle(cornerRadius: 3).fill(.white.opacity(SidebarChip.lit(dark: paint.scheme(scheme) == .dark, ink: paint.ink != nil))) } }
            }
            Spacer(minLength: 0)
        }
        .padding(8).frame(width: width * k)
        .background { SidebarArt(scale: 0.4) }
        .onPaint(paint, scheme)

        let strip = HStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { _ in Circle().fill(.primary.opacity(0.2)).frame(width: 5, height: 5) }
            ForEach(Array(["Blue", "Yves Klein", "Monochrome"].enumerated()), id: \.offset) { i, name in
                HStack(spacing: 4) { AgentMark(size: 6).opacity(1 - Double(i) * 0.22); Text(name).font(.system(size: look.text * k * 1.15)).lineLimit(1); Spacer(minLength: 0) }
                    .padding(.horizontal, 4).frame(width: 76, height: 12)
                    .background { if i == 0 { RoundedRectangle(cornerRadius: 3).fill(.white.opacity(SidebarChip.lit(dark: paint.scheme(scheme) == .dark, ink: paint.ink != nil))) } }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8).padding(.top, 5)
        .onPaint(paint, scheme)

        VStack(spacing: 0) {
            if look.onTop { strip }
            HStack(spacing: 0) {
                if !look.sidebarRight, !look.onTop { sidebar }
                VStack(spacing: 0) {
                    Text("blue").font(.system(size: 7, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 14).background(.primary.opacity(0.04))
                    Image(nsImage: (AppIcon(rawValue: appIcon) ?? .original).image).resizable().frame(width: 64, height: 64).accessibilityHidden(true).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .background(.background)
                .clipShape(.rect(cornerRadius: look.corners * k))
                .shadow(color: .black.opacity(0.15), radius: 2, y: 1)
                .padding(margin * k)
                .padding(look.onTop ? .top : look.sidebarRight ? .trailing : .leading, look.onTop ? 0 : -margin * k)
                if look.sidebarRight, !look.onTop { sidebar }
            }
        }
        .background { WindowPaint(paint: paint, site: look.siteTint ? NSColor(AgentMark.blue) : nil, small: true) }
        .background { if paint.isGlass { desktop } }
        .background(.background)
        .clipShape(.rect(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).stroke(.primary.opacity(0.12), lineWidth: 0.5) }
        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
        .accessibilityHidden(true)
    }
}

struct PresetTile: View {
    let preset: Paint.Preset
    let chosen: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                WindowPaint(paint: preset.paint, site: .systemTeal, small: true)
                    .background(.background)
                    .overlay(alignment: .trailing) {
                        UnevenRoundedRectangle(topLeadingRadius: 3, bottomLeadingRadius: 3, bottomTrailingRadius: 3, topTrailingRadius: 3)
                            .fill(.background).padding(3).padding(.leading, 20)
                    }
                    .overlay(alignment: .topLeading) {
                        if let ink = preset.ink {
                            VStack(alignment: .leading, spacing: 4) {
                                Capsule().fill(Color(ink.lesser)).frame(width: 7, height: 2.5)
                                ForEach([11.0, 8], id: \.self) { Capsule().fill(Color(ink.words)).frame(width: $0, height: 2.5) }
                            }
                            .padding(.leading, 5).padding(.top, 9)
                        }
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
