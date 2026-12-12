#!/bin/bash
# From the worktree root. No application launch, status item, global input or screen capture.
set -euo pipefail
out="$PWD/.build/presentation-7657198228"
mkdir -p "$out/tmp" "$out/home"
export CFFIXED_USER_HOME="$out/home" HOME="$out/home" TMPDIR="$out/tmp/"
export DOCKECHO_CAPTURE_PRESENTATION=1
unset DOCKECHO_PRESENTATION_RESTART DOCKECHO_PRESENTATION_SUITE
run() {
    local name="$1"
    shift
    echo "+ $*"
    "$@" >"$out/$name.log" 2>&1 || { tail -70 "$out/$name.log"; return 1; }
    grep -E 'Executed [1-9][0-9]* tests?, with 0 failures' "$out/$name.log" | tail -1
}
date '+%F %T %z'
sw_vers
swift --version
# CustomLimitWindowTests deliberately activates the application and brings a window forward.
for mode in debug release; do
    run "$mode" swift test -c "$mode" -j 4 --skip CustomLimitWindowTests
    grep -q 'PresentationSettingsTests testMenuDetachesActiveEditor.*passed' "$out/$mode.log"
    if grep -q 'Test Case .*CustomLimitWindowTests' "$out/$mode.log"; then exit 1; fi
done
export DOCKECHO_PRESENTATION_SUITE="$(uuidgen)"
for phase in write read; do
    echo "Restart exercise: $phase"
    export DOCKECHO_PRESENTATION_RESTART="$phase"
    run "restart-$phase" swift test -c release --skip-build --filter PresentationSettingsTests/testRelaunch
done
swift build -c release -j 4
binary="$(swift build -c release --show-bin-path)/DockEcho"
file "$binary"
xcrun vtool -show-build "$binary" | tee "$out/build-version.txt"
grep -Eq 'minos 12\.3$' "$out/build-version.txt"
for image in "$out"/protected-{light,dark}.png; do
    sips -g pixelWidth -g pixelHeight "$image"
    shasum -a 256 "$image"
done
date '+%F %T %z'
