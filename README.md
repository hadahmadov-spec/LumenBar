# LumenBar

LumenBar keeps your Mac and display awake while you work. Click the sun in the menu bar and choose **Indefinitely**, a preset from 15 minutes to 4 hours, or **Custom Duration…** for 1 to 10,080 minutes.

Choose **End Session** to restore normal idle sleep immediately. Quitting the app also ends the session.

## Build and run

Use a Mac with Xcode or Command Line Tools installed and a Swift 6 compiler. From the project directory, run

```sh
zsh build.sh
open ~/Applications/LumenBar.app
```

The script builds and signs the app locally. If LumenBar is already installed in that folder, quit it and move the existing app aside before rebuilding.

## Using an external display

For closed-lid use, connect your MacBook to power, an external display, and an external keyboard and pointing device. LumenBar prevents idle sleep while macOS supports closed-display mode. Closing the lid turns off the built-in panel.
