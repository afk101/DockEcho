#!/bin/bash
# Run from the project root. Nothing is installed. All generated output stays in .build.
set -euo pipefail
qa=".scratch/dockecho-suite/window-pins"
out=".build/window-pins"
mkdir -p "$out"
source .scratch/swift-sources.sh
flags=(-swift-version 5 -target "$(uname -m)-apple-macosx12.3" -whole-module-optimization)
swiftc "${flags[@]}" "$qa/Receiver.swift" -o "$out/Receiver"
swiftc "${flags[@]}" "${dockecho_sources[@]}" "$qa/main.swift" -o "$out/check"
suite=$(uuidgen)
"$out/check" exercise "$suite"
"$out/check" reopen "$suite"
