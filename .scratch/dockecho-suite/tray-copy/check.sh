#!/bin/bash
# From the worktree root. No installed DockEcho, foreground activation, shared clipboard or desktop capture.
set -euo pipefail
out="$PWD/.build/tray-copy-7657895576"
mkdir -p "$out/home" "$out/tmp"
export CFFIXED_USER_HOME="$out/home" HOME="$out/home" TMPDIR="$out/tmp/"
export DOCKECHO_CAPTURE_TRAY_COPY=1
unset DOCKECHO_COPY_PHASE DOCKECHO_COPY_SUITE
run() {
    local name="$1"
    shift
    "$@" >"$out/$name.log" 2>&1 || { tail -35 "$out/$name.log"; return 1; }
    echo "$name: $(grep 'Executed .*tests\?, with 0 failures' "$out/$name.log" | tail -1)"
}
date '+%F %T %z'
sw_vers
swift --version
# Interactive paths use only our own in-tree temporary source files and destination directories.
filter='TrayCopyPanelTests|TrayCopySettingsTests/testActualSettings|TrayCopySettingsTests/testRelaunch'
filter+='|TrayCopyBatchTests/testSingleSubmission|TrayCopyBatchTests/testProtectionAndBothSwitches'
filter+='|TrayCopyFileTests/testExclusiveCopy|TrayCopyFileTests/testSameNames'
filter+='|FileTrayPanelTests/testOnlyTraySlot|FileTrayPanelTests/testDropOnOneCopy|FileTraySettingsTests'
filter+='|FileTrayStoreTests/testIndependentDefaults|SettingsNavigationTests|SettingsComponentsTests'
filter+='|PreviewPrivacyTests|PresentationPolicyTests|PresentationSettingsTests|PresentationPanelTests/testNativePicker'
filter+='|TrashDropTests|TrashStateTests|ShortcutRecorderTests|FolderPreviewTests/testNoHydration'
for mode in debug release; do
    run "$mode" swift test -c "$mode" -j 4 --filter "$filter"
    grep -q 'TrayCopyPanelTests testNativeDropCheckAndConfirm.*passed' "$out/$mode.log"
    grep -q 'TrayCopyPanelTests testKeyboardAndOnePreexistingName.*passed' "$out/$mode.log"
    grep -q 'TrayCopyPanelTests testCancelAndImmediatePresentation.*passed' "$out/$mode.log"
done
export DOCKECHO_COPY_SUITE="$(uuidgen)"
for phase in write read; do
    export DOCKECHO_COPY_PHASE="$phase"
    run "release-restart-$phase" swift test -c release --skip-build --filter TrayCopySettingsTests/testRelaunch
done
swift build -j 4 -c release
binary="$(swift build -c release --show-bin-path)/DockEcho"
file "$binary"
xcrun vtool -show-build "$binary" | tee "$out/build-version.txt"
grep -q 'minos 12\.3$' "$out/build-version.txt"
(cd "$out" && shasum -a 256 {tray-light,confirm-light,confirm-compact,results-dark,page-light,page-compact}.png)
date '+%F %T %z'
