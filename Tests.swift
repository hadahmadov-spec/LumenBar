import Foundation
import Security

// Run with ./test.sh. Nothing here changes the Mac's real sleep settings.

@MainActor var failures = 0

@MainActor func expect(_ passed: Bool, _ name: String) {
    print(passed ? "  ok    \(name)" : "  FAIL  \(name)")
    if !passed { failures += 1 }
}

/// Waits for asynchronous XPC callbacks without a fixed delay.
@MainActor func eventually(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<100 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(50))
    }
    return condition()
}

/// Stands in for pmset and the lid sensor.
@MainActor final class FakePower {
    var disabled: Bool? = false
    var failRestore = false
    var lowBattery = false
    var closedLidShouldSleep = false
    var clock = ContinuousClock.now
    private(set) var writes = [Bool]()
    private(set) var sleeps = 0
    var sleepFails = false
    let marker = (ProcessInfo.processInfo.environment["TMPDIR"] ?? "/tmp") + "/lumenbar-\(UUID().uuidString)"

    func lease() -> SleepLease {
        SleepLease(marker: marker, power: PowerControl(
            sleepDisabled: { self.disabled },
            setSleepDisabled: { target in
                self.writes.append(target)
                if !target && self.failRestore { return false }
                self.disabled = target
                return true
            },
            lowBattery: { self.lowBattery },
            closedLidShouldSleep: { self.closedLidShouldSleep },
            sleepNow: { self.sleeps += 1; return !self.sleepFails },
            now: { self.clock }))
    }
}

@MainActor func leaseTests() {
    print("Helper lease")
    let a = UUID(), b = UUID()

    var power = FakePower()
    var lease = power.lease()
    power.disabled = true
    expect(!lease.renew(a) && power.writes.isEmpty, "leaves an existing sleep setting alone")
    power.disabled = false
    power.lowBattery = true
    expect(!lease.renew(a) && power.writes.isEmpty, "refuses to start on low battery")
    power.lowBattery = false
    expect(lease.renew(a) && lease.renew(a) && power.writes == [true], "disables sleep once per session")
    expect(!lease.renew(b) && !lease.end(b) && power.disabled == true, "refuses a second owner")
    expect(lease.end(a) && power.disabled == false && !lease.marked, "restores sleep at the end")

    _ = lease.renew(a)
    power.clock += .seconds(21)
    lease.check()
    expect(power.disabled == false && !lease.marked, "restores sleep when the app goes silent")

    _ = lease.renew(a)
    power.failRestore = true
    expect(!lease.end(a) && lease.marked && !lease.renew(b), "keeps the marker if restoring fails")
    power.failRestore = false
    lease.check()
    expect(power.disabled == false && !lease.marked, "retries a failed restore")

    print("Sleep after a closed-lid session")
    power = FakePower()
    lease = power.lease()
    power.closedLidShouldSleep = true
    _ = lease.renew(a)
    lease.check()
    expect(power.sleeps == 0, "never sleeps during a session")
    _ = lease.end(a)
    lease.check()
    lease.check()
    expect(power.sleeps == 1 && power.writes.last == false, "sleeps once after sleep is restored")

    power = FakePower()
    lease = power.lease()
    _ = lease.renew(a)
    _ = lease.end(a)
    lease.check()
    expect(power.sleeps == 0, "stays awake with the lid open or a monitor")
    power.clock += .seconds(5)
    power.closedLidShouldSleep = true
    lease.check()
    expect(power.sleeps == 1, "sleeps once the virtual display is gone")

    power = FakePower()
    lease = power.lease()
    _ = lease.renew(a)
    _ = lease.end(a)
    power.clock += .seconds(16)
    lease.check()
    power.closedLidShouldSleep = true
    lease.check()
    expect(power.sleeps == 0, "leaves later lid changes to macOS")

    power = FakePower()
    lease = power.lease()
    _ = lease.renew(a)
    _ = lease.end(a)
    for _ in 0..<2 { power.clock += .seconds(5); lease.check() }
    power.closedLidShouldSleep = true
    power.clock += .seconds(6)
    lease.check()
    expect(power.sleeps == 1, "looks once more when the wait is over")

    power = FakePower()
    lease = power.lease()
    _ = lease.renew(a)
    _ = lease.end(a)
    power.clock += .seconds(3600)
    power.closedLidShouldSleep = true
    lease.check()
    expect(power.sleeps == 0, "does not interrupt a Mac that slept and woke")

    power = FakePower()
    lease = power.lease()
    power.closedLidShouldSleep = true
    power.sleepFails = true
    _ = lease.renew(a)
    _ = lease.end(a)
    lease.check()
    power.sleepFails = false
    lease.check()
    lease.check()
    expect(power.sleeps == 2, "tries again if macOS refuses to sleep")

    power = FakePower()
    lease = power.lease()
    _ = lease.renew(a)
    _ = lease.end(a)
    _ = lease.renew(b)
    power.closedLidShouldSleep = true
    lease.check()
    expect(power.sleeps == 0, "a new session cancels the pending sleep")

    power = FakePower()
    lease = power.lease()
    power.closedLidShouldSleep = true
    _ = lease.renew(a)
    power.failRestore = true
    _ = lease.end(a)
    lease.check()
    expect(power.sleeps == 0, "does not sleep before sleep is restored")
    power.failRestore = false
    lease.check()
    lease.check()
    expect(power.sleeps == 1, "sleeps after a delayed restore")

    power = FakePower()
    _ = power.lease().renew(a)
    power.closedLidShouldSleep = true
    let restarted = power.lease()
    restarted.check()
    restarted.check()
    expect(power.disabled == false && !restarted.marked, "recovers after a crash or reboot")
    expect(power.sleeps == 0, "recovery does not put the Mac to sleep")
}

