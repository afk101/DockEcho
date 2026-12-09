#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."; D="$PWD"; r="$D/.runtime"; mkdir -p "$r/tmp"; export TMPDIR="$r/tmp"
case "${1:-start}" in
start) for t in A B C; do [[ -z "$(pgrep -x "DMEcho$t" || :)" ]] || { echo "fixture in use: $t" >&2; exit 2; }; done
swiftc "$D/debug/fixture.swift" -o "$r/fixture"
for t in A B C; do
 n=DMEcho$t; a="$r/$n.app"
 mkdir -p "$a/Contents/MacOS"; cp "$r/fixture" "$a/Contents/MacOS/$n"
 cat >"$a/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>org.local.dockecho.mismatch.$t</string><key>CFBundleExecutable</key><string>$n</string><key>CFBundleName</key><string>$n</string><key>CFBundlePackageType</key><string>APPL</string><key>CFBundleShortVersionString</key><string>1</string></dict></plist>
EOF
 open -g "$a"
done;;
stop) for t in A B C; do n=DMEcho$t; for pid in $(pgrep -x "$n" || :); do test "$(ps -p "$pid" -o comm=)" = "$r/$n.app/Contents/MacOS/$n" && kill -TERM "$pid"; done; done; exit 0;;
*) exit 2;;
esac
