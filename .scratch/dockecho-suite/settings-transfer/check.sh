#!/bin/bash
# From the worktree root. Do not activate the menu command that fronts a window.
set -euo pipefail
sha=$(git rev-parse HEAD)
root="$PWD/.build/transfer-7659931185"
out="$root/$sha"
mkdir -p "$out"/{home,tmp}
export HOME="$out/home" CFFIXED_USER_HOME="$out/home" TMPDIR="$out/tmp/"
unset DOCKECHO_MENU_AX DOCKECHO_RECOVERY_AX DOCKECHO_TRANSFER_PHASE DOCKECHO_TRANSFER_SUITE
export DOCKECHO_TRANSFER_RENDER=1
echo "Source $sha"
date '+%F %T %z'
sw_vers
swift --version
git diff --exit-code HEAD -- Sources Tests scripts build.sh Package.swift assets
# Opt in only with existing AX access. Never use a running app as a receiver.
if [[ "${DOCKECHO_TRANSFER_RECEIVERS:-0}" = 1 ]]; then
    recovery="$PWD/.build/offscreen-7658814243"
    menu="$PWD/.build/menu-search-7658494298/MenuReceiver.app/Contents"
    mkdir -p "$recovery" "$menu/MacOS"
    cat >"$menu/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>org.example.DockEcho.MenuReceiver</string>
<key>CFBundleName</key><string>绘图</string>
<key>CFBundleExecutable</key><string>MenuReceiver</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSBackgroundOnly</key><true/>
</dict></plist>
PLIST
    swiftc -target "$(uname -m)-apple-macosx12.3" .scratch/dockecho-suite/menu-search/Receiver.swift -o "$menu/MacOS/MenuReceiver"
    swiftc -target "$(uname -m)-apple-macosx12.3" .scratch/dockecho-suite/offscreen/Receiver.swift -o "$recovery/Receiver"
    export DOCKECHO_MENU_AX=1 DOCKECHO_RECOVERY_AX=1
fi

for mode in debug release; do
    echo "Mode $mode"
    log="$out/$mode.log"
    swift test -j 3 -c "$mode" --skip CustomLimitWindowTests >"$log" 2>&1 || {
        grep 'error:' "$log" | head -20
        tail -20 "$log"
        exit 1
    }
    swift test list -c "$mode" --skip-build | LC_ALL=C sort > "$out/$mode.list"
    # Match the entire inventory, not just totals or the last test suite.
    sed -nE "s/^Test Case '-\\[([^ ]+) ([^]]+)\\]' (passed|skipped).*/\\1\\/\\2 \\3/p" "$log" |
        LC_ALL=C sort > "$out/$mode.cases"
    grep -v 'CustomLimitWindowTests/' "$out/$mode.list" > "$out/$mode.expected"
    cut -d' ' -f1 "$out/$mode.cases" > "$out/$mode.ran"
    diff -u "$out/$mode.expected" "$out/$mode.ran"
    grep -E 'Executed [1-9][0-9]* tests?, with ' "$log" | tail -1
    grep -E '^(AppKit: |AppKit keyboard:|CoreAudio read only:|Transfer )' "$log"
    grep ' skipped$' "$out/$mode.cases" || true
    export DOCKECHO_TRANSFER_SUITE=$(uuidgen)
    for phase in write read; do
        DOCKECHO_TRANSFER_PHASE=$phase swift test -j 3 -c "$mode" --skip-build \
            --filter 'SettingsImportTests.testTwoDomainsReopenAfterPartialImport' > "$out/$mode-$phase.log" 2>&1
        grep '^Transfer ' "$out/$mode-$phase.log"
    done
    unset DOCKECHO_TRANSFER_SUITE
done
diff -u "$out/debug.cases" "$out/release.cases"
diff -u "$out/debug.list" "$out/release.list"
test "$(git rev-parse HEAD)" = "$sha"
git diff --exit-code HEAD -- Sources Tests scripts build.sh Package.swift assets
echo "Matched cases: $(wc -l < "$out/release.cases")"
(cd "$root/evidence" && shasum -a 256 *.png)
date '+%F %T %z'