@MainActor func commandTests() {
    print("System commands")
    expect(runCommand("/usr/bin/true", [], timeout: 5), "reports success")
    expect(!runCommand("/usr/bin/false", [], timeout: 5), "reports failure")
    let start = ContinuousClock.now
    let finished = runCommand("/bin/sleep", ["5"], timeout: 0.2)
    expect(!finished && start.duration(to: .now) < .seconds(2), "gives up on a stuck command")
}

/// The real helper listener on an in-process XPC endpoint.
@MainActor final class FakeHelper {
    let power = FakePower()
    let lease: SleepLease
    private let service = NSXPCListener.anonymous()
    private let delegate: PowerListener

    init(hash: String) {
        lease = power.lease()
        delegate = PowerListener(lease, uid: getuid(), hash: hash)
        service.delegate = delegate
        service.resume()
    }

    func connection() -> NSXPCConnection { NSXPCConnection(listenerEndpoint: service.endpoint) }

    /// Hash of this test program, as the installer reads it from the app.
    static func ownHash() -> String {
        var code: SecCode?, file: SecStaticCode?, info: CFDictionary?
        SecCodeCopySelf([], &code)
        SecCodeCopyStaticCode(code!, [], &file)
        SecCodeCopySigningInformation(file!, [], &info)
        let hash = (info as! [CFString: Any])[kSecCodeInfoUnique] as! Data
        return hash.map { String(format: "%02x", $0) }.joined()
    }
}

@MainActor func linkTests() async {
    print("App and helper connection")
    let helper = FakeHelper(hash: FakeHelper.ownHash())
    var session = LidSession(connection: helper.connection())
    session.start()
    expect(await eventually { session.acknowledged } && helper.power.disabled == true, "the app turns sleep off")
    let second = LidSession(connection: helper.connection())
    second.start()
    expect(await eventually { !second.running } && !second.acknowledged, "a second session is refused")
    expect(session.running && helper.power.disabled == true, "the first session survives the refusal")
    session.stop()
    expect(await eventually { !session.running } && helper.power.disabled == false, "stopping turns sleep back on")

    let lost = helper.connection()
    session = LidSession(connection: lost)
    session.start()
    _ = await eventually { session.acknowledged }
    lost.invalidate()
    expect(await eventually { helper.power.disabled == false }, "a crashed app gives sleep back")
    expect(await eventually { !session.running }, "the app notices the lost connection")

    let stranger = FakeHelper(hash: String(repeating: "0", count: 40))
    session = LidSession(connection: stranger.connection())
    session.start()
    expect(await eventually { !session.running } && stranger.power.writes.isEmpty, "another build is rejected")

    // This stopped the app on 2026-12-26 while the helper was not installed.
    session = LidSession(connection: NSXPCConnection(machServiceName: powerService + ".missing", options: .privileged))
    session.start()
    expect(await eventually { !session.running } && !session.acknowledged, "a missing helper does not crash the app")
}

@MainActor final class FakeLock: SleepLock {
    unowned let mac: FakeMac
    var running = false
    var acknowledged = false
    init(_ mac: FakeMac) { self.mac = mac }

    func start() { running = true }
    func poll() {}
    func stop() { mac.trace.append("lock released") }

    func confirm() { acknowledged = true; mac.sleepDisabled = true }
    func finish() { running = false }
}

