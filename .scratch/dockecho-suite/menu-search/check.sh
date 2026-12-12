#!/bin/bash
# From the worktree root. No activation, status item, system input or permission request.
set -euo pipefail
out="$PWD/.build/menu-search-7658494298"
mkdir -p "$out"/{tmp,home,evidence}
export CFFIXED_USER_HOME="$out/home" HOME="$out/home" TMPDIR="$out/tmp/"
fixture="$out/MenuReceiver.app/Contents"
mkdir -p "$fixture/MacOS"
cat > "$fixture/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>org.example.DockEcho.MenuReceiver</string>
<key>CFBundleName</key><string>绘图</string>
<key>CFBundleExecutable</key><string>MenuReceiver</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSBackgroundOnly</key><true/>
</dict></plist>
PLIST
swiftc -target "$(uname -m)-apple-macosx12.3" .scratch/dockecho-suite/menu-search/Receiver.swift -o "$fixture/MacOS/MenuReceiver"
export DOCKECHO_MENU_AX=1

swift test -j 4 --filter MenuSearchCatalogTests
