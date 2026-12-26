import Foundation
import IOKit
import IOKit.ps

// Shared by the app and the root helper.

let powerService = "local.ahmadov.LumenBar.power"
let logSubsystem = "local.ahmadov.LumenBar"

@objc(LumenPower) protocol PowerProtocol {
    func renew(withReply reply: @escaping @Sendable (Bool) -> Void)
    func end(withReply reply: @escaping @Sendable (Bool) -> Void)
}

/// Read-only view of the power state that macOS publishes.
enum PowerState {
    private static func property(_ key: String) -> Bool? {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return nil }
        defer { IOObjectRelease(root) }
        return IORegistryEntryCreateCFProperty(root, key as CFString, nil, 0)?
            .takeRetainedValue() as? Bool
    }

    /// `pmset disablesleep`. Nil when macOS does not report it.
    static var sleepDisabled: Bool? { property("SleepDisabled") }
    static var lidClosed: Bool { property("AppleClamshellState") == true }

    /// True when the lid is closed and macOS itself would sleep because of it.
    /// macOS already accounts for an external display here.
    static var closedLidShouldSleep: Bool {
        lidClosed && property("AppleClamshellCausesSleep") == true
    }

    static var lowBattery: Bool {
        IOPSGetBatteryWarningLevel().rawValue >= kIOPSLowBatteryWarningEarly.rawValue
    }
}
