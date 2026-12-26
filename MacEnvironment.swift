import Foundation
import IOKit.pwr_mgt

/// Keeps the display and the Mac awake until it is released.
final class AwakeAssertion {
    private var ids = [IOPMAssertionID]()

    init?() {
        for type in [kIOPMAssertionTypePreventUserIdleDisplaySleep, kIOPMAssertionTypePreventUserIdleSystemSleep] {
            var id: IOPMAssertionID = 0
            guard IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                              "LumenBar session" as CFString, &id) == kIOReturnSuccess else { return nil }
            ids.append(id)
        }
    }

    deinit { ids.forEach { IOPMAssertionRelease($0) } }
}

extension AgentDesktop: HeadlessDesktop {}

extension Session.Environment {
    /// The real Mac.
    @MainActor static var live: Self {
        Self(now: { .now },
             sleepDisabled: { PowerState.sleepDisabled },
             lidClosed: { PowerState.lidClosed },
             lowBattery: { PowerState.lowBattery },
             holdAwake: { AwakeAssertion() },
             makeLock: { LidSession() },
             makeDesktop: { AgentDesktop() })
    }
}
