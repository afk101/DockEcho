#!/bin/bash
set -eu
cd "$(dirname "$0")/../../.."; D="$PWD"; root="$(cd ../.. && pwd)"; r="$D/.runtime/installed-diagnosis"
mkdir -p "$r/tmp"; export TMPDIR="$r/tmp"
src=(); for f in "$root"/Sources/DockEcho/*.swift; do test "${f##*/}" = main.swift || src+=("$f"); done
swiftc -swift-version 5 "${src[@]}" "$D/debug/installed/controller/main.swift" -o "$r/controller"
bash "$D/debug/installed/fixtures.sh" start
trap 'bash "$D/debug/installed/fixtures.sh" stop' EXIT
sleep 2
"$r/controller" "${1:-assertFrames_diagonal}" "${2:-3}"
