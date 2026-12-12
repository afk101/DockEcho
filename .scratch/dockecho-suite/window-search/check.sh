#!/bin/bash
# Run from the checkout root. No status item, global key registration or ordered windows.
set -euo pipefail
qa=".scratch/dockecho-suite/window-search"
out=".build/window-search"
mkdir -p "$out"
source .scratch/swift-sources.sh
flags=(-swift-version 5 -target "$(uname -m)-apple-macosx12.3" -whole-module-optimization)
swiftc "${flags[@]}" "$qa/Receiver.swift" -o "$out/Receiver"
swiftc "${flags[@]}" "${dockecho_sources[@]}" "$qa/main.swift" -o "$out/check"
"$out/check"
