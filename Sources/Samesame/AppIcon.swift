import SwiftUI

/// The icon in the Dock, chosen in Settings → Appearance. While Blue is closed Sources/DockTile/DockTile.m shows it.
/// The pictures: Resources/appicons, drawn by scripts/icons.
enum AppIcon: String, CaseIterable {
    case original = "", white, glass, sky, night, chrome, bGlass = "b-glass", bWhite = "b-white"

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
                Image(nsImage: icon.image).resizable().frame(width: 72, height: 72)
                    .overlay { RoundedRectangle(cornerRadius: 18).stroke(chosen ? Color.accentColor : .clear, lineWidth: 2) }
                Text(icon.name).font(.system(size: 11)).foregroundStyle(chosen ? .primary : .secondary)
            }
            .frame(maxWidth: .infinity).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
