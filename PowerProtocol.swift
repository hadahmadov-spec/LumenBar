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

    /// True when a monitor is connected to a port. Unlike CoreGraphics, the hardware
    /// registry also answers a root service. Every port is listed there, but only one
    /// with a monitor has display attributes.
    static var monitorConnected: Bool {
        var ports: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOMobileFramebuffer"),
                                           &ports) == KERN_SUCCESS else { return false }
        defer { IOObjectRelease(ports) }
        while case let port = IOIteratorNext(ports), port != 0 {
            defer { IOObjectRelease(port) }
            func value(_ key: String) -> CFTypeRef? {
                IORegistryEntryCreateCFProperty(port, key as CFString, nil, 0)?.takeRetainedValue()
            }
            if value("external") as? Bool == true && value("DisplayAttributes") != nil { return true }
        }
        return false
    }

    /// True when nobody can see or use this Mac, so it should not stay awake.
    /// Do not use AppleClamshellCausesSleep: macOS updates it only on some events and
    /// can leave it at Yes while a monitor is in use.
    static var closedLidShouldSleep: Bool { lidClosed && !monitorConnected }

    static var lowBattery: Bool {
        IOPSGetBatteryWarningLevel().rawValue >= kIOPSLowBatteryWarningEarly.rawValue
    }
}
