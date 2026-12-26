import Foundation

enum SessionMode: String {
    /// Keeps the display and the Mac awake. Closing the lid still sleeps.
    case awake = "ordinary"
    /// Also turns off all system sleep, so the Mac keeps running with the lid closed.
    case lidClosed = "closed-lid"
}

enum EndReason: String {
    case user, finished, lowBattery, helperUnavailable, helperLost, sleepLockLost, sleepAlreadyOff, assertionFailed

    var text: String {
        switch self {
        case .user: "Ended by you"
        case .finished: "Time is up"
        case .lowBattery: "Low battery"
        case .helperUnavailable: "Sleep helper did not respond"
        case .helperLost: "Lost connection to the sleep helper"
        case .sleepLockLost: "Sleep was turned back on"
        case .sleepAlreadyOff: "Sleep is already turned off by another app"
        case .assertionFailed: "macOS refused to keep the display awake"
        }
    }

    var expected: Bool { self == .user || self == .finished }
}

/// A screen for apps to draw on while the lid is closed and no monitor is connected.
@MainActor protocol HeadlessDesktop: AnyObject {
    /// Returns false while a screen is needed but not available.
    func update(closed: Bool) -> Bool
}

/// The rules of a session, without any user interface.
/// Call `tick()` about once a second while `needsTicks` is true.
@MainActor final class Session {
    struct Environment {
        var now: () -> ContinuousClock.Instant
        var sleepDisabled: () -> Bool?
        var lidClosed: () -> Bool
        var lowBattery: () -> Bool
        /// Keeps the Mac awake for as long as the returned object exists.
        var holdAwake: () -> AnyObject?
        var makeLock: () -> SleepLock
        var makeDesktop: () -> HeadlessDesktop
    }

    enum Event: Equatable {
        case started(SessionMode, minutes: Int?)
        case ended(EndReason)
        case virtualDesktop(available: Bool)
        case sleepStuck
    }

    /// The helper gives up on a silent app after 20 to 25 seconds.
    private static let restorePatience = Duration.seconds(30)

    private let environment: Environment
    var onEvent: (Event) -> Void = { _ in }

    private(set) var mode: SessionMode?
    private(set) var deadline: ContinuousClock.Instant?
    private(set) var lastEnd: (reason: EndReason, date: Date)?
    /// True when it is safe to close the lid.
    private(set) var lidReady = false
    /// True when system sleep stayed off after a session.
    private(set) var sleepStuck = false

    private var awake: AnyObject?
    private var lock: SleepLock?
    private var desktop: HeadlessDesktop?
    private var desktopAvailable: Bool?
    private var restoreBy: ContinuousClock.Instant?

    init(_ environment: Environment) { self.environment = environment }

    var needsTicks: Bool { mode != nil || lock != nil || restoreBy != nil }
    var restoringSleep: Bool { mode != .lidClosed && (lock != nil || restoreBy != nil) }
    var canStartLidClosed: Bool { !restoringSleep }

    /// Starts a session, or changes the mode and duration of the current one.
    func start(_ newMode: SessionMode, minutes: Int?) {
        if newMode == .lidClosed && !canStartLidClosed { return }
        recheckSleep()
        if awake == nil { awake = environment.holdAwake() }
        guard awake != nil else { return finish(.assertionFailed) }
        if newMode != mode {
            if newMode == .lidClosed {
                guard environment.sleepDisabled() == false else { return finish(.sleepAlreadyOff) }
                lock = environment.makeLock()
                lock?.start()
            } else {
                releaseLid()
            }
        }
        mode = newMode
        deadline = minutes.map { environment.now() + .seconds($0 * 60) }
        onEvent(.started(newMode, minutes: minutes))
    }

    /// Drops the warning if the helper managed to restore sleep later.
    func recheckSleep() {
        if sleepStuck && environment.sleepDisabled() == false { sleepStuck = false }
    }

    func end() {
        guard mode != nil else { return }
        finish(.user)
    }

    func tick() {
        lock?.poll()
        if let lock, !lock.running {
            self.lock = nil
            restoreBy = environment.now() + Self.restorePatience
            if mode == .lidClosed { finish(lidReady ? .helperLost : .helperUnavailable) }
        }
        checkSleepRestored()
        recheckSleep()
        guard let mode else { return }
        if let deadline, environment.now() >= deadline { return finish(.finished) }
        if environment.lowBattery() { return finish(.lowBattery) }
        if mode == .lidClosed { keepLidSession() }
    }

    private func keepLidSession() {
        guard let lock, lock.acknowledged else { return }
        guard let sleepDisabled = environment.sleepDisabled() else { return }
        guard sleepDisabled else {
            if lidReady { finish(.sleepLockLost) }
            return
        }
        lidReady = true
        let desktop = self.desktop ?? environment.makeDesktop()
        self.desktop = desktop
        // Work without a screen can go on, so a missing one does not end the session.
        let available = desktop.update(closed: environment.lidClosed())
        if available != desktopAvailable {
            desktopAvailable = available
            onEvent(.virtualDesktop(available: available))
        }
    }

    private func finish(_ reason: EndReason) {
        mode = nil
        deadline = nil
        releaseLid()
        awake = nil
        lastEnd = (reason, Date())
        onEvent(.ended(reason))
    }

    private func releaseLid() {
        lidReady = false
        // Remove the virtual display first, so macOS sees the real lid when sleep returns.
        desktop = nil
        desktopAvailable = nil
        lock?.stop()
    }

    private func checkSleepRestored() {
        guard lock == nil, let restoreBy else { return }
        if environment.sleepDisabled() == false {
            self.restoreBy = nil
        } else if environment.now() >= restoreBy {
            self.restoreBy = nil
            sleepStuck = true
            onEvent(.sleepStuck)
        }
    }
}

extension Session {
    /// One line for the menu.
    var statusText: String {
        // First, because an ordinary session does not make a closed lid safe.
        if sleepStuck { return "Sleep is still off · see README" }
        switch mode {
        case .awake: return "Keeping awake" + timeLeft
        case .lidClosed: return lidReady ? "Lid can be closed" + timeLeft : "Turning sleep off…"
        case nil: break
        }
        if restoringSleep { return "Turning sleep back on…" }
        guard let lastEnd, lastEnd.reason != .user else { return "No active session" }
        return "\(lastEnd.reason.text) · ended \(lastEnd.date.formatted(date: .omitted, time: .shortened))"
    }

    private var timeLeft: String {
        guard let deadline else { return "" }
        let left = environment.now().duration(to: deadline)
        // Round up, so a new session shows its full length.
        let seconds = max(0, Int((left / .seconds(1)).rounded(.up)))
        return String(format: " · %d:%02d:%02d left", seconds / 3600, seconds / 60 % 60, seconds % 60)
    }
}
