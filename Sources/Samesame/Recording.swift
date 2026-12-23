import SwiftUI
import WebKit

// What a page records, shown on its tab while it does. A click holds the microphone back, as a call's own button does (the camera,
// when there is only that); the page keeps the line, and another click gives it back.
extension Tab {
    func watchRecording(_ webView: WKWebView) -> [NSKeyValueObservation] {
        [webView.observe(\.microphoneCaptureState) { [weak self] v, _ in MainActor.assumeIsolated { self?.microphone = v.microphoneCaptureState } },
         webView.observe(\.cameraCaptureState) { [weak self] v, _ in MainActor.assumeIsolated { self?.camera = v.cameraCaptureState } }]
    }

    var isRecording: Bool { microphone != .none || camera != .none }

    /// "Microphone on, Camera off", for VoiceOver.
    var recordingNow: String? {
        let parts = [microphone == .none ? nil : microphone == .active ? L("Microphone on") : L("Microphone off"), camera == .none ? nil : camera == .active ? L("Camera on") : L("Camera off")].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    /// What a click on the mark does.
    var recordingAction: String {
        microphone != .none ? (microphone == .active ? L("Turn Off Microphone") : L("Turn On Microphone")) : camera == .active ? L("Turn Off Camera") : L("Turn On Camera")
    }

    func toggleRecording() {
        guard isLoaded else { return }
        if microphone != .none { webView.setMicrophoneCaptureState(microphone == .active ? .muted : .active) }
        else if camera != .none { webView.setCameraCaptureState(camera == .active ? .muted : .active) }
    }

    /// "Mute Site". A private tab's choice is forgotten with the last of them.
    var isSiteMuted: Bool {
        _ = browser?.siteVersion // it lives in UserDefaults
        return (isPrivate ? Browser.boostHost(url).flatMap { SiteControls.mutedInPrivate[$0] } : nil) ?? SiteControls.has(.muted, url)
    }
}

extension Browser {
    /// Every page of the site, now and next time, until switched back.
    func toggleSiteMute(_ tab: Tab) {
        guard !tab.isInternal, let host = Self.boostHost(tab.url) else { return }
        if tab.isPrivate { SiteControls.mutedInPrivate[host] = !tab.isSiteMuted } else { SiteControls.toggle(.muted, tab.url) }
        siteVersion += 1
        for t in tabs + store.windows.compactMap(\.peek) + Little.all.map(\.tab) { t.applyMute() }
        show(tab.isSiteMuted ? L("\(host) is muted") : L("\(host) is no longer muted"))
    }
}

/// Red while anything is recorded, crossed out while the microphone is held back.
struct RecordingMark: View {
    let tab: Tab
    var size: CGFloat = 14

    var body: some View {
        if tab.isRecording {
            let voice = tab.microphone != .none, on = (voice ? tab.microphone : tab.camera) == .active
            Button { tab.toggleRecording() } label: { Icon((voice ? "microphone" : "video-camera") + (on ? "-fill" : "-slash-fill"), size: size).contentShape(.rect) }
                .buttonStyle(.plain)
                .foregroundStyle(tab.microphone == .active || tab.camera == .active ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                .tip(tab.recordingAction)
        }
    }
}
