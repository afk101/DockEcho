#!/bin/bash
# From the worktree root. No installed app, foreground tests, physical display changes or external AX exercises.
set -euo pipefail
out="$PWD/.build/overlap-7659385285"
mkdir -p "$out"/{tmp,home,evidence}
export HOME="$out/home" CFFIXED_USER_HOME="$out/home" TMPDIR="$out/tmp/"
unset DOCKECHO_MENU_AX DOCKECHO_RECOVERY_AX DOCKECHO_PIN_PHASE DOCKECHO_PIN_SUITE
unset DOCKECHO_OVERLAP_PHASE DOCKECHO_OVERLAP_SUITE DOCKECHO_PRESENTATION_RESTART DOCKECHO_PRESENTATION_SUITE
unset DOCKECHO_DISPLAY_EVIDENCE DOCKECHO_RUNNING_EVIDENCE DOCKECHO_CAPTURE_GROUPS
export DOCKECHO_OVERLAP_RENDER=1
date '+%F %T %z'
sw_vers
swift --version
filter='DockEchoTests\.(Overlap|Display|Dock|Running|Presentation|Settings|Preview(Privacy|Group|Switch|Work)|WindowPair|OffscreenArea|DragWindow|FileDropSafety|PinSet|AppCommands|MouseGesture|CopyHoverSlot|WindowTransfer|MoveUndo|WindowPin|FileTraySettings|WindowSearchCommands)'
run() {
    local name="$1"
    shift
    "$@" > "$out/$name.log" 2>&1 || { tail -60 "$out/$name.log"; return 1; }
    printf '%s: ' "$name"
    grep -E 'Executed [1-9][0-9]* tests?, with 0 failures' "$out/$name.log" | tail -1
    if grep -Eq 'Test Case .* (skipped|failed)|Test Case .*CustomLimitWindowTests' "$out/$name.log"; then exit 1; fi
}
for mode in debug release; do
    run "$mode" swift test -j 4 -c "$mode" --filter "$filter"
    grep -F 'Test Case ' "$out/$mode.log" | grep ' passed (' | cut -d"'" -f2 | LC_ALL=C sort > "$out/$mode-cases.txt"
    test "$(grep -c '^AppKit: ' "$out/$mode.log")" -eq 5
    grep -q 'OverlapSettingsTests testNativeSwitchControlsOnlyTheSelectedCopyAndSurvivesRelaunch' "$out/$mode-cases.txt"
    grep -q 'OverlapControllerTests testNativeDockHandoff' "$out/$mode-cases.txt"
    grep -q 'OverlapWindowTests testActualBodyOnThreeEdges' "$out/$mode-cases.txt"
done
diff -u "$out/debug-cases.txt" "$out/release-cases.txt"
echo "Same test cases in Debug and Release. Overlap cases:"
grep 'DockEchoTests.Overlap' "$out/release-cases.txt"
grep -E '^(AppKit: |Overlap: )' "$out/release.log"
unset DOCKECHO_OVERLAP_RENDER
export DOCKECHO_OVERLAP_SUITE="$(uuidgen)"
for phase in write read; do
    export DOCKECHO_OVERLAP_PHASE="$phase"
    run "reopen-$phase" swift test -c release --skip-build --filter OverlapSettingsTests.testNativeSwitchControlsOnlyTheSelectedCopyAndSurvivesRelaunch
    grep "^Overlap: $phase," "$out/reopen-$phase.log"
done
test "$(grep -h '^Overlap: ' "$out"/reopen-{write,read}.log | cut -d, -f2 | LC_ALL=C sort -u | wc -l)" -eq 2
swift build -c release -j 4
bin="$(swift build -c release --show-bin-path)/DockEcho"
file -b "$bin"
xcrun vtool -show-build "$bin" | tail -n +2 | tee "$out/min-system.txt"
grep -Eq 'minos 12\.3$' "$out/min-system.txt"
(cd "$out/evidence" && shasum -a 256 clear.png hidden.png edge.png settings-{light,dark}.png)
date '+%F %T %z'
