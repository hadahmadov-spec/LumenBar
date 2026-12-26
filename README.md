# LumenBar

LumenBar keeps your Mac and display awake while you work. Click the sun in the menu bar and choose **Indefinitely**, a preset from 15 minutes to 4 hours, or **Custom Duration…** for 1 to 10,080 minutes.

Choose **End Session** to restore normal idle sleep immediately. Quitting the app also ends the session.

## Build and run

Use a Mac with Xcode or Command Line Tools installed and a Swift 6 compiler. From the project directory, run

```sh
zsh build.sh
zsh install-helper.sh
open ~/Applications/LumenBar.app
```

The script builds and signs the app locally. If LumenBar is already installed in that folder, quit it and move the existing app aside before rebuilding.

## One-time helper setup

Approve the macOS administrator dialog during installation. The app never asks for a password to start a session. The root launch daemon accepts only the installing account and the exact code signature hash of this local build. Reinstall the helper after rebuilding the app. No password is stored.

The helper accepts only lease renewal and release messages. It runs the system power command with fixed arguments. It restores sleep on disconnect or after 20–25 seconds without renewal, and retries unfinished cleanup after restart. If a session ends unexpectedly, check the menu and the service with `sudo launchctl print system/local.ahmadov.LumenBar.power`.

To remove the helper, end your session, wait for the idle sun and quit the app. Confirm that `pmset -g` shows `SleepDisabled 0` before removing these files.

```sh
sudo launchctl bootout system/local.ahmadov.LumenBar.power
sudo rm /Library/LaunchDaemons/local.ahmadov.LumenBar.power.plist /Library/PrivilegedHelperTools/local.ahmadov.LumenBar.power
```

## Closed-lid sessions (experimental)

Start a session while the Mac is unlocked. Wait for the filled sun before closing the lid. An hourglass means setup or cleanup is still in progress. A warning triangle means you should check the menu.

LumenBar temporarily disables system-wide sleep, including manual sleep, using `pmset -a disablesleep 1`. A separate process restores sleep when the session ends or the app exits. LumenBar refuses to take over an already disabled sleep setting. It ends the session at the macOS low battery warning. Keep the laptop ventilated and end the session before putting it in a bag. Anyone who opens the lid may have access to your unlocked desktop.

LumenBar never requests mirroring or changes a physical display mode. Only when the lid is closed and macOS reports no online displays for two seconds does it try to create a virtual display. It releases that display when the lid opens or a monitor returns. It uses undocumented CoreGraphics interfaces that may change with macOS updates. macOS can lock during a display transition. Test your setup before leaving it unattended. LumenBar does not unlock the Mac, change password policies, or override security locks. GUI tasks may stop if macOS locks or a screen saver activates.

If power is lost or the privileged monitor is killed, the sleep setting can survive a reboot. Check `pmset -g` for `SleepDisabled`. If it is 1 after LumenBar has stopped and no other app requires it, restore normal sleep with `sudo pmset -a disablesleep 0`.

Ending the session restores eligibility for sleep. It does not force the Mac to sleep while other tasks are running.

## Watchdog tests

Run these checks without administrator rights. They replace the power command with a local stub.

```sh
mkdir -p .agent-tmp
swiftc -D TESTING PowerProtocol.swift PowerHelper.swift WatchdogTests.swift -o .agent-tmp/tests
.agent-tmp/tests
```

With a monitor attached, verify that the display list, resolution, refresh rate and mirroring stay unchanged during simulated lid transitions.

```sh
mkdir -p .agent-tmp
clang -fobjc-arc -c Desktop.m -o .agent-tmp/Desktop.o
swiftc -parse-as-library -swift-version 6 -import-objc-header Desktop.h DisplayTests.swift .agent-tmp/Desktop.o -o .agent-tmp/display-tests
.agent-tmp/display-tests
```
