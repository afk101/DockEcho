#!/bin/bash
set -eu
cd "$(dirname "$0")/../.."; D="$PWD"; r="$D/.runtime/installed-diagnosis"; root="$(cd ../.. && pwd)"
mkdir -p "$r/tmp"; export TMPDIR="$r/tmp"
src=(); for f in "$root"/Sources/DockEcho/*.swift; do test "${f##*/}" = main.swift || src+=("$f"); done
swiftc -swift-version 5 "${src[@]}" "$D/debug/installed/main.swift" -o "$r/installed"
bash "$D/debug/installed/fixtures.sh" start
trap 'bash "$D/debug/installed/fixtures.sh" stop' EXIT
sleep 2
"$r/installed" "${1:-1}" "${2:-survey}" "${3:-2}"
