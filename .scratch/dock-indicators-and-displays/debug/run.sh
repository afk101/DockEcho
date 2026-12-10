#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
debug="$PWD/.scratch/dock-indicators-and-displays/debug"
mode="${1:-display}"
case "$mode" in
    display|exit|demote|events) ;;
    *) echo "Usage: $0 [display|exit|demote|events]" >&2; exit 2 ;;
esac

runtime="$(mktemp -d)"
runtime="$(cd "$runtime" && pwd -P)"
fixture="$runtime/DEExitProbe.app"
fixture_bin="$fixture/Contents/MacOS/DEExitProbe"
cleanup() {
    for pid in $(pgrep -x DEExitProbe || true); do
        if [ "$(ps -p "$pid" -o comm=)" = "$fixture_bin" ]; then
            kill -TERM "$pid" 2>/dev/null || true
        fi
    done
    rm -rf "$runtime"
}
trap cleanup EXIT
sources=()
while IFS= read -r source; do
    sources+=("$source")
done < <(rg --files Sources/DockEcho -g '*.swift' -g '!main.swift')
swiftc "${sources[@]}" "$debug/main.swift" -o "$runtime/probe"

if [[ "$mode" == display ]]; then
    "$runtime/probe" "$mode"
    exit
fi

if pgrep -x DEExitProbe >/dev/null; then
    echo "Fixture name is already in use" >&2
    exit 2
fi
mkdir -p "$fixture/Contents/MacOS"
cat > "$fixture/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>org.local.dockecho.exitprobe</string>
<key>CFBundleExecutable</key><string>DEExitProbe</string>
<key>CFBundleName</key><string>DEExitProbe</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
swiftc "$debug/fixture.swift" -o "$fixture_bin"
"$runtime/probe" "$mode" "$fixture"