@MainActor final class FakeDesktop: HeadlessDesktop {
    unowned let mac: FakeMac
    init(_ mac: FakeMac) { self.mac = mac }
    func update(closed: Bool) -> Bool { !closed || mac.virtualDisplayWorks }
    isolated deinit { mac.trace.append("display released") }
}

final class FakeAssertion {}

/// A Mac whose clock, lid, battery and helper the tests control.
@MainActor final class FakeMac {
    var clock = ContinuousClock.now
    var sleepDisabled: Bool? = false
    var lidClosed = false
    var lowBattery = false
    var allowsAssertion = true
    var virtualDisplayWorks = true
    var trace = [String]()
    var events = [Session.Event]()
    private(set) var locks = [FakeLock]()
    private(set) weak var assertion: FakeAssertion?
    private(set) var assertionsMade = 0

    lazy var session: Session = {
        let session = Session(Session.Environment(
            now: { self.clock },
            sleepDisabled: { self.sleepDisabled },
            lidClosed: { self.lidClosed },
            lowBattery: { self.lowBattery },
            holdAwake: {
                guard self.allowsAssertion else { return nil }
                let assertion = FakeAssertion()
                self.assertion = assertion
                self.assertionsMade += 1
                return assertion
            },
            makeLock: { self.locks.append(FakeLock(self)); return self.locks.last! },
            makeDesktop: { FakeDesktop(self) }))
        session.onEvent = { self.events.append($0) }
        return session
    }()

    var lock: FakeLock { locks.last! }
    var stillAwake: Bool { assertion != nil }

    func pass(_ seconds: Int) {
        for _ in 0..<seconds { clock += .seconds(1); session.tick() }
    }

    /// Starts a session that the helper has confirmed.
    func startConfirmed(minutes: Int? = nil) {
        session.start(minutes: minutes)
        lock.confirm()
        session.tick()
    }

    func helperRestoresSleep() { sleepDisabled = false; lock.finish(); session.tick() }
}

@MainActor func sessionTests() {
    print("Every session is for a closed lid")
    var mac = FakeMac()
    for minutes in [nil, 15, 45] {
        mac = FakeMac()
        mac.session.start(minutes: minutes)
        let started = mac.locks.count == 1 && mac.lock.running && mac.stillAwake
        mac.lock.confirm()
        mac.pass(1)
        expect(started && mac.session.lidReady, "turns sleep off for \(minutes.map { "\($0) minutes" } ?? "unlimited time")")
    }

    mac = FakeMac()
    mac.allowsAssertion = false
    mac.session.start(minutes: nil)
    expect(!mac.session.active && mac.session.lastEnd?.reason == .assertionFailed, "reports a refusal by macOS")
    expect(mac.locks.isEmpty, "leaves sleep on after a refusal")

    print("Session")
    mac = FakeMac()
    mac.session.start(minutes: nil)
    mac.pass(3)
    expect(!mac.session.lidReady, "is not ready before the helper confirms")
    mac.lock.confirm()
    mac.pass(1)
    expect(mac.session.lidReady, "is ready once sleep is off")

    mac.lidClosed = true
    mac.virtualDisplayWorks = false
    mac.pass(600)
    expect(mac.session.active && mac.sleepDisabled == true, "survives without a virtual display")
    mac.session.end()
    expect(mac.trace == ["display released", "lock released"], "drops the display before sleep returns")
    expect(mac.session.restoringSleep, "shows that sleep is being restored")
    mac.helperRestoresSleep()
    expect(!mac.session.restoringSleep && !mac.session.needsTicks, "finishes once sleep is back")

    mac = FakeMac()
    mac.startConfirmed(minutes: 1)
    mac.pass(59)
    expect(mac.session.active, "runs until its deadline")
    mac.pass(1)
    expect(mac.session.lastEnd?.reason == .finished && mac.trace.last == "lock released", "ends at its deadline")

    mac = FakeMac()
    mac.startConfirmed()
    mac.lowBattery = true
    mac.pass(1)
    expect(mac.session.lastEnd?.reason == .lowBattery && mac.trace.last == "lock released", "ends on low battery")

    mac = FakeMac()
    mac.sleepDisabled = true
    mac.session.start(minutes: nil)
    expect(mac.locks.isEmpty && mac.session.lastEnd?.reason == .sleepAlreadyOff, "does not take over existing settings")

    mac = FakeMac()
    mac.session.start(minutes: nil)
    mac.lock.finish()
    mac.pass(1)
    expect(mac.session.lastEnd?.reason == .helperUnavailable && !mac.stillAwake, "says when the helper is missing")

    mac = FakeMac()
    mac.startConfirmed()
    mac.lock.finish()
    mac.pass(1)
    expect(mac.session.lastEnd?.reason == .helperLost, "says when the helper is lost")

    mac = FakeMac()
    mac.startConfirmed()
    mac.sleepDisabled = false
    mac.pass(1)
    expect(mac.session.lastEnd?.reason == .sleepLockLost, "notices when sleep was turned back on")

    mac = FakeMac()
    mac.startConfirmed()
    mac.sleepDisabled = nil
    mac.pass(5)
    expect(mac.session.active, "does not guess when macOS reports nothing")

    print("Changes and cleanup")
    mac = FakeMac()
    mac.startConfirmed()
    mac.session.start(minutes: 1)
    expect(mac.locks.count == 1 && mac.assertionsMade == 1 && mac.session.lidReady, "changes its duration in place")
    mac.pass(60)
    expect(mac.session.lastEnd?.reason == .finished, "ends at the new deadline")
    expect(!mac.session.canStart, "waits for sleep before the next session")
    mac.session.start(minutes: nil)
    expect(mac.locks.count == 1 && !mac.session.active, "ignores a start while waiting")
    mac.helperRestoresSleep()
    mac.session.start(minutes: nil)
    expect(mac.locks.count == 2 && mac.session.active, "starts again afterwards")

    mac = FakeMac()
    mac.startConfirmed()
    mac.lock.finish()
    mac.pass(20)
    mac.sleepDisabled = false
    mac.pass(20)
    expect(!mac.session.sleepStuck, "gives the helper time to restore sleep")

    mac = FakeMac()
    mac.startConfirmed()
    mac.lock.finish()
    mac.pass(40)
    expect(mac.session.sleepStuck && mac.events.last == .sleepStuck, "warns if sleep stays off")
    expect(!mac.session.needsTicks, "warns only once")
    mac.session.start(minutes: nil)
    expect(!mac.session.active && mac.session.statusText.hasPrefix("Sleep is still off"), "a refused start does not hide the warning")
    mac.sleepDisabled = false
    mac.session.start(minutes: nil)
    expect(mac.session.active && !mac.session.sleepStuck, "starts and clears the warning once sleep is back")

    mac = FakeMac()
    mac.startConfirmed()
    mac.lock.finish()
    mac.pass(40)
    mac.session.recheckSleep()
    expect(mac.session.sleepStuck, "keeps the warning while sleep is off")
    mac.sleepDisabled = false
    mac.session.recheckSleep()
    expect(!mac.session.sleepStuck, "clears the warning once sleep is back")
}

