#!/bin/bash
# Run from this worktree root on a logged-in Mac. No app installation or foreground interaction.
set -euo pipefail
out="$PWD/.build/pin-sets-7659086458"
mkdir -p "$out"/{home,tmp,evidence}
export HOME="$out/home" CFFIXED_USER_HOME="$out/home" TMPDIR="$out/tmp/"
unset DOCKECHO_MENU_AX DOCKECHO_RECOVERY_AX DOCKECHO_PIN_PHASE DOCKECHO_PIN_SUITE
export DOCKECHO_PIN_RENDER=1
date '+%F %T %z'
sw_vers
swift --version
# This is a source guard, not OS-level request tracing.
if grep -nE '\.(open|openApplication|terminate|forceTerminate|activate|hide|unhide)\(|CFPreferencesSet|com\.apple\.dock' Sources/DockEcho/PinSet*.swift ||
   grep -nE 'CFPreferencesSet|\.set\(' Sources/DockEcho/DockSettings.swift; then
    echo 'Recheck pin selection for application or system preference mutations.'
    exit 1
fi
echo 'Source guard: no application actions or Dock writes in PinSet*.swift; no preference setters in DockSettings.swift.'
# Do not include CustomLimitWindowTests (orders a window front) or external AX exercises.
filter='DockEchoTests\.(PinSet|Running|Display|Dock|AppCommands|AppShortcut|Launch|Mouse|ProjectMenu|CopyHoverSlot|Preview(Group|Switch|Work|Privacy)|Presentation|Settings|FileDropSafety|DragWindow|WindowPin|Trash|ToolLauncher|FileTraySettings|FolderPreview|VSCodeMenu)'
run() {
    local name="$1"
    shift
    "$@" >"$out/$name.log" 2>&1 || { tail -50 "$out/$name.log"; return 1; }
    printf '%s: ' "$name"
    grep -E 'Executed [1-9][0-9]* tests?, with 0 failures' "$out/$name.log" | tail -1
    if grep -qE 'Test Case .* (skipped|failed)|Test Case .*CustomLimitWindowTests' "$out/$name.log"; then exit 1; fi
}
for mode in debug release; do
    run "$mode" swift test -j 4 -c "$mode" --filter "$filter"
    grep -F 'Test Case ' "$out/$mode.log" | grep ' passed (' | cut -d"'" -f2 | LC_ALL=C sort > "$out/$mode-cases.txt"
    for test in testSettingsThroughMenusAndRestart testNativeLightAndCompactDarkWithPathBoundMarks \
                testDisplayPageHasAnIndependentOptInAndStatusMenu testStatusAndTwoFinderMenusShareOrderAndRetirePendingHover \
                testOnlyPinsChangeAndRunningAppsAreFilteredAfterProjection testRejectedWritesDoNotPublishAndUnreadableOrChangedBytesSurvive; do
        grep -q "$test" "$out/$mode-cases.txt"
    done
    test "$(grep -c '^AppKit: \(copy\|settings\)-' "$out/$mode.log")" = 4
done
diff -u "$out/debug-cases.txt" "$out/release-cases.txt"
echo "Identical debug/release lists. Pin set cases:"
grep 'PinSet.*Tests ' "$out/release-cases.txt"
grep -E '^(AppKit: (copy|settings)-|Pin sets:)' "$out/release.log"
unset DOCKECHO_PIN_RENDER
export DOCKECHO_PIN_SUITE="$(uuidgen)"
for phase in write read; do
    export DOCKECHO_PIN_PHASE="$phase"
    run "reopen-$phase" swift test -c release --skip-build --filter 'PinSetSettingsTests.testSettingsThroughMenusAndRestart'
    grep -q 'testSettingsThroughMenusAndRestart.*passed' "$out/reopen-$phase.log"
    grep "^Pin sets: $phase," "$out/reopen-$phase.log"
done
test "$(grep -h '^Pin sets: ' "$out"/reopen-{write,read}.log | cut -d, -f2 | sort -u | wc -l)" -eq 2
swift build -c release -j 4
binary="$(swift build -c release --show-bin-path)/DockEcho"
file -b "$binary"
xcrun vtool -show-build "$binary" | tail -n +2 | tee "$out/build-version.txt"
grep -q 'minos 12\.3$' "$out/build-version.txt"
(cd "$out/evidence" && shasum -a 256 copy-{light,dark}.png settings-{light,dark}.png)
date '+%F %T %z'
