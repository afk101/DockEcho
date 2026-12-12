#!/bin/bash
# From this worktree's root; no installation, permission prompt or real status item.
set -euo pipefail
out="$PWD/.build/offscreen-7658814243"
mkdir -p "$out"/{home,tmp,evidence}
export HOME="$out/home" CFFIXED_USER_HOME="$out/home" TMPDIR="$out/tmp/"
export DOCKECHO_RECOVERY_AX=1 DOCKECHO_RECOVERY_RENDER=1
unset DOCKECHO_RECOVERY_PHASE DOCKECHO_RECOVERY_SUITE
date '+%F %T %z'
sw_vers
swift --version
swiftc -target "$(uname -m)-apple-macosx12.3" .scratch/dockecho-suite/offscreen/Receiver.swift -o "$out/Receiver"
filter='DockEchoTests\.(Offscreen|Window|MoveUndo|Presentation|PreviewPrivacy|AppCommandsTests|SettingsNavigationTests|SettingsSuiteTests|FileTraySettingsTests|TrayCopySettingsTests|DockEchoShortcutsTests|MenuSearchPanelTests|MenuSearchEntryTests)'
run() {
    local name="$1"
    shift
    "$@" >"$out/$name.log" 2>&1 || { tail -50 "$out/$name.log"; return 1; }
    printf '%s: ' "$name"
    grep 'Executed .*tests\?, with 0 failures' "$out/$name.log" | tail -1
}
for mode in debug release; do
    run "$mode" swift test -c "$mode" -j 4 --filter "$filter"
    grep -F 'Test Case ' "$out/$mode.log" | grep ' passed (' | cut -d"'" -f2 | LC_ALL=C sort > "$out/$mode-cases.txt"
    test "$(grep -c 'OffscreenReceiverTests ' "$out/$mode-cases.txt")" = 5
    for test in testEveryPageAndReopen testSettingsSwitchesAndMenuSurviveReopening testExistingCrossDisplayUndoSurvivesRecovery; do
        grep -q "$test" "$out/$mode-cases.txt"
    done
    test "$(grep -c '^AppKit:' "$out/$mode.log")" = 12
done
diff -u "$out/debug-cases.txt" "$out/release-cases.txt"
grep -E '^(AppKit:|AX |真实 WindowServer)' "$out/release.log"
grep -m 1 '^真实物理屏' "$out/release.log"
unset DOCKECHO_RECOVERY_AX DOCKECHO_RECOVERY_RENDER
export DOCKECHO_RECOVERY_SUITE="$(uuidgen)"
for phase in write read; do
    export DOCKECHO_RECOVERY_PHASE="$phase"
    run "reopen-$phase" swift test -c release --skip-build --filter 'OffscreenEntryTests.testSettingsSwitchesAndMenuSurviveReopening'
    grep -q 'testSettingsSwitchesAndMenuSurviveReopening.*passed' "$out/reopen-$phase.log"
done
swift build -c release -j 4
binary="$(swift build -c release --show-bin-path)/DockEcho"
file -b "$binary"
xcrun vtool -show-build "$binary" | tail -n +2 | tee "$out/build-version.txt"
grep -q 'minos 12\.3$' "$out/build-version.txt"
(cd "$out/evidence" && shasum -a 256 *.png)
date '+%F %T %z'
