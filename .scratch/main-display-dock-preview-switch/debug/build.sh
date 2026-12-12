#!/bin/bash
# Build diagnostic executables only. Do not install or relaunch DockEcho.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd -P)
root=$(cd "$here/../.." && pwd -P)
mkdir -p "$here/.runtime"
swiftc "$here/debug/main.swift" -o "$here/.runtime/probe"
source "$root/.scratch/swift-sources.sh"
swiftc -swift-version 5 "$here/debug/worktree/main.swift" "${dockecho_sources[@]}" -o "$here/.runtime/worktree"
