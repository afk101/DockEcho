#!/bin/bash
# From the repository root. No activation, event posting, screen capture or Finder.
set -euo pipefail
qa=.scratch/dockecho-suite/folder
out=.build/folder-check
mkdir -p "$out/evidence"
source .scratch/swift-sources.sh
swiftc -whole-module-optimization -target "$(uname -m)-apple-macosx12.3" \
    "${dockecho_sources[@]}" \
    "$qa/main.swift" -o "$out/check"
"$out/check"
