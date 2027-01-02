import SwiftUI

/// The icon in the Dock, chosen in Settings → Appearance. While Blue is closed Sources/DockTile/DockTile.m shows it.
/// The pictures: Resources/appicons, drawn by scripts/icons.
enum AppIcon: String, CaseIterable {
    case original = "", white, glass, sky, night, chrome, bGlass = "b-glass", bWhite = "b-white"
    case opal, mist, paper, graphite, sand, forest, sea, dusk, rose, orbit // these go with the themes
    case tokyoNight = "tokyo-night", catppuccin, latte, dracula, nord, gruvbox, oneDark = "one-dark", rosePine = "rose-pine", everforest, kanagawa, monokai, solarized // and these with the code editors'

    var name: String {
        switch self {
        case .original: L("Usual")
        case .white: L("White")
        case .glass: L("Glass")
        case .sky: L("Sky")
        case .night: L("Night")
        case .chrome: L("Chrome")
        case .bGlass: L("Glass b")
        case .bWhite: L("White b")
        case .opal: L("Opal")
        case .orbit: L("Orbit")
        case .mist: L("Mist")
        case .paper: L("Paper")
        case .graphite: L("Graphite")
        case .sand: L("Sand")
        case .forest: L("Forest")
        case .sea: L("Sea")
        case .dusk: L("Dusk")
        case .rose: L("Rose")
        case .tokyoNight: "Tokyo Night"
        case .oneDark: "One Dark"
        case .rosePine: "Rosé Pine"
        case .catppuccin, .latte, .dracula, .nord, .gruvbox, .everforest, .kanagawa, .monokai, .solarized: rawValue.capitalized
        }
    }

    var file: String { self == .original ? "AppIcon.icns" : "appicons/\(rawValue).heic" }
    @MainActor var image: NSImage { Self.images[self] ?? NSApp.applicationIconImage }
    @MainActor private static let images = Dictionary(uniqueKeysWithValues: allCases.compactMap { i in
        Bundle.main.resourceURL.flatMap { NSImage(contentsOf: $0.appending(path: i.file)) }.map { (i, $0) }
    })

    @MainActor static func apply() {
        let icon = AppIcon(rawValue: UserDefaults.standard.string(forKey: Prefs.appIcon) ?? "") ?? .original
        NSApp.applicationIconImage = icon == .original ? nil : icon.image
        guard let id = Bundle.main.bundleIdentifier else { return }
        DistributedNotificationCenter.default().postNotificationName(.init(id + ".icon"), object: nil, deliverImmediately: true)
    }
}

struct AppIconTile: View {
    let icon: AppIcon
    let chosen: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(nsImage: icon.image).resizable().frame(width: 60, height: 60)
                    .overlay { RoundedRectangle(cornerRadius: 15).stroke(chosen ? Color.accentColor : .clear, lineWidth: 2) }
                Text(icon.name).font(.system(size: 11)).foregroundStyle(chosen ? .primary : .secondary)
            }
            .frame(maxWidth: .infinity).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
