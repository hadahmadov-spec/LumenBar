import Foundation
import IOKit

let powerService = "local.ahmadov.LumenBar.power"

@objc(LumenPower) protocol PowerProtocol {
    func renew(withReply reply: @escaping (Bool) -> Void)
    func end(withReply reply: @escaping (Bool) -> Void)
}

enum PowerState {
    static func property(_ key: String) -> Bool? {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return nil }
        defer { IOObjectRelease(root) }
        return IORegistryEntryCreateCFProperty(root, key as CFString, nil, 0)?
            .takeRetainedValue() as? Bool
    }
    static var disabled: Bool? { property("SleepDisabled") }
}
