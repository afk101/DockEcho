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
unset DOCKECHO_MENU_PHASE DOCKECHO_MENU_SUITE
export DOCKECHO_MENU_RENDER=1
run() {
    local name="$1"
    shift
    "$@" >"$out/$name.log" 2>&1 || { tail -40 "$out/$name.log"; return 1; }
    printf '%s: ' "$name"
    grep 'Executed .*tests\?, with 0 failures' "$out/$name.log" | tail -1
}
date '+%F %T %z'
sw_vers
swift --version
filter='DockEchoTests\.(MenuSearch|WindowSearch|AppCommandsTests|AppShortcutMenuTests|Presentation|DockEchoShortcutsTests|SettingsNavigationTests|WindowPinPanelTests)'
for mode in debug release; do
    run "$mode" swift test -c "$mode" -j 4 --filter "$filter"
    for test in testIndependentAppKitMenuReadAndLimits testStatusAndCopyReadOwnedAXMenuWithoutInvokingAnyCommand \
        testRightClickPinsInstallation testIndependentApplicationSetting testInvalidationScrubsRows \
        testSwitchWhileBlocked testTimeoutCancels testChineseCompositionNavigation testMenuAndHotkeyReachTheSamePanel; do
        grep -q "$test.*passed" "$out/$mode.log" || { echo "$test did not pass (check existing AX access)"; exit 1; }
    done
    test "$(grep -c '^离屏实绘：' "$out/$mode.log")" = 6
    test "$(grep -c '^AX 接收器：.*非预期事件 = 0' "$out/$mode.log")" = 3
done
grep -E '^(AX |离屏实绘：|菜单栏及副本：)' "$out/release.log"
unset DOCKECHO_MENU_AX DOCKECHO_MENU_RENDER
export DOCKECHO_MENU_SUITE="$(uuidgen)"
for phase in write read; do
    export DOCKECHO_MENU_PHASE="$phase"
    run "reopen-$phase" swift test -c release --skip-build --filter MenuSearchEntryTests
    grep -q 'testIndependentApplicationSettingAndMenuSurviveReopening.*passed' "$out/reopen-$phase.log"
done
swift build -c release -j 4
binary="$(swift build -c release --show-bin-path)/DockEcho"
file -b "$binary"
xcrun vtool -show-build "$binary" | tail -n +2 | tee "$out/build-version.txt"
grep -q 'minos 12\.3$' "$out/build-version.txt"
(cd "$out/evidence" && shasum -a 256 commands-{light,dark}.png compact.png wide.png settings-{light,dark}.png)
date '+%F %T %z'
