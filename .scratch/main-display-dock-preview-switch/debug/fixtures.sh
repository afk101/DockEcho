#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p .runtime
cd .runtime
dir=$(pwd -P)
own_pids() {
    task="DEProbe$1"
    # Stop only the generated app from this very worktree, never a similarly named app elsewhere.
    for pid in $(pgrep -x "$task" || true); do
        actual=$(ps -p "$pid" -o comm= || true)
        if [ "$actual" != "$dir/$task.app/Contents/MacOS/$task" ]; then
            echo "Different $task instance is running; refusing to operate on it." >&2
            return 2
        fi
        echo "$pid"
    done
}
case "${1:-start}" in
stop)
    for t in A B; do
        pids=$(own_pids "$t") || exit 2
        for p in $pids; do kill -TERM "$p"; done
    done
    exit 0;;
start) ;;
*) exit 2;;
esac
for t in A B; do
    pids=$(own_pids "$t") || exit 2
    if [ -n "$pids" ]; then echo "Fixtures already running; stop them before setup." >&2; exit 2; fi
done
swiftc ../debug/fixture.swift -o fixture
for t in A B; do
    app="DEProbe$t.app"; mkdir -p "$app/Contents/MacOS"; cp fixture "$app/Contents/MacOS/DEProbe$t"
    cat > "$app/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>org.local.dockecho.diagnostic.$t</string>
<key>CFBundleExecutable</key><string>DEProbe$t</string>
<key>CFBundleName</key><string>DEProbe$t</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
EOF
    open -g "$dir/$app"; sleep 0.8
done
