# LumenBar

LumenBar keeps your Mac awake from the menu bar. It has two kinds of session.

| Session | Display and Mac stay awake | Closing the lid | Needs the helper |
| --- | --- | --- | --- |
| **Keep Awake** | Yes | Sleeps as usual | No |
| **Keep Running with Lid Closed** (experimental) | Yes | Keeps running | Yes |

Choose **Indefinitely**, a preset from 15 minutes to 4 hours, or **Custom Duration…** for 1 to 10,080 minutes. **End Session** or quitting the app ends either kind. Both also end at the macOS low battery warning.

## Install or update

Use a Mac with Xcode or Command Line Tools and a Swift 6.2 compiler or later. End any LumenBar session, then run

```sh
./install.sh
```

The script builds the app, installs it in `~/Applications` with its sleep helper, checks both and opens the app. macOS asks for an administrator password once. If you cancel or installing the helper fails, the previous version comes back. Run it again after every change to the source, because the helper accepts only the exact build it was installed with.

`./install.sh --check` builds and verifies everything without installing.

## Menu bar icon

- Outlined sun: no session.
- Filled sun: ordinary session. Closing the lid sleeps the Mac.
- Laptop: closed-lid session. You can close the lid.
- Hourglass: sleep is being turned off or back on. Wait before you close the lid.
- Triangle: the last session ended unexpectedly, or sleep is still off. Open the menu to see why.

## Closed-lid sessions

These sessions turn off all system sleep with `pmset -a disablesleep 1`, including the Sleep command. **Do not put the Mac in a bag during such a session.** Anyone who opens the lid may reach your unlocked desktop.

When the session ends, sleep comes back. If the lid is closed and no monitor is connected, the Mac then goes to sleep within a few seconds, even if other apps ask it to stay awake. The helper does the same if the app crashes.

If the lid is closed and no monitor is connected for two seconds, LumenBar tries to create a virtual display for apps that need a screen. It never mirrors or changes a real display, and removes the virtual one when the lid opens or a monitor returns. If macOS refuses, the session goes on without a screen. This part uses undocumented macOS interfaces that may change with updates. macOS can still lock the screen, and LumenBar does not prevent that. Test your setup before you rely on it.

LumenBar does not start a closed-lid session if another app has already turned sleep off.

## The helper

A small root service changes the sleep setting, so that sessions do not ask for a password. It accepts only your account and the exact signature of the installed app, and understands two messages: keep sleep off, and turn it back on. It restores sleep when the app disconnects, after 20 to 25 seconds of silence, and at the next start after a crash or power loss.

If sleep ever stays off (`pmset -g` shows `SleepDisabled 1`) with no session and no other app that needs it, run `sudo pmset -a disablesleep 0`.

To remove the helper, quit LumenBar and run

```sh
sudo launchctl bootout system/local.ahmadov.LumenBar.power
sudo rm /Library/LaunchDaemons/local.ahmadov.LumenBar.power.plist /Library/PrivilegedHelperTools/local.ahmadov.LumenBar.power
```

## Why did a session end?

If a session ends on its own, the menu shows why and when until the next session. LumenBar also sends a notification when a session ends unexpectedly. The full history is in the system log:

```sh
log show --last 1d --predicate 'subsystem == "local.ahmadov.LumenBar"'
```

## Tests

```sh
./test.sh
```

The tests cover the session rules, the helper and the connection between them with a simulated Mac, and check that sessions leave connected displays alone. They need no administrator rights and never change the real sleep setting.
