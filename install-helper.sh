#!/bin/zsh
set -eu
cd "${0:A:h}"
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
label=local.ahmadov.LumenBar.power
app="$HOME/Applications/LumenBar.app"
codesign --verify --strict "$app"
client=$(codesign -dv --verbose=4 "$app" 2>&1 | awk -F= '/^CDHash=/{print $2}')
[[ "$client" =~ ^[0-9a-f]{40}$ && $UID -gt 0 ]] || exit 1
stage=$(mktemp -d /private/tmp/LumenBar.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT
swiftc -swift-version 5 -O -warnings-as-errors PowerProtocol.swift PowerHelper.swift -o "$stage/helper"
codesign --force --options runtime --sign - --identifier "$label" "$stage/helper"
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
plutil -lint "$stage/job"
digest=$(cd "$stage" && shasum -a 256 helper job)
# Pass a fixed script to the system authorization dialog. Never execute
# scripts from user-owned storage as root. Verify copies in a root-only dir.
script=$(cat <<'ROOT'
set -eu
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
umask 077
label=local.ahmadov.LumenBar.power
bin=/Library/PrivilegedHelperTools/$label
job=/Library/LaunchDaemons/$label.plist
[ ! -e /private/var/db/$label.active ] || exit 65
[ ! -L "$bin" ] && [ ! -L "$job" ] || exit 66
work=$(mktemp -d /private/var/root/LumenBar.XXXXXXXX)
trap 'rm -rf "$work"' EXIT
cd "$work"
cat "$1/helper" > helper
cat "$1/job" > job
[ "$(shasum -a 256 helper job)" = "$2" ] || exit 67
codesign --verify --strict helper
if launchctl print "system/$label" >/dev/null 2>&1; then
    launchctl bootout "system/$label" || true
    attempts=0
    while launchctl print "system/$label" >/dev/null 2>&1; do
        attempts=$((attempts+1))
        [ "$attempts" -le 15 ] || exit 68
        sleep 1
    done
fi
install -o root -g wheel -m 755 helper "$bin"
install -o root -g wheel -m 644 job "$job"
launchctl bootstrap system "$job"
launchctl print "system/$label" >/dev/null
ROOT
)
if [[ ${1:-} == --check ]]; then
    /bin/sh -n -c "$script"
    codesign --verify --strict "$stage/helper"
    exit 0
fi
osascript - "$script" "$stage" "$digest" <<'APPLESCRIPT'
on run argv
    set cmd to "/bin/sh -c " & quoted form of (item 1 of argv) & " LumenBar " & quoted form of (item 2 of argv) & " " & quoted form of (item 3 of argv)
    do shell script cmd with administrator privileges with prompt "Install the LumenBar sleep helper for this Mac. Future sessions will not require a password."
end run
APPLESCRIPT
"$app/Contents/MacOS/LumenBar" --verify-power-helper
