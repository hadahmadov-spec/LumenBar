import CoreGraphics
import Foundation

// Run with a monitor attached. Exercise both lid states for longer than
// the headless delay. A session must never add a display or change scaling.
@main struct DisplayTests {
    static func snapshot() -> [String] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 32)
        var count: UInt32 = 0
        precondition(CGGetOnlineDisplayList(32, &ids, &count) == .success && count > 0)
        return ids.prefix(Int(count)).map { id in
            let mode = CGDisplayCopyDisplayMode(id)!
            return "\(id) \(mode.width)x\(mode.height) \(mode.pixelWidth)x\(mode.pixelHeight) \(mode.refreshRate)Hz mirror=\(CGDisplayIsInMirrorSet(id))"
        }.sorted()
    }

    /// On 2026-12-27 the end of a session put a Mac to sleep that was in use on a monitor.
    static func monitorTest() {
        var ids = [CGDirectDisplayID](repeating: 0, count: 32)
        var count: UInt32 = 0
        precondition(CGGetOnlineDisplayList(32, &ids, &count) == .success)
        let monitor = ids.prefix(Int(count)).contains { CGDisplayIsBuiltin($0) == 0 }
        print("Monitor: \(monitor), lid closed: \(PowerState.lidClosed)")
        // The helper reads the hardware registry. A macOS update may change it.
        precondition(PowerState.monitorConnected == monitor, "the helper must see the same monitor as the app")
        precondition(!monitor || !PowerState.closedLidShouldSleep, "a closed Mac with a monitor must stay awake")
    }

    static func main() {
        monitorTest()
        let baseline = snapshot()
        print("Before:", baseline)
        let session = AgentDesktop()
        for closed in [false, true, true, true, true, false] {
            precondition(session.update(closed: closed))
            RunLoop.current.run(until: Date().addingTimeInterval(0.8))
            precondition(snapshot() == baseline)
        }
        print("PASS:", snapshot())
    }
}
