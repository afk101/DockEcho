#!/bin/bash
# On an idle Mac with the bottom Dock, AX and event access. Moves/restores the
# pointer; any unexpected motion aborts. Only generated fixture windows are selected.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd -P)
diag=$(cd "$here/.." && pwd -P)
root=$(cd "$diag/../.." && pwd -P)
cd "$root"
runtime="$diag/.runtime"
mkdir -p "$runtime/tmp"
export TMPDIR="$runtime/tmp"
"$here/build.sh"
swift test --scratch-path "$runtime/swift-build" -j 3
bin=$(swift build --scratch-path "$runtime/swift-build" --show-bin-path)
export DOCKECHO_TEST_EXECUTABLE="$bin/DockEcho"
"$here/fixtures.sh" start
pid=
cleanup() {
    if [ -n "$pid" ]; then kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; fi
    "$here/fixtures.sh" stop
}
trap cleanup EXIT
# Argument-domain defaults apply only to this process: no install, writes to
# settings or fitting the user's windows. The installed copy may cover the system
# Dock. Default to the configured dual-source layout; use DOCKECHO_TEST_DOCK=real
# to isolate system-Dock callbacks on a desktop where its icons are reachable.
with_copy=YES
if [ "${DOCKECHO_TEST_DOCK:-both}" = real ]; then with_copy=NO; fi
"$DOCKECHO_TEST_EXECUTABLE" -keepWindowsClearOfDock NO -hidePermissionsAssistant YES -includePrimaryScreen "$with_copy" &
pid=$!
sleep 1
"$runtime/probe" survey
coords=()
if [ "$with_copy" = YES ]; then
    layout=$("$runtime/worktree" layout)
    for tag in A B; do
        center=$(printf '%s\n' "$layout" | awk -v tag="$tag" '$1=="screen=0" && $2=="app="tag {sub(/^center=/,"",$3); print $3}')
        [ -n "$center" ] || { echo "Missing copy fixture $tag"; exit 2; }
        coords+=("${center%,*}" "${center#*,}")
    done
fi
for count in four two; do
    # The recorded four-window route starts at A's center. Two windows make
    # that route steeper: start 14 pt toward B to guarantee it is exercised.
    unset DOCKECHO_TEST_ENDPOINT
    bias=0
    if [ "$count" = two ]; then "$runtime/probe" reduceA 2; bias=14; fi
    for scenario in 'far 440' 'far 1600' 'elbow 440' 'B 560' 'settle 560'; do
        goal=${scenario% *}; ms=${scenario#* }
        "$runtime/probe" path "$goal" "$ms" "$bias" ${coords[@]+"${coords[@]}"} | tee "$runtime/last-path.log"
        if [ "$goal" = far ] && [ "$ms" = 440 ]; then
            # Either Dock can place A a few points differently on re-entry. Reuse
            # the first verified tile's exact screen point for the slow path and elbow.
            DOCKECHO_TEST_ENDPOINT=$(sed -n 's/^pathEndpoint=//p' "$runtime/last-path.log")
            [ -n "$DOCKECHO_TEST_ENDPOINT" ] || exit 2
            export DOCKECHO_TEST_ENDPOINT
        fi
        "$runtime/worktree" copy 0 "$goal" "$ms"
    done
    "$runtime/worktree" replay "$diag/evidence/main-$count.axi"
done
"$runtime/worktree" replay "$diag/evidence/main-four.axi" creep
"$runtime/worktree" copy 0 select 440
