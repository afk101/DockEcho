#!/bin/bash
# Run from the worktree root. XCTest owns both the temporary files and every hidden view.
set -euo pipefail
out="$PWD/.build/folder-navigation-7658214346"
mkdir -p "$out"/{tmp,home,evidence}
export CFFIXED_USER_HOME="$out/home" HOME="$out/home" TMPDIR="$out/tmp/"
unset DOCKECHO_NAVIGATION_PHASE DOCKECHO_NAVIGATION_SUITE
export DOCKECHO_CAPTURE_NAVIGATION=1
run() {
    local name="$1"
    shift
    "$@" >"$out/$name.log" 2>&1 || { tail -40 "$out/$name.log"; return 1; }
    echo "$name: $(grep 'Executed .*tests\?, with 0 failures' "$out/$name.log" | tail -1)"
}
date '+%F %T %z'
sw_vers
swift --version
filter='DockEchoTests\.(Folder|Preview|Presentation|FileTray|SettingsNavigation|WindowPreviewLayout)'
filter+='|TrayCopyFileTests/testNoDirectoryCloudURLAliasOrLinkedPath'
for mode in debug release; do
    run "$mode" swift test -c "$mode" -j 4 --filter "$filter"
    for test in testNavigationThreeRealLevels testNavigationOnlyReadsOnDemand testNavigationNestedFileOpen \
        testNavigationCancellationBack testNavigationDeniedReplaced testNavigationTwoAppearances \
        testNavigationSettingsFromFiles testLevelReplacementOfRoot; do
        grep -q "FolderPreviewTests $test.*passed" "$out/$mode.log"
    done
done
grep '本机离屏实绘' "$out/release.log"
unset DOCKECHO_CAPTURE_NAVIGATION
export DOCKECHO_NAVIGATION_SUITE="$(uuidgen)"
for phase in write read; do
    export DOCKECHO_NAVIGATION_PHASE="$phase"
    run "reopen-$phase" swift test -c release --skip-build --filter FolderPreviewTests/testNavigationSettingsFromFilesPageAndRelaunch
    grep -q 'testNavigationSettingsFromFilesPageAndRelaunch.*passed' "$out/reopen-$phase.log"
done
swift build -c release -j 4
binary="$(swift build -c release --show-bin-path)/DockEcho"
file "$binary"
xcrun vtool -show-build "$binary" | tee "$out/build-version.txt"
grep -q 'minos 12\.3$' "$out/build-version.txt"
(cd "$out/evidence" && shasum -a 256 {settings,child,restored}-{dark,light}.png)
date '+%F %T %z'
