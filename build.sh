#!/bin/zsh
# Builds LumenBar.app and its sleep helper into a folder. Installs nothing.
# Usage: ./build.sh [folder]
set -eu
setopt no_bg_nice
cd "${0:A:h}"
out="${1:-.agent-tmp/build}"
mkdir -p "$out"
out="${out:A}"
app="$out/LumenBar.app"
rm -rf "$app" "$out/helper"
work=$(mktemp -d "$out/.work.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$work/LumenBar.iconset"

jobs=()
{ swift Icon.swift "$work/LumenBar.iconset"
  iconutil -c icns "$work/LumenBar.iconset" -o "$app/Contents/Resources/LumenBar.icns" } & jobs+=$!
{ clang -Wall -Wextra -Werror -O2 -fobjc-arc -c Desktop.m -o "$work/Desktop.o"
  swiftc -swift-version 6 -O -warnings-as-errors -import-objc-header Desktop.h \
      main.swift MacEnvironment.swift Session.swift LidSession.swift PowerProtocol.swift "$work/Desktop.o" \
      -framework AppKit -framework IOKit -o "$app/Contents/MacOS/LumenBar" } & jobs+=$!
swiftc -swift-version 6 -O -warnings-as-errors PowerProtocol.swift PowerHelper.swift -o "$out/helper" & jobs+=$!
for job in $jobs; do wait $job; done

cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>LumenBar</string>
<key>CFBundleName</key><string>LumenBar</string>
<key>CFBundleIconFile</key><string>LumenBar.icns</string>
<key>CFBundleIdentifier</key><string>local.ahmadov.LumenBar</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>8</string>
<key>CFBundleShortVersionString</key><string>1.4.1</string>
<key>LSUIElement</key><true/>
<key>LSMultipleInstancesProhibited</key><true/>
</dict></plist>
PLIST
plutil -lint -s "$app/Contents/Info.plist"
codesign --force --options runtime --sign - "$app"
codesign --force --options runtime --sign - --identifier local.ahmadov.LumenBar.power "$out/helper"
codesign --verify --strict "$app" "$out/helper"
echo "Built $app"
