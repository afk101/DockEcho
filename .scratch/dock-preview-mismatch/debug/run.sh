#!/bin/bash
# From any directory. replay is the default and does not move the system pointer.
# real/native/full briefly move the real pointer; only use on an idle Mac.
set -euo pipefail
cd "$(dirname "$0")/.."; d="$PWD"; mode=${1:-replay}; scenario=${2:-strip}; n=${3:-3}; screen=${4:-0}
binary=check; build=baseline
if [[ -n ${DE_TEST_ASYNC:-} ]]; then binary=check-paced; build=paced; fi
"$d/debug/build.sh" "$build"
"$d/debug/fixtures.sh" start
trap '"$d/debug/fixtures.sh" stop' EXIT
sleep 2   # Allow the three separate fixture apps to publish their initial AX windows.
"$d/.runtime/$binary" "$mode" "$scenario" "$n" "$screen"
