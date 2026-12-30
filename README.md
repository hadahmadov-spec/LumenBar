# LumenBar

LumenBar keeps your Mac running with the lid closed. It has one kind of session: whatever duration you choose, sleep is off and you can close the lid. It can also stop an idle Mac from locking its screen.

Choose **Indefinitely**, a preset from 15 minutes to 4 hours, or **Custom Duration…** for 1 to 10,080 minutes. Choosing again during a session changes its duration. **End Session** or quitting the app ends it. It also ends at the macOS low battery warning.

## Install or update

Use a Mac with Xcode or Command Line Tools and a Swift 6.2 compiler or later. End any LumenBar session, turn off **Prevent Screen Lock**, then run

```sh
./install.sh
```

The script builds the app, installs it in `~/Applications` with its sleep helper, checks both and opens the app. macOS asks for an administrator password once. If you cancel or installing the helper fails, the previous version comes back. Run it again after every change to the source, because the helper accepts only the exact build it was installed with.

`./install.sh --check` builds and verifies everything without installing.

## Menu bar icon

- Empty mug: no session. LumenBar does not affect sleep.
- Open lock: no session, but **Prevent Screen Lock** is on.
- Full mug: sleep is off. You can close the lid.
- Hourglass: sleep is being turned off or back on. Wait before you close the lid.
- Triangle: the last session ended unexpectedly, or sleep is still off. Open the menu to see why.

If the icon is missing, the menu bar is probably full and macOS has hidden it. If the menu bar shows an arrow for hidden items, click it. Hold Command and drag the icon to the right to keep it visible, or remove icons that you do not need.

## What a session does

A session keeps the display awake and turns off all system sleep with `pmset -a disablesleep 1`, including the Sleep command. **Do not put the Mac in a bag during a session.** Anyone who opens the lid may reach your unlocked desktop.

When the session ends, sleep comes back. If the lid is closed and no monitor is connected, the Mac then goes to sleep within a few seconds, even if other apps ask it to stay awake. Only a monitor connected directly to the Mac counts, not a wireless or virtual screen. The helper does the same if the app crashes.

If the lid is closed and no monitor is connected for two seconds, LumenBar tries to create a virtual display for apps that need a screen. It never mirrors or changes a real display, and removes the virtual one when the lid opens or a monitor returns. If macOS refuses, the session goes on without a screen. This part uses undocumented macOS interfaces that may change with updates. macOS can still lock the screen when the lid closes, and LumenBar does not prevent that. Test your setup before you rely on it.

LumenBar does not start a session if another app has already turned sleep off.

## Prevent Screen Lock

Choose **Prevent Screen Lock** to stop the Mac from locking on its own while you are away. A checkmark shows that it is on. Choose it again to turn it off. It works with or without a session, never ends on its own, even on low battery, and is off again after you quit LumenBar.

It keeps the display on, so neither display sleep nor the screen saver can lock the Mac. It changes no security settings. **Anyone near the Mac can use it.** The screen still locks if you lock it yourself, choose Sleep or close the lid. During a session the display stays on even if this item is off.

## The helper

A small root service changes the sleep setting, so that sessions do not ask for a password. It accepts only your account and the exact signature of the installed app, and understands two messages: keep sleep off, and turn it back on. It restores sleep when the app disconnects, after 20 to 25 seconds of silence, and at the next start after a crash or power loss.

If sleep ever stays off (`pmset -g` shows `SleepDisabled 1`) with no session and no other app that needs it, run `sudo pmset -a disablesleep 0`.

To remove the helper, quit LumenBar and run

```sh
sudo launchctl bootout system/local.ahmadov.LumenBar.power
sudo rm /Library/LaunchDaemons/local.ahmadov.LumenBar.power.plist /Library/PrivilegedHelperTools/local.ahmadov.LumenBar.power
```

## Why did a session end?

If a session ends on its own, the menu shows why and when until the next session. LumenBar also sends a notification when a session ends unexpectedly, if notifications are allowed for it in System Settings. The full history is in the system log:

```sh
log show --last 1d --predicate 'subsystem == "local.ahmadov.LumenBar"'
```

## Tests

```sh
./test.sh
```

The tests cover the session rules, the helper and the connection between them with a simulated Mac, and check that sessions leave connected displays alone and that the helper notices a connected monitor. They need no administrator rights and never change the real sleep setting.
