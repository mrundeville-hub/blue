import SwiftUI

/// The first launch, and Help → Welcome to Blue: a look, things from the browser used before, a few keys. Every step can be skipped.
struct WelcomeView: View {
    enum Step { case look, bringIn, ready }

    @Environment(Browser.self) private var browser
    @Environment(\.dismiss) private var dismiss
    @State var step = Step.look
    @State private var isDefault = GeneralSettings.checkDefault()
    private let look = Look()

    var body: some View {
        VStack(spacing: 18) {
            switch step {
            case .look:
                title("Welcome to Blue", "Pick a look. The window behind changes with it.")
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 8) {
                    ForEach(Paint.presets) { p in PresetTile(preset: p, chosen: look.paint == p.paint) { look.apply(p.paint) } }
                }
                button("Continue") { step = Importer.detect().isEmpty ? .ready : .bringIn }
            case .bringIn:
                ImportView { step = .ready }.padding(-18) // it has edges of its own
            case .ready:
                title("Ready", "A few things worth knowing.")
                VStack(alignment: .leading, spacing: 14) {
                    row(Shortcuts.shared[.newTab], "Search, open an address, switch tabs", "One field for everything. Press Tab in it for the list of all actions.")
                    row(Shortcuts.shared[.toggleSidebar], "Hide the sidebar", "Move the pointer to the window's edge to see it for a moment.")
                    row("⇧", "Click a link with Shift held", "The page opens in a card over this one.")
                    HStack(spacing: 12) {
                        row("AI", "Agents work in tabs of their own", "Claude Code, Codex and others. You decide who gets in; none of them can pay.")
                        Button("Set Up…") { dismiss(); browser.openSettings(.agents) }
                    }
                }
                HStack {
                    if isDefault { Label("Your default browser", systemImage: "checkmark").foregroundStyle(.secondary) } else {
                        Button("Set as Default Browser…") {
                            Task {
                                try? await NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpenURLsWithScheme: "http")
                                isDefault = GeneralSettings.checkDefault()
                            }
                        }
                    }
                    Spacer()
                    Button("Start Browsing") { dismiss() }.keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(24)
        .frame(width: 480)
        .onExitCommand { dismiss() }
        .onAppear { UserDefaults.standard.set(true, forKey: ImportView.offeredKey) }
    }

    private func title(_ name: LocalizedStringKey, _ about: LocalizedStringKey) -> some View {
        VStack(spacing: 6) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64).accessibilityHidden(true)
            Text(name).font(.title2.weight(.semibold))
            Text(about).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func button(_ name: LocalizedStringKey, _ action: @escaping () -> Void) -> some View {
        HStack { Spacer(); Button(name, action: action).keyboardShortcut(.defaultAction) }
    }

    private func row(_ key: String, _ name: LocalizedStringKey, _ about: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 12) {
            KeyCap(key.isEmpty ? "–" : key).frame(width: 40, alignment: .trailing)
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                Text(about).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }
}
