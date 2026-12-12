#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."; d="$PWD"; root=$(cd ../.. && pwd); mkdir -p "$d/.runtime/tmp"; export TMPDIR="$d/.runtime/tmp"
sources=(); binary=check
if [[ ${1:-baseline} == paced ]]; then
    binary=check-paced
    sed 's/^enum Thumbnailer {/enum BaselineThumbnailer {/' "$root/Sources/DockEcho/Thumbnailer.swift" >"$d/.runtime/capture.swift"
    sources+=("$d/.runtime/capture.swift" "$d/debug/delivery.swift")
fi
source "$root/.scratch/swift-sources.sh"
for f in "${dockecho_sources[@]}"; do
    [[ $binary == check-paced && ${f##*/} == Thumbnailer.swift ]] || sources+=("$f")
done
swiftc -swift-version 5 "${sources[@]}" "$d/debug/main.swift" -o "$d/.runtime/$binary"
