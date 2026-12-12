#!/bin/bash
# From the worktree root. Reads only the child process, never orders a window.
set -euo pipefail
qa=".scratch/dockecho-suite/move-undo"
out=".build/move-undo"
mkdir -p "$out"
source .scratch/swift-sources.sh
flags=(-swift-version 5 -target "$(uname -m)-apple-macosx12.3" -whole-module-optimization)
swiftc "${flags[@]}" "$qa/Receiver.swift" -o "$out/Receiver"
swiftc "${flags[@]}" "${dockecho_sources[@]}" "$qa/main.swift" -o "$out/check"
"$out/check"
