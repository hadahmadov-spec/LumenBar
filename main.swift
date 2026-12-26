import AppKit
import IOKit.pwr_mgt

@MainActor
final class Lumen: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    private let state = NSMenuItem()
    private let stop = NSMenuItem(title: "End Session", action: #selector(finish), keyEquivalent: "")
    private var locks = [IOPMAssertionID]()
    private var deadline: ContinuousClock.Instant?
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
        }
        timer?.invalidate()
        deadline = minutes == 0 ? nil : .now + .seconds(minutes * 60)
        if deadline != nil {
            let tick = Timer(timeInterval: 1, target: self, selector: #selector(refresh), userInfo: nil, repeats: true)
            RunLoop.main.add(tick, forMode: .common)
            timer = tick
        }
        refresh()
    }

    @objc private func finish() {
        timer?.invalidate()
        timer = nil
        deadline = nil
        for id in locks { IOPMAssertionRelease(id) }
        locks.removeAll()
        refresh()
    }

    @objc private func refresh() {
        let active = !locks.isEmpty
        var label = active ? "Active indefinitely" : "No active session"
        if let deadline {
            let now = ContinuousClock.now
            guard now < deadline else { finish(); return }
            let seconds = Int(now.duration(to: deadline).components.seconds) + 1
            label = String(format: "%d:%02d:%02d remaining", seconds / 3600, seconds / 60 % 60, seconds % 60)
        }
        if stop.isHidden == active || item.button?.image == nil {
            stop.isHidden = !active
            item.button?.image = NSImage(systemSymbolName: active ? "sun.max.fill" : "sun.min", accessibilityDescription: "LumenBar")
        }
        state.title = "LumenBar · " + label
        item.button?.toolTip = state.title
    }

    func menuWillOpen(_ menu: NSMenu) { refresh() }
    func applicationWillTerminate(_ notification: Notification) { finish() }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = Lumen()
app.delegate = delegate
app.run()
