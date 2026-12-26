#!/bin/zsh
set -eu
cd "${0:A:h}"
mkdir -p "$HOME/Applications"
bundle="$HOME/Applications/LumenBar.app"
[[ ! -e "$bundle" ]] || { echo "LumenBar.app already exists"; exit 1; }
stage=$(mktemp -d "$HOME/Applications/.lumen.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
out="$stage/LumenBar.app/Contents"
mkdir -p "$out/MacOS"
mkdir -p "$out/Resources" "$stage/LumenBar.iconset"
swift Icon.swift "$stage/LumenBar.iconset"
iconutil -c icns "$stage/LumenBar.iconset" -o "$out/Resources/LumenBar.icns"
swiftc -swift-version 6 -O main.swift -framework AppKit -framework IOKit -o "$out/MacOS/LumenBar"
cat > "$out/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>LumenBar</string>
<key>CFBundleName</key><string>LumenBar</string>
<key>CFBundleIconFile</key><string>LumenBar.icns</string>
<key>CFBundleIdentifier</key><string>local.ahmadov.LumenBar</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>2</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>LSUIElement</key><true/>
<key>LSMultipleInstancesProhibited</key><true/>
</dict></plist>
PLIST
plutil -lint "$out/Info.plist"
codesign --force --sign - "$stage/LumenBar.app"
codesign --verify --strict "$stage/LumenBar.app"
mv "$stage/LumenBar.app" "$bundle"
