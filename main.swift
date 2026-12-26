import AppKit
import IOKit.pwr_mgt
import IOKit.ps

@MainActor
final class Lumen: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    private let state = NSMenuItem()
    private let stop = NSMenuItem(title: "End Session", action: #selector(endSession), keyEquivalent: "")
    private var locks = [IOPMAssertionID]()
    private var deadline: ContinuousClock.Instant?
    private var lid: LidSession?
    private var desktop: AgentDesktop?
    private var lastSymbol = ""
    private var ready = false
    private var desktopLost: ContinuousClock.Instant?
    private var waitingToQuit = false
    private var authorized = false
    private var warning: String?
    private var timer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        menu.delegate = self
        menu.autoenablesItems = false
        state.isEnabled = false
        menu.addItem(state)
        stop.target = self
        stop.image = NSImage(systemSymbolName: "stop.circle", accessibilityDescription: nil)
        menu.addItem(stop)
        menu.addItem(.separator())
        for (title, minutes) in [("Indefinitely", 0), ("15 minutes", 15), ("30 minutes", 30),
                                 ("1 hour", 60), ("2 hours", 120), ("4 hours", 240), ("Custom Duration…", -1)] {
            let option = menu.addItem(withTitle: title, action: #selector(selectTime(_:)), keyEquivalent: "")
            option.target = self
            option.tag = minutes
            option.image = NSImage(systemSymbolName: minutes == 0 ? "infinity" : minutes < 0 ? "slider.horizontal.3" : "clock", accessibilityDescription: nil)
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit LumenBar", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q").target = NSApp
        item.menu = menu
        refresh()
    }

    @objc private func selectTime(_ sender: NSMenuItem) {
        var minutes = sender.tag
        if minutes < 0 {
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
            while true {
                guard alert.runModal() == .alertFirstButtonReturn else { return }
                if let value = Int(input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)),
                   (1...10080).contains(value) {
                    minutes = value
                    break
                }
                alert.informativeText = "Enter a whole number between 1 and 10,080."
                NSSound.beep()
            }
        }
        if locks.isEmpty {
            guard lid == nil else { return }
            warning = nil
            for type in [kIOPMAssertionTypePreventUserIdleDisplaySleep, kIOPMAssertionTypePreventUserIdleSystemSleep] {
                var id: IOPMAssertionID = 0
                guard IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                    "LumenBar • Keep display awake" as CFString, &id) == kIOReturnSuccess else {
                    finish()
                    let alert = NSAlert()
                    alert.messageText = "macOS could not keep the display awake."
                    alert.runModal()
                    return
                }
                locks.append(id)
            }
            guard LidSession.sleepDisabled == false else {
                finish("Check existing sleep settings")
                return
            }
            let session = LidSession()
            authorized = false
            lid = session
            session.start()
            let tick = Timer(timeInterval: 1, target: self, selector: #selector(refresh), userInfo: nil, repeats: true)
            RunLoop.main.add(tick, forMode: .common)
            timer = tick
        }
        deadline = minutes == 0 ? nil : .now + .seconds(minutes * 60)
        refresh()
    }

    @objc private func endSession() { finish() }

    private func finish(_ message: String? = nil) {
        warning = message
        deadline = nil
        ready = false
        desktopLost = nil
        lid?.stop()
        desktop = nil
        for id in locks { IOPMAssertionRelease(id) }
        locks.removeAll()
        render()
    }

    @objc private func refresh() {
        if let lid {
            lid.poll()
            if !lid.running {
                let wasActive = !locks.isEmpty
                self.lid = nil
                timer?.invalidate()
                timer = nil
                if wasActive { finish("Session ended · Check power helper") }
                if LidSession.sleepDisabled != false {
                    warning = "Check system sleep settings"
                    let alert = NSAlert()
                    alert.messageText = "System sleep may still be disabled."
                    alert.informativeText = "Check pmset -g in Terminal. If LumenBar disabled sleep, run sudo pmset -a disablesleep 0."
                    alert.runModal()
                }
                if waitingToQuit { waitingToQuit = false; NSApp.reply(toApplicationShouldTerminate: true) }
            } else if !locks.isEmpty {
                if let deadline, ContinuousClock.now >= deadline { finish(); return }
                if IOPSGetBatteryWarningLevel().rawValue >= kIOPSLowBatteryWarningEarly.rawValue {
                    finish("Session ended · Low battery")
                    return
                }
                if lid.acknowledged && LidSession.sleepDisabled == true {
                    authorized = true
                    if desktop == nil { desktop = AgentDesktop() }
                    ready = desktop?.update(closed: LidSession.closed) == true
                    if ready { desktopLost = nil }
                    else if desktopLost == nil { desktopLost = .now }
                    if let desktopLost, desktopLost.duration(to: .now) >= .seconds(30) {
                        finish("Virtual display unavailable")
                        return
                    }
                } else if authorized {
                    finish("Sleep protection interrupted")
                    return
                }
            }
        }
        render()
    }

    private func render() {
        let active = !locks.isEmpty
        var label = active ? "Active indefinitely" : "No active session"
        if let deadline {
            let now = ContinuousClock.now
            guard now < deadline else { finish(); return }
            let seconds = Int(now.duration(to: deadline).components.seconds) + 1
            label = String(format: "%d:%02d:%02d remaining", seconds / 3600, seconds / 60 % 60, seconds % 60)
        }
        if active && !ready { label = desktop == nil ? "Connecting to power helper…" : "Preparing desktop…" }
        if !active { label = lid != nil ? "Restoring sleep…" : warning ?? label }
        for option in menu.items where option.action == #selector(selectTime(_:)) {
            option.isEnabled = lid == nil || active
        }
        stop.isHidden = !active
        let symbol = warning != nil && lid == nil ? "exclamationmark.triangle" :
            (ready ? "sun.max.fill" : lid != nil ? "hourglass" : "sun.min")
        if symbol != lastSymbol {
            item.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "LumenBar")
            lastSymbol = symbol
        }
        state.title = "LumenBar · " + label
        item.button?.toolTip = state.title
    }

    func menuWillOpen(_ menu: NSMenu) { render() }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard lid != nil else { return .terminateNow }
        finish()
        guard authorized else { return .terminateNow }
        waitingToQuit = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in
            guard let self, self.waitingToQuit else { return }
            self.waitingToQuit = false
            if LidSession.sleepDisabled != false {
                self.warning = "Check system sleep settings"
                sender.reply(toApplicationShouldTerminate: false)
            } else {
                sender.reply(toApplicationShouldTerminate: true)
            }
        }
        return .terminateLater
    }
    func applicationWillTerminate(_ notification: Notification) { finish() }
}

// Installer smoke test. Use the signed client and the same XPC lifecycle
// as the menu, without opening a second menu or changing display layout.
if CommandLine.arguments.dropFirst() == ["--verify-power-helper"] {
    guard LidSession.sleepDisabled == false else { exit(2) }
    Task { @MainActor in
        for cycle in 1...2 {
            let client = LidSession()
            client.start()
            for _ in 0..<100 where client.running && !client.acknowledged {
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard client.acknowledged && LidSession.sleepDisabled == true else {
                client.stop()
                exit(3)
            }
            client.stop()
            for _ in 0..<100 where client.running {
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard !client.running && LidSession.sleepDisabled == false else { exit(4) }
            print("Power cycle \(cycle) passed")
        }
        exit(0)
    }
    dispatchMain()
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = Lumen()
app.delegate = delegate
app.run()
