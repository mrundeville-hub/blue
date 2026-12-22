import IOKit.ps
import IOKit.pwr_mgt
import ServiceManagement
import SwiftUI

/// Settings → General → Keep Mac Awake: no idle sleep while plugged in, so agents and downloads finish.
@MainActor
enum MacAwake {
    static let key = "keepMacAwake"
    private static var assertion: IOPMAssertionID = 0
    private static var source: CFRunLoopSource?

    static func update() {
        let on = UserDefaults.standard.bool(forKey: key)
        if on, source == nil, let s = IOPSNotificationCreateRunLoopSource({ _ in MainActor.assumeIsolated { MacAwake.update() } }, nil)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), s, .defaultMode)
            source = s
        } else if !on, let s = source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), s, .defaultMode)
            source = nil
        }
        let wanted = on && !EnergySaver.onBattery
        if wanted, assertion == 0 {
            IOPMAssertionCreateWithName(kIOPMAssertPreventUserIdleSystemSleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "Blue: Keep Mac Awake" as CFString, &assertion)
        } else if !wanted, assertion != 0 {
            IOPMAssertionRelease(assertion)
            assertion = 0
        }
    }
}

/// Settings → General → Open at Login. macOS keeps the answer (System Settings → Login Items), so it's asked each time.
enum LoginItem {
    static var on: Bool { SMAppService.mainApp.status == .enabled }

    /// What went wrong, if anything.
    static func set(_ on: Bool) -> String? {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            return SMAppService.mainApp.status == .requiresApproval ? L("Allow Blue in System Settings → General → Login Items.") : nil
        } catch { return error.localizedDescription }
    }
}