@MainActor func screenLockTests() {
    print("Prevent screen lock")
    weak var assertion: FakeAssertion?
    var refuse = false
    let prevention = ScreenLockPrevention {
        guard !refuse else { return nil }
        let made = FakeAssertion()
        assertion = made
        return made
    }
    expect(!prevention.active && assertion == nil, "is off at launch")
    expect(prevention.toggle() && prevention.active && assertion != nil, "keeps the display on")
    expect(prevention.toggle() && !prevention.active && assertion == nil, "gives the screen lock back")
    refuse = true
    expect(!prevention.toggle() && !prevention.active, "stays off if macOS refuses")
    refuse = false
    expect(prevention.toggle() && prevention.active, "works again after a refusal")

    let mac = FakeMac()
    mac.startConfirmed()
    mac.session.end()
    mac.helperRestoresSleep()
    expect(prevention.active && !mac.stillAwake, "goes on when a session ends")
}

@MainActor func statusTests() {
    print("Status line")
    let mac = FakeMac()
    func shows(_ text: String) { expect(mac.session.statusText == text, text) }
    shows("No active session")
    mac.session.start(minutes: nil)
    shows("Turning sleep off…")
    mac.lock.confirm()
    mac.session.tick()
    shows("Lid can be closed")
    mac.session.start(minutes: 90)
    shows("Lid can be closed · 1:30:00 left")
    mac.pass(1)
    shows("Lid can be closed · 1:29:59 left")
    mac.session.end()
    shows("Turning sleep back on…")
    mac.helperRestoresSleep()
    shows("No active session")
    mac.startConfirmed()
    mac.lowBattery = true
    mac.pass(1)
    mac.helperRestoresSleep()
    expect(mac.session.statusText.hasPrefix("Low battery · ended "), "Low battery with its time")
}

@main struct Tests {
    static func main() async {
        leaseTests()
        commandTests()
        sessionTests()
        screenLockTests()
        statusTests()
        await linkTests()
        print(failures == 0 ? "PASS" : "\(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }
}
