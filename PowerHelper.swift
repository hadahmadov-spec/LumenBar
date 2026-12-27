import Foundation
import os

#if TESTING
// Tests use fake sleep settings. Their messages must not look like real events.
private let log = Logger(OSLog.disabled)
#else
private let log = Logger(subsystem: logSubsystem, category: "helper")
#endif

/// Everything the lease needs from the Mac. Tests replace it.
@MainActor struct PowerControl {
    var sleepDisabled: () -> Bool?
    var setSleepDisabled: (Bool) -> Bool
    var lowBattery: () -> Bool
    var closedLidShouldSleep: () -> Bool
    var sleepNow: () -> Bool
    var now: () -> ContinuousClock.Instant
}

/// Lets one client at a time turn system sleep off, and always turns it back on.
/// The marker file outlives a crash or reboot, so the next start can clean up.
@MainActor final class SleepLease {
    private static let lifetime = Duration.seconds(20)
    /// macOS needs a moment to notice that the virtual display is gone.
    private static let settling = Duration.seconds(15)

    private let marker: String
    private let power: PowerControl
    private(set) var owner: UUID?
    private var expiry: ContinuousClock.Instant
    private var sessionEnded = false
    private var sleepBy: ContinuousClock.Instant?

    init(marker: String, power: PowerControl) {
        self.marker = marker
        self.power = power
        expiry = power.now()
    }

    var marked: Bool { FileManager.default.fileExists(atPath: marker) }

    func renew(_ id: UUID) -> Bool {
        guard !power.lowBattery() else { return false }
        if let owner {
            guard owner == id, power.sleepDisabled() == true else { return false }
        } else {
            guard acquire() else { return false }
            owner = id
            sleepBy = nil
        }
        expiry = power.now() + Self.lifetime
        return true
    }

    private func acquire() -> Bool {
        guard !marked, power.sleepDisabled() == false else { return false }
        let fd = open(marker, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { return false }
        close(fd)
        guard power.setSleepDisabled(true) else {
            _ = restore()
            return false
        }
        log.notice("System sleep off")
        return true
    }

    func end(_ id: UUID) -> Bool {
        guard owner == id else { return owner == nil && !marked }
        owner = nil
        sessionEnded = true
        return restore()
    }

    private func restore() -> Bool {
        guard marked else { return true }
        guard power.setSleepDisabled(false), unlink(marker) == 0 else {
            log.error("Could not turn system sleep back on, will retry")
            return false
        }
        log.notice("System sleep back on")
        if sessionEnded {
            sessionEnded = false
            sleepBy = power.now() + Self.settling
        }
        return true
    }

    /// Runs every few seconds.
    func check() {
        if let owner {
            guard power.now() >= expiry else { return }
            log.error("The app stopped responding")
            _ = end(owner)
        } else if marked {
            _ = restore()
        } else {
            sleepIfLidStayedClosed()
        }
    }

    /// macOS acts on a lid only when it moves, and ignores it while sleep is off.
    /// Look at it once after a session, so a closed Mac without a monitor does not stay awake.
    private func sleepIfLidStayedClosed() {
        guard let sleepBy else { return }
        let overdue = sleepBy.duration(to: power.now())
        // Much later means that the Mac slept in between. Do not send it back to sleep.
        if overdue < Self.settling && power.closedLidShouldSleep() {
            log.notice("Lid is closed with no monitor, going to sleep")
            if power.sleepNow() {
                self.sleepBy = nil
                return
            }
            log.error("macOS refused to sleep")
        }
        // Checked after the lid, so there is always a last look when the wait is over.
        if overdue >= .zero { self.sleepBy = nil }
    }
}

/// One per connection, so a session cannot outlive the app that started it.
final class PowerEndpoint: NSObject, PowerProtocol, Sendable {
    private let id = UUID()
    private let lease: SleepLease
    @MainActor private var ended = false

    init(_ lease: SleepLease) { self.lease = lease }

    func renew(withReply reply: @escaping @Sendable (Bool) -> Void) {
        DispatchQueue.main.async { reply(!self.ended && self.lease.renew(self.id)) }
    }

    func end(withReply reply: @escaping @Sendable (Bool) -> Void) {
        DispatchQueue.main.async {
            self.ended = true
            reply(self.lease.end(self.id))
        }
    }
}

/// Accepts only the installing user running the exact app build it was installed with.
final class PowerListener: NSObject, NSXPCListenerDelegate, Sendable {
    private let lease: SleepLease
    private let uid: uid_t
    private let requirement: String

    init(_ lease: SleepLease, uid: uid_t, hash: String) {
        self.lease = lease
        self.uid = uid
        requirement = "cdhash H\"\(hash)\""
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection client: NSXPCConnection) -> Bool {
        guard client.effectiveUserIdentifier == uid else { return false }
        client.setCodeSigningRequirement(requirement)
        let endpoint = PowerEndpoint(lease)
        client.exportedInterface = NSXPCInterface(with: PowerProtocol.self)
        client.exportedObject = endpoint
        client.invalidationHandler = { endpoint.end { _ in } }
        client.interruptionHandler = { endpoint.end { _ in } }
        client.resume()
        return true
    }
}

/// Runs a command and waits for it, but never long enough to stall the lease checks.
func runCommand(_ path: String, _ arguments: [String], timeout: Double) -> Bool {
    let finished = DispatchSemaphore(value: 0)
    let task = Process()
    task.executableURL = URL(fileURLWithPath: path)
    task.arguments = arguments
    task.terminationHandler = { _ in finished.signal() }
    do { try task.run() } catch { return false }
    guard finished.wait(timeout: .now() + timeout) == .success else {
        log.error("\(path, privacy: .public) did not finish")
        kill(task.processIdentifier, SIGKILL)
        return false
    }
    return task.terminationStatus == 0
}

#if !TESTING
@main struct Helper {
    private static func pmset(_ arguments: String...) -> Bool {
        runCommand("/usr/bin/pmset", arguments, timeout: 5)
    }

    private static func setSleepDisabled(_ disabled: Bool) -> Bool {
        guard pmset("-a", "disablesleep", disabled ? "1" : "0") else { return false }
        for _ in 0..<30 {
            if PowerState.sleepDisabled == disabled { return true }
            usleep(100_000)
        }
        return false
    }

    @MainActor static func main() {
        let arguments = CommandLine.arguments
        guard geteuid() == 0, arguments.count == 3, let uid = uid_t(arguments[1]), uid > 0,
              arguments[2].count == 40, arguments[2].allSatisfy(\.isHexDigit) else { exit(64) }

        let lease = SleepLease(marker: "/private/var/db/\(powerService).active", power: PowerControl(
            sleepDisabled: { PowerState.sleepDisabled },
            setSleepDisabled: setSleepDisabled,
            lowBattery: { PowerState.lowBattery },
            closedLidShouldSleep: { PowerState.closedLidShouldSleep },
            sleepNow: { pmset("sleepnow") },
            now: { .now }))
        lease.check()

        let service = NSXPCListener(machServiceName: powerService)
        let delegate = PowerListener(lease, uid: uid, hash: arguments[2])
        service.delegate = delegate

        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 5, repeating: 5, leeway: .seconds(1))
        timer.setEventHandler { lease.check() }
        timer.resume()

        signal(SIGTERM, SIG_IGN)
        let termination = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        termination.setEventHandler {
            if let owner = lease.owner { _ = lease.end(owner) }
            exit(0)
        }
        termination.resume()

        service.resume()
        withExtendedLifetime((delegate, service, timer, termination)) { dispatchMain() }
    }
}
#endif
