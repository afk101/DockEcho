#!/bin/bash
# Compile the historical probes without running them or any fixture.
# Run at the checkout root. Artifacts stay under .build.
set -euo pipefail
L=.build/dcb9-suite
mkdir -p "$L"
source .scratch/swift-sources.sh
printf 'Including %s app and diagnostic sources\n' "${#dockecho_sources[@]}"
flags=(-swift-version 5 -target "$(uname -m)-apple-macosx12.3" -typecheck -whole-module-optimization)
while IFS= read -r -d '' script; do bash -n "$script"; done < <(find .scratch -name '*.sh' -print0)
good=1
check() {
    local label=$1; shift
    if swiftc "${flags[@]}" "$@" >"$L/legacy-$label.log" 2>&1; then
        echo "OK $label"
    else
        echo "FAIL $label"
        cat "$L/legacy-$label.log"
        good=0
    fi
}
d=.scratch/dock-preview-mismatch/debug
p=.scratch/main-display-dock-preview-switch/debug
q=.scratch/dockecho-suite
check baseline "${dockecho_sources[@]}" "$d/main.swift"
paced=()
for f in "${dockecho_sources[@]}"; do
    [[ ${f##*/} != Thumbnailer.swift ]] || continue
    paced+=("$f")
done
sed 's/^enum Thumbnailer {/enum BaselineThumbnailer {/' Sources/DockEcho/Thumbnailer.swift >"$L/capture.swift"
check paced "${paced[@]}" "$L/capture.swift" "$d/delivery.swift" "$d/main.swift"
check preview "${dockecho_sources[@]}" "$q/preview/main.swift"
check folder "${dockecho_sources[@]}" "$q/folder/main.swift"
check installed "${dockecho_sources[@]}" "$d/installed/main.swift"
check controller "${dockecho_sources[@]}" "$d/installed/controller/main.swift"
check switch "${dockecho_sources[@]}" "$p/worktree/main.swift"
check indicators "${dockecho_sources[@]}" .scratch/dock-indicators-and-displays/debug/main.swift
check windows Sources/DockEcho/{AX,Geometry,Windows}.swift "$q/windows/main.swift"
exit $((1 - good))
