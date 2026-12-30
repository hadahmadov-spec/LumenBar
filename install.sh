#!/bin/zsh
# Builds LumenBar and installs the app with its matching sleep helper.
# macOS asks for an administrator password once. If you cancel, or installing the
# helper fails, the previous app and helper come back.
# Usage: ./install.sh [--check]   --check builds and verifies without installing.
set -eu
cd "${0:A:h}"
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
label=local.ahmadov.LumenBar.power
app="$HOME/Applications/LumenBar.app"
fail() { echo "$1" >&2; exit 1 }

session_active() {
    pmset -g assertions | grep -q '(LumenBar)' ||
        ioreg -r -n IOPMrootDomain -d 1 | grep -q '"SleepDisabled" = Yes'
}

(( UID > 0 )) || fail "Run this as your own user, without sudo."
if [[ "${1:-}" != --check ]] && session_active; then
    fail "End the LumenBar session and turn off Prevent Screen Lock first. If both are off, another app has turned sleep off."
fi

stage=$(mktemp -d "${TMPDIR:-/private/tmp}/LumenBar.XXXXXXXX")
swap=""
swapped=no
cleanup() {
    if [[ $swapped == yes ]]; then
        # Undo only the renames that happened, wherever the installation stopped.
        if [[ ! -e "$swap/new.app" && -e "$app" ]]; then mv "$app" "$swap/new.app" || true; fi
        if [[ -e "$swap/previous.app" ]]; then
            if [[ ! -e "$app" ]] && mv "$swap/previous.app" "$app"; then
                echo "The previous version is back." >&2
            else
                echo "The previous version is in $swap/previous.app" >&2
                swap=""
            fi
        fi
    fi
    rm -rf "$stage" ${swap:+"$swap"}
}
trap cleanup EXIT
trap 'exit 130' INT TERM HUP
./build.sh "$stage"

# The helper accepts only this exact build of the app.
client=$(codesign -dv --verbose=4 "$stage/LumenBar.app" 2>&1 | awk -F= '/^CDHash=/{print $2}')
[[ "$client" =~ '^[0-9a-f]{40}$' ]] || fail "Could not read the signature of the new build."
cat > "$stage/job" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>Label</key><string>$label</string>
<key>ProgramArguments</key><array>
<string>/Library/PrivilegedHelperTools/$label</string>
<string>$UID</string><string>$client</string>
</array>
<key>MachServices</key><dict><key>$label</key><true/></dict>
<key>RunAtLoad</key><true/>
<key>KeepAlive</key><dict><key>PathState</key><dict>
<key>/private/var/db/$label.active</key><true/>
</dict></dict>
</dict></plist>
PLIST
plutil -lint -s "$stage/job"
digest=$(cd "$stage" && shasum -a 256 helper job)

# Root runs this fixed text only, never a file that the user can edit.
# It copies the helper to a root-only folder and checks the copy before use.
script=$(cat <<'ROOT'
set -eu
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
umask 077
label=local.ahmadov.LumenBar.power
bin=/Library/PrivilegedHelperTools/$label
job=/Library/LaunchDaemons/$label.plist
fail() { echo "$1" >&2; exit 1; }
[ ! -e "/private/var/db/$label.active" ] || fail "A closed-lid session is active. End it first."
[ ! -L "$bin" ] && [ ! -L "$job" ] || fail "Unexpected link in place of the helper."
work=$(mktemp -d /private/var/root/LumenBar.XXXXXXXX)
cd "$work"

stop_helper() {
    launchctl print "system/$label" >/dev/null 2>&1 || return 0
    launchctl bootout "system/$label" || true
    attempts=0
    while launchctl print "system/$label" >/dev/null 2>&1; do
        attempts=$((attempts+1))
        [ "$attempts" -le 15 ] || return 1
        sleep 1
    done
}
start_helper() {
    install -o root -g wheel -m 755 "$1" "$bin" &&
        install -o root -g wheel -m 644 "$2" "$job" &&
        launchctl bootstrap system "$job" &&
        launchctl print "system/$label" >/dev/null
}
replacing=no
finish() {
    if [ "$replacing" = yes ]; then
        stop_helper || true
        if [ -e old-helper ] && [ -e old-job ]; then
            start_helper old-helper old-job || echo "The previous helper did not start. Run install.sh again." >&2
        else
            rm -f "$bin" "$job"
        fi
    fi
    cd /
    rm -rf "$work"
}
trap finish EXIT
cat "$1/helper" > helper
cat "$1/job" > job
[ "$(shasum -a 256 helper job)" = "$2" ] || fail "The helper changed during installation."
codesign --verify --strict helper
mkdir -p -m 755 /Library/PrivilegedHelperTools
[ ! -e "$bin" ] || cp "$bin" old-helper
[ ! -e "$job" ] || cp "$job" old-job
replacing=yes
stop_helper || fail "The old helper did not stop."
start_helper helper job || fail "The new helper did not start."
replacing=no
ROOT
)
/bin/sh -n -c "$script"
if [[ "${1:-}" == --check ]]; then
    echo "Check passed. Nothing was installed."
    exit 0
fi

# Swap the app first. That is a rename on one volume and easy to undo.
mkdir -p "$HOME/Applications"
swap=$(mktemp -d "$HOME/Applications/.LumenBar.XXXXXXXX")
ditto "$stage/LumenBar.app" "$swap/new.app"
swapped=yes
if [[ -e "$app" ]]; then mv "$app" "$swap/previous.app"; fi
mv "$swap/new.app" "$app"

osascript - "$script" "$stage" "$digest" <<'APPLESCRIPT' >/dev/null || fail "The helper was not installed."
on run argv
    set cmd to "/bin/sh -c " & quoted form of (item 1 of argv) & " LumenBar " & quoted form of (item 2 of argv) & " " & quoted form of (item 3 of argv)
    do shell script cmd with administrator privileges with prompt "Install the LumenBar sleep helper. Sessions will not ask for a password."
end run
APPLESCRIPT
swapped=no

# The old app may still be running. The new helper does not accept it.
if pkill -x -U "$UID" LumenBar; then
    for _ in {1..50}; do pgrep -x -U "$UID" LumenBar >/dev/null || break; sleep 0.1; done
fi

"$app/Contents/MacOS/LumenBar" --verify-power-helper ||
    fail "Installed, but the sleep helper failed its check, so sessions will not start."
open "$app"
echo "LumenBar $(defaults read "$app/Contents/Info" CFBundleShortVersionString) is installed and running."
