import AppKit
import UserNotifications
import os

private let log = Logger(subsystem: logSubsystem, category: "session")

/// What one menu item starts.
private struct Choice {
    enum Length { case unlimited, minutes(Int), custom }
    let title: String
    let symbol: String
    let length: Length

    static let all = [
        Choice(title: "Indefinitely", symbol: "infinity", length: .unlimited),
        Choice(title: "15 minutes", symbol: "clock", length: .minutes(15)),
        Choice(title: "30 minutes", symbol: "clock", length: .minutes(30)),
        Choice(title: "1 hour", symbol: "clock", length: .minutes(60)),
        Choice(title: "2 hours", symbol: "clock", length: .minutes(120)),
        Choice(title: "4 hours", symbol: "clock", length: .minutes(240)),
        Choice(title: "Custom Duration…", symbol: "slider.horizontal.3", length: .custom),
    ]
}

@MainActor final class LumenApp: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let session = Session(.live)
    private let lockPrevention = ScreenLockPrevention { AwakeAssertion.screenLock() }
    // macOS hides icons that do not fit beside the camera. A narrow icon that never
    // changes its width is less likely to be pushed out when a session starts.
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let status = NSMenuItem()
    private let stop = NSMenuItem(title: "End Session", action: #selector(endSession), keyEquivalent: "")
    private let preventLock = NSMenuItem(title: "Prevent Screen Lock", action: #selector(togglePreventLock), keyEquivalent: "")
    private var choices = [NSMenuItem]()
    private var timer: Timer?
    private var symbol = ""
    private var warningSeen = false
    private var quitBy: ContinuousClock.Instant?

    func applicationDidFinishLaunching(_ notification: Notification) {
        session.onEvent = { [weak self] in self?.handle($0) }
        statusItem.menu = makeMenu()
        refresh()
    }

    // MARK: Menu

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        status.isEnabled = false
        menu.addItem(status)
        stop.target = self
        stop.image = NSImage(systemSymbolName: "stop.circle", accessibilityDescription: nil)
        menu.addItem(stop)

        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: "Keep Running with Lid Closed"))
        for choice in Choice.all {
            let item = menu.addItem(withTitle: choice.title, action: #selector(start), keyEquivalent: "")
            item.target = self
            item.representedObject = choice
            item.image = NSImage(systemSymbolName: choice.symbol, accessibilityDescription: nil)
            choices.append(item)
        }
        menu.addItem(.sectionHeader(title: "Turns off all sleep. Not for use in a bag."))

        menu.addItem(.separator())
        preventLock.target = self
        preventLock.image = NSImage(systemSymbolName: "lock.open", accessibilityDescription: nil)
        preventLock.subtitle = "Keeps the display on"
        menu.addItem(preventLock)

        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit LumenBar", action: #selector(NSApplication.terminate), keyEquivalent: "q").target = NSApp
        return menu
    }

    func menuWillOpen(_ menu: NSMenu) {
        session.recheckSleep()
        refresh()
    }

    func menuDidClose(_ menu: NSMenu) {
        warningSeen = true
        refresh()
    }

    // MARK: Actions

    @objc private func start(_ sender: NSMenuItem) {
        guard let choice = sender.representedObject as? Choice else { return }
        switch choice.length {
        case .unlimited: session.start(minutes: nil)
        case .minutes(let minutes): session.start(minutes: minutes)
        case .custom:
            guard let minutes = askForMinutes() else { return }
            session.start(minutes: minutes)
        }
        refresh()
    }

    @objc private func endSession() {
        session.end()
        refresh()
    }

    @objc private func togglePreventLock() {
        let changed = lockPrevention.toggle()
        refresh()
        guard changed else {
            log.error("macOS refused to prevent the screen lock")
            return showLockRefusal()
        }
        log.notice("Prevent screen lock: \(self.lockPrevention.active)")
    }

    private func showLockRefusal() {
        guard NSApp.modalWindow == nil else { return }
        let alert = NSAlert()
        alert.messageText = "Screen Lock Not Prevented"
        alert.informativeText = "macOS refused to keep the display on. Try again."
        NSApp.activate()
        alert.runModal()
    }

    private func askForMinutes() -> Int? {
        guard NSApp.modalWindow == nil else { return nil }
        let alert = NSAlert()
        alert.messageText = "Session Duration"
        alert.informativeText = "Enter a duration between 1 and 10,080 minutes."
        let input = NSTextField(string: "45")
        input.frame = NSRect(x: 0, y: 0, width: 240, height: 24)
        alert.accessoryView = input
        alert.window.initialFirstResponder = input
        alert.addButton(withTitle: "Start")
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        NSApp.activate()
        while alert.runModal() == .alertFirstButtonReturn {
            if let minutes = Int(input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)),
               (1...10080).contains(minutes) { return minutes }
            alert.informativeText = "Enter a whole number between 1 and 10,080."
            NSSound.beep()
        }
        return nil
    }

    // MARK: Updates

    @objc private func tick() {
        session.tick()
        refresh()
        if let quitBy, !session.restoringSleep || ContinuousClock.now >= quitBy {
            self.quitBy = nil
            // The helper keeps trying on its own if sleep is not back yet.
            NSApp.reply(toApplicationShouldTerminate: true)
        }
    }

    private func refresh() {
        if session.needsTicks && timer == nil {
            let timer = Timer(timeInterval: 1, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
            timer.tolerance = 0.1
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        } else if !session.needsTicks {
            timer?.invalidate()
            timer = nil
        }

        stop.isHidden = !session.active
        choices.forEach { $0.isEnabled = session.canStart }
        status.title = "LumenBar · " + session.statusText
        preventLock.state = lockPrevention.active ? .on : .off
        statusItem.button?.toolTip = status.title + (lockPrevention.active ? " · Screen lock prevented" : "")
        let symbol = currentSymbol
        if symbol != self.symbol {
            self.symbol = symbol
            statusItem.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "LumenBar")
        }
    }

    private var currentSymbol: String {
        if session.sleepStuck { return "exclamationmark.triangle" }
        if session.active { return session.lidReady ? "mug.fill" : "hourglass" }
        if session.restoringSleep { return "hourglass" }
        if let end = session.lastEnd, !end.reason.expected, !warningSeen { return "exclamationmark.triangle" }
        return lockPrevention.active ? "lock.open" : "mug"
    }

    private func handle(_ event: Session.Event) {
        switch event {
        case .started(let minutes):
            log.notice("Started session, minutes: \(minutes ?? 0)")
            askToNotify()
        case .ended(let reason):
            log.notice("Session ended: \(reason.text, privacy: .public)")
            warningSeen = false
            if !reason.expected { notify("Session ended", reason.text) }
        case .virtualDesktop(let available):
            log.notice("Screen for closed lid available: \(available)")
        case .sleepStuck:
            log.error("System sleep is still off after the session")
            notify("Sleep is still off", "Run in Terminal: sudo pmset -a disablesleep 0")
        }
    }

    // MARK: Notifications

    // The completion handlers run on another queue, so they must stay @Sendable.

    private func askToNotify() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { @Sendable _, error in
            if let error { log.error("Notifications unavailable: \(error.localizedDescription, privacy: .public)") }
        }
    }

    private func notify(_ title: String, _ body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { @Sendable error in
            if let error { log.error("Could not notify: \(error.localizedDescription, privacy: .public)") }
        }
    }

    // MARK: Quitting

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        session.end()
        guard session.restoringSleep else { return .terminateNow }
        quitBy = .now + .seconds(12)
        refresh()
        return .terminateLater
    }
}

/// Used by install.sh. Turns sleep off and on twice through the installed helper,
/// with no menu and no display changes. Returns a process exit code.
@MainActor private func verifyPowerHelper() async -> Int32 {
    func wait(_ done: () -> Bool) async -> Bool {
        for _ in 0..<100 where !done() { try? await Task.sleep(for: .milliseconds(100)) }
        return done()
    }
    guard PowerState.sleepDisabled == false else { return 2 }
    for cycle in 1...2 {
        let lock = LidSession()
        lock.start()
        let locked = await wait { lock.acknowledged || !lock.running } && lock.acknowledged && PowerState.sleepDisabled == true
        lock.stop()
        let released = await wait { !lock.running } && PowerState.sleepDisabled == false
        guard locked else { return 3 }
        guard released else { return 4 }
        print("Power cycle \(cycle) passed")
    }
    return 0
}

if CommandLine.arguments.dropFirst() == ["--verify-power-helper"] {
    Task { @MainActor in exit(await verifyPowerHelper()) }
    dispatchMain()
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = LumenApp()
app.delegate = delegate
app.run()
