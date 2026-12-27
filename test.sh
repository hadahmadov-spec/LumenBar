#!/bin/zsh
# Runs every test. They never change the real sleep settings or displays.
set -eu
setopt no_bg_nice
cd "${0:A:h}"
work=$(mktemp -d "${TMPDIR:-/private/tmp}/LumenBar.XXXXXXXX")
trap 'rm -rf "$work"' EXIT

swiftc -swift-version 6 -warnings-as-errors -D TESTING PowerProtocol.swift PowerHelper.swift \
    LidSession.swift Session.swift Tests.swift -o "$work/tests" & unit=$!
{ clang -fobjc-arc -c Desktop.m -o "$work/Desktop.o"
  swiftc -swift-version 6 -parse-as-library -import-objc-header Desktop.h DisplayTests.swift \
      PowerProtocol.swift "$work/Desktop.o" -o "$work/display-tests" } & display=$!
wait $unit
wait $display

TMPDIR="$work" "$work/tests"
echo "Displays"
"$work/display-tests"
