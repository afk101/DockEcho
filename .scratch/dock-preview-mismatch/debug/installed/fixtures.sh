#!/bin/bash
set -eu
cd "$(dirname "$0")/../.."
r="$PWD/.runtime/installed-diagnosis"
mkdir -p "$r"
tags=(AmberProbe CobaltProbe EmptyProbe)
if test "${DME_ZERO_FIRST:-}" = 1; then tags=(EmptyProbe AmberProbe CobaltProbe); fi
if test "${1:-}" = stop; then
  for t in "${tags[@]}"; do
    for p in $(pgrep -x "$t" || :); do test "$(ps -p "$p" -o comm=)" != "$r/$t.app/Contents/MacOS/$t" || kill -TERM "$p"; done
  done
  exit
fi
for t in "${tags[@]}"; do test -z "$(pgrep -x "$t" || :)" || { echo 'fixture busy' >&2; exit 2; }; done
swiftc debug/installed/fixture.swift -o "$r/fixture"
for t in "${tags[@]}"; do a="$r/$t.app/Contents"; mkdir -p "$a/MacOS"; cp "$r/fixture" "$a/MacOS/$t"
cat > "$a/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>org.local.dockecho.installed-check.$t</string><key>CFBundleExecutable</key><string>$t</string><key>CFBundleName</key><string>$t</string><key>CFBundlePackageType</key><string>APPL</string><key>CFBundleShortVersionString</key><string>1</string></dict></plist>
EOF
open -g "$r/$t.app"
sleep 0.18
done
