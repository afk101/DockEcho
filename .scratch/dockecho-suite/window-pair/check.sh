#!/bin/bash
# From this worktree root. No dock launch, activation, screen capture or global input.
set -euo pipefail
qa=".scratch/dockecho-suite/window-pair"
out="$PWD/.build/window-pair-7657607076"
mkdir -p "$out/home" "$out/tmp"
export CFFIXED_USER_HOME="$out/home" HOME="$out/home" TMPDIR="$out/tmp/"
source .scratch/swift-sources.sh
flags=(-swift-version 5 -target "$(uname -m)-apple-macosx12.3" -whole-module-optimization)
swiftc "${flags[@]}" "$qa/Receiver.swift" -o "$out/Receiver"
swiftc "${flags[@]}" "${dockecho_sources[@]}" "$qa/main.swift" -o "$out/check"
"$out/check"
