import Foundation
import IOKit.pwr_mgt

/// Keeps the display on, and for a session also the Mac awake, until it is released.
final class AwakeAssertion {
    private var ids = [IOPMAssertionID]()

    static func session() -> AwakeAssertion? {
        AwakeAssertion("LumenBar session", [kIOPMAssertionTypePreventUserIdleDisplaySleep,
                                            kIOPMAssertionTypePreventUserIdleSystemSleep])
    }

    /// macOS locks an idle Mac when the display turns off or the screen saver starts.
    /// A display that is kept on holds back both.
    static func screenLock() -> AwakeAssertion? {
        AwakeAssertion("LumenBar prevents screen lock", [kIOPMAssertionTypePreventUserIdleDisplaySleep])
    }

    private init?(_ name: String, _ types: [String]) {
        for type in types {
            var id: IOPMAssertionID = 0
            guard IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                              name as CFString, &id) == kIOReturnSuccess else { return nil }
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
             holdAwake: { AwakeAssertion.session() },
             makeLock: { LidSession() },
             makeDesktop: { AgentDesktop() })
    }
}
