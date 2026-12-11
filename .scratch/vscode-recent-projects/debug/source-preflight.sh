#!/bin/bash
# Read-only comparison on macOS. The deny rules apply only to the second probe process.
set -euo pipefail
cd "$(dirname "$0")"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/DockEchoRecentsQA.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
probe="$tmp/read-recents"
xcrun clang -fobjc-arc -Wno-deprecated-declarations -framework Foundation -framework CoreServices \
    read-recents.m -o "$probe"
cat > "$tmp/no-list.sb" <<'PROFILE'
(version 1)
(allow default)
(deny mach-lookup (global-name "com.apple.coreservices.sharedfilelistd.xpc"))
(deny file-read* (subpath (param "LISTS")))
PROFILE
"$probe" normal
/usr/bin/sandbox-exec -D "LISTS=$HOME/Library/Application Support/com.apple.sharedfilelist" \
    -f "$tmp/no-list.sb" "$probe" denied
"$probe" normal
