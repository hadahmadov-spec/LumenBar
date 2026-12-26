import Foundation
import IOKit.ps

// Serialized on the helper's main queue. A marker survives a crash or reboot.
final class SleepLease {
    let marker: String
    let read: () -> Bool?
    let change: (Bool) -> Bool
    var owner: UUID?
    var expiry = ContinuousClock.now

    init(marker: String, read: @escaping () -> Bool?, change: @escaping (Bool) -> Bool) {
        self.marker = marker
        self.read = read
        self.change = change
    }

    var marked: Bool { FileManager.default.fileExists(atPath: marker) }

    func renew(_ id: UUID) -> Bool {
        if let owner {
            guard owner == id, read() == true else { return false }
        } else {
            guard !marked, read() == false else { return false }
            let fd = open(marker, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW, 0o600)
            guard fd >= 0 else { return false }
            close(fd)
            guard change(true) else { _ = restore(); return false }
            owner = id
        }
        expiry = .now + .seconds(20)
        return true
    }

    func end(_ id: UUID) -> Bool {
        guard owner == id else { return owner == nil && !marked }
        owner = nil
        return restore()
    }

    func restore() -> Bool {
        guard marked else { return true }
        guard change(false) else { return false }
        return unlink(marker) == 0
    }

    func check() {
        if let owner, ContinuousClock.now >= expiry { _ = end(owner) }
        else if owner == nil && marked { _ = restore() }
    }
}

final class PowerEndpoint: NSObject, PowerProtocol {
    let id = UUID()
    let lease: SleepLease
    private var ended = false
    init(_ lease: SleepLease) { self.lease = lease }

    func renew(withReply reply: @escaping (Bool) -> Void) {
        DispatchQueue.main.async {
            let low = IOPSGetBatteryWarningLevel().rawValue >= kIOPSLowBatteryWarningEarly.rawValue
            reply(!self.ended && !low && self.lease.renew(self.id))
        }
    }

    func end(withReply reply: @escaping (Bool) -> Void) {
        DispatchQueue.main.async {
            self.ended = true
            reply(self.lease.end(self.id))
        }
    }
}

final class PowerListener: NSObject, NSXPCListenerDelegate {
    let lease: SleepLease
    let uid: uid_t
    let requirement: String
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

#if !TESTING
@main struct Helper {
    static func setDisabled(_ disabled: Bool) -> Bool {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        task.arguments = ["-a", "disablesleep", disabled ? "1" : "0"]
        do { try task.run() } catch { return false }
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { return false }
        for _ in 0..<30 {
            if PowerState.disabled == disabled { return true }
            usleep(100000)
        }
        return false
    }

    static func main() {
        let args = CommandLine.arguments
        guard geteuid() == 0, args.count == 3, let uid = uid_t(args[1]), uid > 0,
              args[2].count == 40, args[2].allSatisfy({ $0.isHexDigit }) else { exit(64) }
        let lease = SleepLease(marker: "/private/var/db/" + powerService + ".active",
                               read: { PowerState.disabled }, change: setDisabled)
        lease.check()
        let service = NSXPCListener(machServiceName: powerService)
        let delegate = PowerListener(lease, uid: uid, hash: args[2])
        service.delegate = delegate
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 5, repeating: 5)
        timer.setEventHandler { lease.check() }
        timer.resume()
        signal(SIGTERM, SIG_IGN)
        let signalSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        signalSource.setEventHandler {
            if let owner = lease.owner { _ = lease.end(owner) }
            exit(0)
        }
        signalSource.resume()
        service.resume()
        withExtendedLifetime((delegate, service, timer, signalSource)) { dispatchMain() }
    }
}
#endif
